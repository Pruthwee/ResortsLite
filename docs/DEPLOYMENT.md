# ResortsL — Docker, Deployment and Operations Guide (AWS_EKS)

This document covers the containerized build of **ResortsL** (the ResortsLite
resort booking demo, Java 8 / Spring Boot 2.7.18, built with Maven) and how to
deploy it to **AWS EKS** (Elastic Kubernetes Service) with `kubectl`.

The target platform is AWS_EKS. The container image, compose service and every
Kubernetes object are named **resortsl** (lower-cased, runs of non `a-z0-9`
mapped to a single `-`).

---

## 1. Prerequisites and system requirements

**Build & run:**

- Docker (for the build and the local compose run)
- Java 8 (the project's build toolchain) and Maven 3.8+

**AWS_EKS deployment (scripts/build-push.sh and scripts/deploy-image.sh):**

- **AWS CLI** (v2 recommended) — for the ECR login, `aws ecr` commands and
  `aws eks update-kubeconfig`. Requires AWS credentials configured
  (`aws configure`, or environment variables / IAM role).
- **kubectl** — to apply and manage the Kubernetes manifests.
- **eksctl** (optional, but the documented way to create an EKS cluster; see
  below).
- IAM permissions on the machine running the scripts:
  - `ecr:GetAuthorizationToken`, `ecr:DescribeRepositories`,
    `ecr:CreateRepository`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`,
    `ecr:CompleteLayerUpload`, `ecr:PutImage` (build-push),
  - `eks:DescribeCluster`, `eks:UpdateKubeConfig` (deploy),
  - the EKS worker-node / RBAC permissions needed by `kubectl` to apply and get
    namespaces, deployments, services and ingresses (typically the
    `AmazonEKSFullAccess` policy or equivalent).

**Kubernetes cluster:**

- AWS EKS cluster (1.24+ recommended) with the **AWS Load Balancer Controller**
  installed (the ingress manifests use its annotations), one node group or
  managed node groups, and an Internet-facing or internal ALB controller as
  appropriate.

---

## 2. Local setup with Docker Compose

```bash
docker compose up --build
```

This builds `resortsl:latest` from the root `Dockerfile` (multi-stage build:
Maven build stage on Java 8, runtime stage on `amazoncorretto:8`) and runs the
single `resortsl` service on **port 8080**.

The container defines:

- the JVM options (`JAVA_OPTS`), `TZ=UTC`, `LANG=C.UTF-8`, `LC_ALL=C.UTF-8`,
  `SPRING_PROFILES_ACTIVE=prod`,
- the application runs as the non-root user `resortsl`,
- nothing is run with `curl`/`wget` or an in-container health check (the
  platform checks `/actuator/health`).

Reports are written to `/app/reports` and backups to `/app/backups` — both are
named volumes in compose (`resortsl-reports`, `resortsl-backups`), so data
survives container restarts. The Spring Boot process serves the booking and
reporting endpoints indefinitely; the `/actuator/health` endpoint the probes
use runs inside the same process for as long as it is up.

Useful URLs once it is up:

- Application: http://localhost:8080
- Health check: http://localhost:8080/actuator/health
- H2 console (enabled in application.properties):
  http://localhost:8080/h2-console

Local endpoints and their sample calls:

- `POST /api/bookings/create?guestName=...&roomType=...&checkIn=...&checkOut=...`
- `GET /api/bookings/status/{bookingId}`
- `GET /api/bookings/availability?roomType=DELUXE`
- `GET /api/bookings/report/download?month=june`

---

## 3. Building and pushing (build-push.sh / build-push.bat)

```bash
./scripts/build-push.sh    # Linux / macOS
scripts\build-push.bat     # Windows
```

The script:

1. asks for the registry: **1) AWS ECR (target platform)** or **2) Docker Hub**;
2. asks only for the chosen one's details (for ECR: AWS region, ECR repository
   name, registry URL; for Docker Hub: username, repository name, password);
3. asks for the image tag (empty = `latest`);
4. builds the image with
   `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`;
5. logs in and pushes the image.

For AWS_EKS the registry is **AWS ECR**:

```bash
aws ecr get-login-password --region <AWS_REGION> | docker login --username AWS --password-stdin $REGISTRY_URL
aws ecr describe-repositories --repository-names <ECR_REPO> --region <AWS_REGION> >/dev/null 2>&1 \
  || aws ecr create-repository --repository-name <ECR_REPO> --region <AWS_REGION>
```

The final image is tagged
`<registry-url>/<repo>:<tag>` and pushed with `docker push`.

Name sanitization (image name from the project name, tag from the user) is
done by the script (`tr`/`sed` in `.sh`, PowerShell in `.bat`); names are
lower-cased with runs of `[^a-z0-9]` collapsed to a single hyphen and no
leading/trailing hyphen.

**Requirements:** Docker, the AWS CLI (for ECR), and AWS credentials.

---

## 4. Deploying to AWS EKS (deploy-image.sh / deploy-image.bat)

### 4.1 EKS cluster setup and kubectl configuration

Create the cluster (example, one node group):

```bash
eksctl create cluster --name resortsl-cluster --region us-east-1 \
  --nodegroup-name standard-ng --node-type t3.medium --nodes 2 --nodes-min 2 --nodes-max 4
```

Configure kubectl for the cluster:

```bash
aws eks update-kubeconfig --region <AWS_REGION> --name <CLUSTER_NAME>
kubectl cluster-info
```

The deploy script performs exactly this (and exits if the cluster is unreachable).

### 4.2 Walkthrough of the Kubernetes deployment

```bash
./scripts/deploy-image.sh    # Linux / macOS
scripts\deploy-image.bat     # Windows
```

The script:

1. asks for the AWS region, the EKS cluster name and the full image URI
   (registry + repo + tag) the script deploys;
2. asks for each environment variable the application configuration needs
   (`APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`,
   `APP_NOTIFICATION_ENDPOINT`, `REPORT_BASE_PATH`, `BACKUP_PATH`) —
   pressing Enter keeps the application default:
   - `APP_PAYMENT_ENDPOINT` → `http://payment-svc.internal:9090/charge`
   - `APP_INVENTORY_ENDPOINT` → `http://inventory-svc.internal:8081/rooms`
   - `APP_NOTIFICATION_ENDPOINT` → `http://notify.internal:7070/send`
   - `REPORT_BASE_PATH` → `/app/reports/`
   - `BACKUP_PATH` → `/app/backups/`
3. configures kubectl (`aws eks update-kubeconfig --region <region> --name <cluster>`)
   and checks it with `kubectl cluster-info`;
4. applies `kubernetes/namespace.yaml`, then substitutes every placeholder in
   the remaining manifests — `{{IMAGE_URI}}`, `{{NAMESPACE}}` and every
   `{{VARIABLE}}` — in place (with a temporary `.bak` copy removed after each
   substitution in the `.sh`);
5. applies `kubernetes/deployment.yaml`, `kubernetes/service.yaml` and
   `kubernetes/ingress.yaml` in that order;
6. waits with `kubectl rollout status deployment/resortsl -n resortsl`;
7. shows `kubectl get pods,svc,ingress -n resortsl` and the application URL
   from the ingress (an `https://<ALB hostname>` once the AWS Load Balancer
   Controller provisions the ALB);
8. prints rollback instructions on any failure.

### 4.3 Manifests

- **kubernetes/namespace.yaml** — `Namespace/resortsl`, labeled `name: resortsl`.
- **kubernetes/deployment.yaml** — `Deployment/resortsl` in `resortsl`, 2
  replicas, one container named `resortsl` with image `{{IMAGE_URI}}`, the
  container port 8080, the five environment variables above (as quoted
  `{{VARIABLE}}` placeholders), resource requests/limits
  (250m/512Mi → 500m/1Gi), and liveness/readiness probes that probe
  `httpGet /actuator/health` on port 8080 (liveness after 30s, readiness after
  10s, 10s period, 5s timeout, 3-strike threshold) — sized for a Spring Boot
  application starting on Java 8.
- **kubernetes/service.yaml** — `Service/resortsl-service` (`ClusterIP`), port
  80 → container port 8080, protocol TCP, selector `app: resortsl`.
- **kubernetes/ingress.yaml** — `Ingress/resortsl-ingress` in `resortsl` with
  the AWS Load Balancer Controller annotations
  (`kubernetes.io/ingress.class: alb`,
  `alb.ingress.kubernetes.io/scheme: internet-facing`), one rule for host
  `resortsl.example.com`, path `/` (`Prefix`) → `resortsl-service:80`.

### 4.4 Troubleshooting

- **Pod failures** — `kubectl describe pod <pod> -n resortsl` (events,
  probes, resource limits), `kubectl logs <pod> -n resortsl`, `kubectl get pods
  -n resortsl`. A CrashLoopBackOff usually means the app failed to bind the
  port or a probe is too strict; the application defaults `server.port` to
  8080.
- **Service issues** — `kubectl get endpoints resortsl-service -n resortsl`
  (empty means no ready pods), `kubectl describe svc resortsl-service -n
  resortsl`, confirm the selector `app: resortsl` matches the pod labels.
- **Ingress problems** — `kubectl describe ingress resortsl-ingress -n
  resortsl` (check annotations, the target ALB controller and path rules),
  `kubectl get ingress resortsl-ingress -n resortsl -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'`.
  If no hostname appears, the AWS Load Balancer Controller may still be
  provisioning the ALB or `ingressClassName`/annotations may be off.
- **Health endpoint issues** — expected `200` from
  `http://<pod>:8080/actuator/health` once the JVM is up. Health status
  `UP` is the prerequisite for traffic; check `kubectl get endpoints` when pods
  show 0/1 Ready.
- **Rollback** — `kubectl rollout undo deployment/resortsl -n resortsl`, then
  `kubectl rollout status deployment/resortsl -n resortsl`.

### 4.5 Scaling and management

- **Horizontal Pod Autoscaler** (example):

  ```bash
  kubectl autoscale deployment/resortsl -n resortsl --min=2 --max=10 --cpu-percent=60
  ```

  Watch with `kubectl get hpa -n resortsl`.
- **Rolling updates** — re-deploy the new image tag with the same script (or
  `kubectl set image deployment/resortsl resortsl=<registry>/<repo>:<tag> -n
  resortsl`) and watch with `kubectl rollout status deployment/resortsl -n
  resortsl`.
- **Rollbacks** — `kubectl rollout undo deployment/resortsl -n resortsl`.

---

## 5. Configuration management and environment variables

| Variable | Used by | Required | Default |
|---|---|---|---|
| `REPORT_BASE_PATH` | ReportService / BookingController — directory for generated reports (`<base>/resort_report_<month>_<year>.csv` and `<base>/<month>_bookings.pdf`) | optional | `/app/reports/` |
| `BACKUP_PATH` | ReportService.getSystemInfo — informational backup directory | optional | `/app/backups/` |
| `APP_PAYMENT_ENDPOINT` | application.properties `app.payment.endpoint` (relaxed binding) | optional | `http://payment-svc.internal:9090/charge` |
| `APP_INVENTORY_ENDPOINT` | application.properties `app.inventory.endpoint` | optional | `http://inventory-svc.internal:8081/rooms` |
| `APP_NOTIFICATION_ENDPOINT` | application.properties `app.notification.endpoint` | optional | `http://notify.internal:7070/send` |

Notes:

- Paths are read directly by the code via `System.getenv(...)`. The trailing
  `/` is added automatically when missing, so both `/app/reports` and
  `/app/reports/` work.
- The health endpoint runs on the main port (8080) — no separate management
  port.
- `application.properties` is baked into the image; endpoints can be
  overridden at runtime via Docker/K8s environment variables using relaxed
  binding (`APP_PAYMENT_ENDPOINT` etc.).

This application reads **no credential environment variables**; therefore no
Kubernetes Secret is needed for runtime in this configuration, and the deploy
script prints that at runtime and skips Secret creation. If a future change
makes the app read a credential (for example a database password), add the
credential to the deployment's `env` with `valueFrom.secretKeyRef` pointing at
the Secret `<name>-secrets` (`resortsl-secrets`) — one key per credential — and
update the deploy script to prompt for it (the `.sh` uses `read -s`; the `.bat`
cannot hide input and must be adjusted accordingly). Do not put credential
values in the image, in `application.properties`, or in the repo.

**What the application does at runtime:** environment-specific values come from
`application.properties` (baked into the image) with relaxed-binding
environment variable overrides (`APP_PAYMENT_ENDPOINT`, `APP_INVENTORY_ENDPOINT`,
`APP_NOTIFICATION_ENDPOINT`) and direct `System.getenv` reads (`REPORT_BASE_PATH`,
`BACKUP_PATH`). `H2` is an in-memory database — do not point `spring.datasource`
at an external database without also adding the corresponding Secret and
`valueFrom.secretKeyRef` entries.

---

## 6. Security considerations and best practices

- **Container hardening**: multi-stage build, non-root `resortsl` user, no
  package manager in the runtime stage, no `HEALTHCHECK`, no shell-booted
  health probes — the platform probes `/actuator/health`.
- **JVM**: `JAVA_OPTS=-Xmx512m -Xms256m -XX:+UseContainerSupport
  -XX:MaxRAMPercentage=75.0`; with the 1Gi container limit this yields a heap
  of roughly 750Mi — tune the `-Xmx` here if you raise or lower the limit.
- **Known legacy violations remaining** (not fixed by this containerization —
  they are out of scope of the analysis blockers and are left as-is): hard-coded
  internal hostnames, plain-HTTP internal endpoints, SQL concatenation,
  hard-coded database credentials in `BookingService`, MD5 hashing, session
  state in HTTP memory, an in-memory cache without TTL, a fixed `8080` port in
  `ReportService` (display constant), and plain-text internal URLs. These are
  real security/reliability defects that should be remediated through the
  project's normal security workflow (parameterized queries, a secrets
  manager, HTTPS, externalized caches) before any production exposure.
- **H2 console**: `spring.h2.console.enabled=true` is left as the application
  ships — do not expose the application to untrusted networks; disable the
  console for production and rotate `server.port` if needed.
- **Ingress**: the sample ingress binds to `resortsl.example.com` with an
  internet-facing ALB — pin the real hostname and restrict path access before
  exposing the service.
- **No plain values in the image**: this project carries no credentials, so
  nothing sensitive is baked in; keep it that way.

---

## 7. Java notes

- **Version/build**: Java 8, Spring Boot 2.7.18, Maven; the build stage runs
  `mvn dependency:go-offline` then `mvn clean package -DskipTests`, producing
  `target/resortsLite-1.0.0.jar` (Spring Boot repackaged, runnable).
- **JVM settings**: `-Xmx512m -Xms256m -XX:+UseContainerSupport
  -XX:MaxRAMPercentage=75.0` with a 1Gi container limit → ~750Mi heap.
  Adjust `JAVA_OPTS` in the Dockerfile (or pass `JAVA_OPTS` at run time) if the
  container's memory limit changes; with `-Xmx` and `-XX:MaxRAMPercentage` both
  set, the container-relative percentage governs the effective heap.
- **Spring profiles**: none are configured (`application.properties` only).
  `SPRING_PROFILES_ACTIVE=prod` is set in the image but has no effect because
  the project defines no profile-specific files — it simply documents the
  intended profile name.
- **Health endpoint**: `/actuator/health` (added by `spring-boot-starter-actuator`,
  exposed on the main port 8080) answers `200` with
  `{"status":"UP","components":{...}}` whenever the application runs. The
  liveness/readiness probes in `kubernetes/deployment.yaml` and the platform's
  health checks use exactly this endpoint.
