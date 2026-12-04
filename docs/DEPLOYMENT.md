# Deployment guide: Java-ContBlockers on AWS EKS

Java-ContBlockers (ResortsLite) is a Spring Boot 2.7.18 web application on Java 8, built with Maven and packaged as an executable jar. It listens on port 8080. It uses an in-memory H2 database, which is part of the project, so no external database is needed.

## 1. Prerequisites and system requirements

- Docker 20.10 or later (build and local run), 2 GB of free memory for a local container.
- AWS CLI v2, configured with `aws configure` or SSO.
- kubectl matching the cluster's Kubernetes version (+/- one minor version).
- eksctl (to create a cluster).
- Maven 3.8+ and JDK 8 only to build outside Docker.
- IAM permissions: `ecr:*` on the repository (GetAuthorizationToken, CreateRepository, DescribeRepositories, PutImage, InitiateLayerUpload, UploadLayerPart, CompleteLayerUpload, BatchCheckLayerAvailability), `eks:DescribeCluster` for `aws eks update-kubeconfig`, and a Kubernetes RBAC role that may create namespaces, deployments, services and ingresses in the cluster.

## 2. Local setup with Docker Compose

```bash
docker compose up --build
curl http://localhost:8080/actuator/health
```

`docker-compose.yml` has one service, `java-contblockers`, on port 8080. It sets `REPORT_PATH=/app/reports` and `BACKUP_PATH=/app/backups` and mounts a named volume on each. The three downstream endpoints (`APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`, `APP_NOTIFICATION_ENDPOINT`) are taken from the shell environment, with the values of `application.properties` as defaults. The application has no credential, so compose needs no secret.

## 3. Build and push

Run from the repository root:

```bash
./scripts/build-push.sh        # Linux and macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1. AWS ECR, 2. Docker Hub), then the details of the chosen one (region, account ID and repository for ECR; user, password or token and repository for Docker Hub), then `IMAGE_TAG` (empty means `latest`). For ECR it logs in with `aws ecr get-login-password`, creates the repository when it is missing, then runs `docker build -f Dockerfile -t <registry>/<repo>:<tag> .` and `docker push`. Note the printed image URI: `deploy-image` asks for it.

## 4. AWS EKS cluster setup and kubectl configuration

Create a cluster when you have none:

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodes 2 --node-type t3.medium
```

Install the AWS Load Balancer Controller (needed for the ALB ingress): create its IAM policy and service account, then `helm install aws-load-balancer-controller eks/aws-load-balancer-controller -n kube-system --set clusterName=my-cluster --set serviceAccount.name=aws-load-balancer-controller`. See the AWS documentation for the current policy file.

Configure kubectl:

```bash
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
```

The nodes must be able to pull from ECR (the default node role has `AmazonEC2ContainerRegistryReadOnly`).

## 5. Kubernetes deployment walkthrough

```bash
./scripts/deploy-image.sh      # or scripts\deploy-image.bat
```

The script asks for the region, the cluster name, the image URI and the values of the environment variables (Enter keeps the default), configures kubectl, checks `kubectl cluster-info`, replaces the `"{{...}}"` placeholders of `kubernetes/deployment.yaml` (with `sed -i.bak` and a `|` delimiter in the .sh), applies the manifests in order, waits for `kubectl rollout status deployment/java-contblockers -n java-contblockers`, and shows `kubectl get pods,svc,ingress`. The template of deployment.yaml is restored when the script ends, so the placeholders stay in the repository.

| Manifest | Content |
|---|---|
| `kubernetes/namespace.yaml` | Namespace `java-contblockers` with the label `name: java-contblockers`. |
| `kubernetes/deployment.yaml` | Deployment `java-contblockers`, 2 replicas, container port 8080, image `"{{IMAGE_URI}}"`, env (profile, report and backup paths, the three endpoints), requests 250m CPU and 512Mi, limits 500m CPU and 1Gi, `emptyDir` volumes on `/app/reports` and `/app/backups`, liveness and readiness probes on `/actuator/health`. |
| `kubernetes/service.yaml` | Service `java-contblockers-service`, ClusterIP, port 80 to 8080. |
| `kubernetes/ingress.yaml` | Ingress `java-contblockers-ingress` with the ALB annotations (`kubernetes.io/ingress.class: alb`, `alb.ingress.kubernetes.io/scheme: internet-facing`), host `java-contblockers.example.com`, path `/` to the service on port 80. Change the host to your own domain. |

There is no Secret: the application has no credential. If one is added, create it as `java-contblockers-secrets` with `kubectl create secret generic java-contblockers-secrets -n java-contblockers --from-literal=KEY="$VALUE" --dry-run=client -o yaml | kubectl apply -f -` before the deployment and reference it with `valueFrom.secretKeyRef`.

Rollback after a failed rollout: `kubectl rollout undo deployment/java-contblockers -n java-contblockers`.

## 6. Configuration management and environment variables

| Variable | Purpose | Default |
|---|---|---|
| `REPORT_PATH` | Directory of the generated reports (replaces the former absolute path in the code). | `/app/reports` |
| `BACKUP_PATH` | Directory of the backups (replaces the former Windows path). | `/app/backups` |
| `SPRING_PROFILES_ACTIVE` | Spring profile. | `prod` |
| `JAVA_OPTS` | JVM options. | see section 9 |
| `APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`, `APP_NOTIFICATION_ENDPOINT` | Override `app.payment.endpoint`, `app.inventory.endpoint`, `app.notification.endpoint` through Spring's relaxed binding. | values of application.properties |

The report and backup directories are `emptyDir` volumes: their content is lost when a pod is replaced. Mount a PersistentVolumeClaim (EBS or EFS) on these paths when reports must be kept.

## 7. Security considerations and best practices

- The container runs as the non-root user 1001; the image has no package manager step in the runtime stage and no tools beyond the JRE.
- Never put credentials in a ConfigMap or in `application.properties`; use Kubernetes Secrets or AWS Secrets Manager.
- The pom keeps log4j-core 2.14.1 (Log4Shell, CVE-2021-44228) and commons-collections 3.2.1 (CVE-2015-6420); `BookingService` builds SQL by concatenation, uses MD5, holds a hard-coded database user and password, and the H2 console is enabled. These were not containerization blockers and were not changed. Fix them before exposing the application on the internet.
- Restrict the ingress with a WAF, HTTPS (an ACM certificate annotation) and security groups. The ingress here is plain HTTP.
- Store images in ECR with scan-on-push enabled.

## 8. Troubleshooting

- Pod failures: `kubectl get pods -n java-contblockers`, `kubectl describe pod <pod> -n java-contblockers`, `kubectl logs <pod> -n java-contblockers`. `ImagePullBackOff` means a wrong image URI or missing ECR permissions on the node role. `CrashLoopBackOff` with `OOMKilled` means the JVM needs more memory (section 9). Probe failures after a restart mean the start-up takes longer than the probe delay: raise `initialDelaySeconds`.
- Service issues: `kubectl get endpoints java-contblockers-service -n java-contblockers` must list pod addresses; empty means the selector `app: java-contblockers` or the readiness probe fails. Test with `kubectl port-forward svc/java-contblockers-service 8080:80 -n java-contblockers`.
- Ingress problems: `kubectl describe ingress java-contblockers-ingress -n java-contblockers`; no ADDRESS means the AWS Load Balancer Controller is not installed or lacks IAM permissions (`kubectl logs -n kube-system deployment/aws-load-balancer-controller`). The host rule needs a DNS record to the ALB, or call the ALB with a `Host` header.
- Report writes fail: check that `REPORT_PATH` is mounted and writable (`kubectl exec <pod> -n java-contblockers -- ls -ld /app/reports`).

## 9. Java notes

- JVM settings: `JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8"`. The pod limit is 1Gi. An explicit `-Xmx` wins over `MaxRAMPercentage`; the heap of 512m leaves room for metaspace, threads and buffers. If you raise the memory limit, raise `-Xmx` (about 50 to 60 percent of the limit), or remove `-Xmx`/`-Xms` so `MaxRAMPercentage` governs. `TZ=UTC` and `LANG=C.UTF-8` are set.
- The entrypoint is `sh -c "exec java $JAVA_OPTS -jar app.jar"`, so java receives SIGTERM and Spring shuts down gracefully.
- Spring profiles: `SPRING_PROFILES_ACTIVE` defaults to `prod`; the project has no profile-specific files, so the default configuration applies.
- Health endpoint: `spring-boot-starter-actuator` was added and `management.endpoints.web.exposure.include=health` exposes `/actuator/health` on port 8080 (the application's port). Kubernetes liveness and readiness probes and the ALB health check use it. No HEALTHCHECK instruction is in the Dockerfile.
- The image is built with the Maven image on Java 8 (`maven:3.8.6-openjdk-8-slim`) and runs on `amazoncorretto:8`.

## 10. Scaling and management

- Manual: `kubectl scale deployment/java-contblockers -n java-contblockers --replicas=4`.
- HPA (needs metrics-server): `kubectl autoscale deployment java-contblockers -n java-contblockers --cpu-percent=70 --min=2 --max=6`.
- Rolling update: set a new image with `kubectl set image deployment/java-contblockers java-contblockers=<new image URI> -n java-contblockers` and watch with `kubectl rollout status`.
- Rollback: `kubectl rollout history deployment/java-contblockers -n java-contblockers`, then `kubectl rollout undo deployment/java-contblockers -n java-contblockers`.
- Note: the application keeps the booking state in the HTTP session, in a static map and in an in-memory H2 database, so each replica holds its own data. Scaling beyond one replica gives inconsistent results until that state is externalized.
