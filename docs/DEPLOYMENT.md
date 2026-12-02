# WITHBLOCKER (ResortsLite) - Deployment Guide

Spring Boot 2.7.18 REST application (Java 8, Maven, port 8080) packaged as a container and deployed to AWS EKS.

## 1. Prerequisites and system requirements

- Docker 20.10+ (to build the image and for Docker Compose)
- AWS CLI v2, configured with `aws configure` or SSO
- kubectl, within one minor version of the cluster
- eksctl (to create a cluster)
- IAM permissions: `ecr:*` on the repository (create, push), `eks:DescribeCluster`, and cluster access through an EKS access entry or the `aws-auth` ConfigMap
- An EKS cluster with the AWS Load Balancer Controller installed (the ingress uses ALB)
- Resources per pod: 250m CPU / 512Mi memory requested, 500m CPU / 1Gi limit

## 2. Local setup with Docker Compose

```bash
docker compose up --build
curl http://localhost:8080/actuator/health
```

`docker-compose.yml` runs only the application. Report and backup files go to the named volumes `withblocker-reports` and `withblocker-backups`. The H2 database is in-memory inside the application. No external service is started.

## 3. Build and push

From the repository root:

```bash
./scripts/build-push.sh        # Linux / macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1 = AWS ECR, 2 = Docker Hub), then its details, then `IMAGE_TAG` (empty means `latest`). It builds with `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in and pushes. For ECR it logs in with `aws ecr get-login-password` and creates the repository when missing.

## 4. Deployment to AWS EKS

### Cluster setup and kubectl configuration

```bash
eksctl create cluster --name withblocker-cluster --region us-east-1 --nodes 2
aws eks update-kubeconfig --region us-east-1 --name withblocker-cluster
kubectl cluster-info
```

Install the AWS Load Balancer Controller (Helm chart `eks/aws-load-balancer-controller`) so the Ingress creates an ALB.

### Deploy

```bash
./scripts/deploy-image.sh      # or scripts\deploy-image.bat
```

The script asks for the region, the cluster name, the image URI and the optional endpoint variables, replaces the `{{...}}` placeholders, applies the manifests in order, waits for the rollout and prints the ingress address. It restores `kubernetes/deployment.yaml` with its placeholders when it ends.

### The manifests

| File | Content |
|---|---|
| `kubernetes/namespace.yaml` | Namespace `withblocker` |
| `kubernetes/configmap.yaml` | `withblocker-config`: `REPORT_PATH=/app/reports`, `BACKUP_PATH=/app/backups`, `SPRING_PROFILES_ACTIVE=prod` (the paths that were hard-coded in the Java code) |
| `kubernetes/deployment.yaml` | 2 replicas, image `{{IMAGE_URI}}`, port 8080, config from the ConfigMap, the endpoint variables, `emptyDir` volumes at `/app/reports` and `/app/backups`, requests/limits, liveness and readiness probes on `/actuator/health` |
| `kubernetes/service.yaml` | `withblocker-service`, ClusterIP, port 80 to 8080 |
| `kubernetes/ingress.yaml` | `withblocker-ingress`, ALB (`kubernetes.io/ingress.class: alb`, `internet-facing`), host `withblocker.example.com`, path `/` |

Change the host in `ingress.yaml` to your own domain. The `emptyDir` volumes lose their files when a pod is replaced: use a PersistentVolumeClaim (EFS or EBS) or S3 if the reports must survive.

## 5. Configuration management and environment variables

| Variable | Purpose | Default |
|---|---|---|
| `REPORT_PATH` | directory of the generated reports (replaces `/var/legacy/reports/`) | `/app/reports/` |
| `BACKUP_PATH` | backup directory (replaces `C:\ResortBackups\nightly\`) | `/app/backups/` |
| `SPRING_PROFILES_ACTIVE` | Spring profile | `prod` |
| `APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`, `APP_NOTIFICATION_ENDPOINT` | override `app.*.endpoint` of `application.properties` (Spring relaxed binding) | values of `application.properties` |
| `JAVA_OPTS` | JVM options | see section 7 |

The application has no credential today (H2 in-memory, empty password), so there is no Kubernetes Secret. When one is added, create it with `kubectl create secret generic withblocker-secrets -n withblocker --from-literal=KEY=value` and reference it with `valueFrom.secretKeyRef`.

## 6. Security considerations and best practices

- The container runs as the non-root user 1001. The runtime image has no package manager and no health-check tool.
- Never put passwords in ConfigMaps or images: use Secrets or AWS Secrets Manager.
- `spring.h2.console.enabled=true` exposes the H2 console; switch it off for production (`SPRING_H2_CONSOLE_ENABLED=false`).
- The pom keeps `log4j-core 2.14.1` (Log4Shell) and `commons-collections 3.2.1`, both vulnerable. They were not part of the blockers; upgrade them before going to production.
- Plain `http://` endpoints in the code and the configuration should become HTTPS.
- Sessions and the booking cache are held in memory per pod: with 2 replicas a request may reach a pod that does not hold them.
- Scan the image (ECR scan on push) and restrict who can push to the repository.

## 7. Java notes

- JVM: `JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0"`. An explicit `-Xmx` takes precedence over `MaxRAMPercentage`. With the 1Gi limit, 512m of heap leaves room for metaspace, threads and buffers. To use more heap, raise the pod limit first and then `-Xmx` (heap at most about 60-75% of the limit). Override it with an `env` entry `JAVA_OPTS` in the Deployment.
- Time zone and charset: `TZ=UTC`, `-Duser.timezone=UTC`, `-Dfile.encoding=UTF-8`, `LANG=C.UTF-8`.
- Profiles: `SPRING_PROFILES_ACTIVE=prod` (no `application-prod` file exists yet; add one for profile-specific settings). Logging goes to stdout; the level is set with `LOGGING_LEVEL_ROOT`.
- Health: `spring-boot-starter-actuator` was added and serves `/actuator/health` on port 8080 (the default web exposure is `health` only). The liveness probe (initial delay 45s) and readiness probe (25s) and the ALB health check use it.
- The jar is the runnable Spring Boot jar, started with `exec java ... -jar app.jar` so Java receives SIGTERM.

## 8. Troubleshooting

**Pod failures**
```bash
kubectl get pods -n withblocker
kubectl describe pod <pod> -n withblocker
kubectl logs <pod> -n withblocker --previous
```
- `ImagePullBackOff`: wrong image URI, or the node role lacks `AmazonEC2ContainerRegistryReadOnly`.
- `CrashLoopBackOff` or `OOMKilled`: look at the logs; raise the memory limit and lower `-Xmx` accordingly.
- Probes failing: raise `initialDelaySeconds`; test with `kubectl exec <pod> -n withblocker -- sh -c 'exec 3<>/dev/tcp/localhost/8080'` or `kubectl port-forward` and `curl localhost:8080/actuator/health`.
- Report files not written: `kubectl exec <pod> -n withblocker -- ls -ld /app/reports` and check `REPORT_PATH`.

**Service issues**
```bash
kubectl get endpoints withblocker-service -n withblocker
```
Empty endpoints mean the pods are not Ready or the selector `app: withblocker` does not match.

**Ingress problems**
```bash
kubectl describe ingress withblocker-ingress -n withblocker
kubectl logs -n kube-system deployment/aws-load-balancer-controller
```
No ADDRESS: the AWS Load Balancer Controller is missing or lacks IAM permissions, or the subnets are not tagged (`kubernetes.io/role/elb`). 503/target unhealthy: the ALB health check path is `/actuator/health`.

**EKS access**: `error: You must be logged in to the server` means your IAM identity has no access entry on the cluster.

## 9. Scaling and management

```bash
kubectl scale deployment/withblocker -n withblocker --replicas=4
kubectl autoscale deployment withblocker -n withblocker --cpu-percent=70 --min=2 --max=6   # HPA, needs metrics-server
kubectl set image deployment/withblocker withblocker=<new-image-uri> -n withblocker       # rolling update
kubectl rollout status deployment/withblocker -n withblocker
kubectl rollout history deployment/withblocker -n withblocker
kubectl rollout undo deployment/withblocker -n withblocker                                  # rollback
```

Node scaling: `eksctl scale nodegroup --cluster withblocker-cluster --name <nodegroup> --nodes 3` or Cluster Autoscaler / Karpenter.
