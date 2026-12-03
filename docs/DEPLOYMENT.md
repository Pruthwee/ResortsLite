# ResortsLite deployment guide (Docker and AWS EKS)

ResortsLite is a Spring Boot 2.7.18 application (Java 8, Maven) that exposes a REST API on port 8080. It uses an in-memory H2 database (as the project already did) and writes report files to a directory.

## 1. Prerequisites and system requirements

- Docker 20.10 or later (build and local run) and Docker Compose v2
- AWS CLI v2, configured with `aws configure` or SSO
- kubectl matching the cluster's minor version
- eksctl (to create a cluster)
- IAM permissions: `ecr:*` on the repository (create, push), `eks:DescribeCluster`, and permission to map your IAM identity into the cluster (aws-auth or EKS access entries)
- An EKS cluster with the AWS Load Balancer Controller installed (needed by the Ingress)
- At least 1 CPU and 2 GiB of RAM free for a local run. Each pod requests 250m CPU / 512Mi and is limited to 500m CPU / 1Gi.

## 2. Local setup with Docker Compose

```bash
docker compose up --build
curl http://localhost:8080/actuator/health
```

`docker-compose.yml` has a single service, `resortslite`. It publishes port 8080 and mounts the named volumes `resortslite-reports` (`/app/reports`) and `resortslite-backups` (`/app/backups`). The application has no database server or credentials to set. The three `APP_*_ENDPOINT` values may be overridden from the shell that runs compose.

## 3. Build and push

Run the scripts from the repository root.

```bash
./scripts/build-push.sh        # Linux / macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1. AWS ECR, 2. Docker Hub), then for that registry's details, then for `IMAGE_TAG` (empty means `latest`). It builds with `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in and pushes. For ECR it logs in with `aws ecr get-login-password` and creates the repository when it is missing.

## 4. Configuration and environment variables

| Variable | Purpose | Default |
|---|---|---|
| `REPORT_PATH` | Directory where reports are written (replaces the hard-coded `/var/legacy/reports/`) | `/app/reports` |
| `BACKUP_PATH` | Backup directory (replaces the hard-coded `C:\ResortBackups\nightly\`) | `/app/backups` |
| `APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`, `APP_NOTIFICATION_ENDPOINT` | Override `app.*.endpoint` in application.properties (Spring relaxed binding) | values in application.properties |
| `SPRING_PROFILES_ACTIVE` | Spring profile (the project has no profile-specific files) | `prod` |
| `SERVER_PORT` | HTTP port | `8080` |
| `JAVA_OPTS` | JVM options | see the Java notes |

In Kubernetes, `REPORT_PATH` and `BACKUP_PATH` come from the ConfigMap `resortslite-path-config` (`kubernetes/configmap.yaml`), and the directories are `emptyDir` volumes, so reports are lost when a pod is replaced. Use a PersistentVolumeClaim (for example EFS) or S3 if they must survive.

## 5. Deploying to AWS EKS

### Cluster setup and kubectl configuration

```bash
eksctl create cluster --name resortslite-cluster --region us-east-1 --nodes 2
aws eks update-kubeconfig --region us-east-1 --name resortslite-cluster
kubectl cluster-info
```

Install the AWS Load Balancer Controller (see the AWS documentation) so that the Ingress creates an ALB.

### Deploy

```bash
./scripts/deploy-image.sh      # or scripts\deploy-image.bat
```

The script asks for the region, the cluster name, the image URI (with registry and tag) and the three endpoint values (Enter keeps the default). It configures kubectl, replaces the `{{...}}` placeholders in `kubernetes/deployment.yaml`, applies the manifests in order, waits for `kubectl rollout status deployment/resortslite -n resortslite`, and shows `kubectl get pods,svc,ingress -n resortslite` and the ALB address. The application has no credentials, so no Kubernetes Secret is created. If you add one, create it with `kubectl create secret generic resortslite-secrets -n resortslite --from-literal=KEY=value` and reference it with `valueFrom.secretKeyRef`.

### The manifests

- `kubernetes/namespace.yaml`: Namespace `resortslite`.
- `kubernetes/configmap.yaml`: ConfigMap `resortslite-path-config` with `REPORT_PATH` and `BACKUP_PATH`.
- `kubernetes/deployment.yaml`: Deployment `resortslite`, 2 replicas, image `"{{IMAGE_URI}}"`, port 8080, the ConfigMap as `envFrom`, the endpoint variables, resource requests and limits, liveness and readiness probes on `/actuator/health`, `emptyDir` volumes at `/app/reports` and `/app/backups`, and a pod security context (user and group 1001, fsGroup 1001).
- `kubernetes/service.yaml`: ClusterIP Service `resortslite-service`, port 80 to 8080.
- `kubernetes/ingress.yaml`: Ingress `resortslite-ingress` with the `alb` class, `internet-facing` scheme, `target-type: ip` and health check path `/actuator/health`, for the host `resortslite.example.com`.

Replace `resortslite.example.com` with your own host name and point DNS at the ALB address.

### Rollback

```bash
kubectl rollout undo deployment/resortslite -n resortslite
```

## 6. Troubleshooting

**Pod failures**
- `kubectl get pods -n resortslite`, `kubectl describe pod <pod> -n resortslite`, `kubectl logs <pod> -n resortslite`.
- `ImagePullBackOff`: the image URI is wrong, or the node role lacks `AmazonEC2ContainerRegistryReadOnly`.
- `CrashLoopBackOff` or `OOMKilled`: raise the memory limit and keep `-Xmx` below it.
- Probe failures: the first start takes about 20-40 s; raise `initialDelaySeconds` on slow nodes.
- "Permission denied" writing reports: the paths must be writable by user 1001 (fsGroup handles `emptyDir` volumes).

**Service issues**
- `kubectl get endpoints resortslite-service -n resortslite` must list pod IPs. If it is empty, the pods are not ready or the selector `app: resortslite` does not match.
- `kubectl port-forward svc/resortslite-service 8080:80 -n resortslite`, then `curl localhost:8080/actuator/health`.

**Ingress problems**
- No ADDRESS in `kubectl get ingress -n resortslite`: the AWS Load Balancer Controller is not installed or its IAM role is missing. Check `kubectl logs -n kube-system deployment/aws-load-balancer-controller`.
- ALB targets unhealthy: the health check path is `/actuator/health` and security groups must allow the ALB to reach port 8080 on the pods.
- 404 from the ALB: the request's Host header must be `resortslite.example.com`.

## 7. Scaling and management

```bash
kubectl scale deployment/resortslite -n resortslite --replicas=4
kubectl autoscale deployment resortslite -n resortslite --cpu-percent=70 --min=2 --max=6   # HPA, needs metrics-server
kubectl set image deployment/resortslite resortslite=<new-image-uri> -n resortslite        # rolling update
kubectl rollout history deployment/resortslite -n resortslite
kubectl rollout undo deployment/resortslite -n resortslite
```

Rolling updates are the default. Note that the application keeps HTTP sessions and a booking cache in memory (not changed here), so with several replicas a session is only known to the pod that created it.

## 8. Security considerations and best practices

- The container runs as a non-root user (1001). The runtime stage installs no packages or extra tools.
- Do not put credentials in ConfigMaps or the image. Use Kubernetes Secrets or AWS Secrets Manager. The application currently has none.
- The H2 console is enabled in application.properties (`/h2-console`) and the ingress exposes the whole application: disable it or restrict access before production.
- `pom.xml` still declares log4j-core 2.14.1 (Log4Shell) and commons-collections 3.2.1. They are outside this job's blockers and were not changed. Upgrade them before production.
- Use HTTPS at the ALB (an ACM certificate and the `alb.ingress.kubernetes.io/certificate-arn` annotation), and enable ECR image scanning.

## 9. Java notes

- **JVM settings:** `JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8"`. An explicit `-Xmx` takes precedence over `MaxRAMPercentage`. With the 1Gi pod limit, 512m of heap leaves room for metaspace, thread stacks and buffers. If you raise the limit, raise `-Xmx` (about 50-75% of the limit) or drop `-Xmx` and use `MaxRAMPercentage` only. `TZ=UTC` and a UTF-8 locale are set.
- **Start-up and shutdown:** the entrypoint is `sh -c "exec java $JAVA_OPTS -jar /app/app.jar"`, so java is PID 1 and receives SIGTERM from Kubernetes.
- **Spring profiles:** `SPRING_PROFILES_ACTIVE` defaults to `prod`. The project has no `application-<profile>` files; add them and set the variable in the Deployment to use them.
- **Health endpoints:** `spring-boot-starter-actuator` was added for the health check. `/actuator/health` on port 8080 is used by the liveness and readiness probes and the ALB health check. Only `health` is exposed over HTTP by Spring Boot's defaults.
