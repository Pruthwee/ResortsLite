# ResortsLite — Deployment Guide

## Overview

ResortsLite is a Spring Boot 2.7.x resort booking application built with Java 8 and Maven. This guide covers building, pushing, and deploying the application container to **AWS EKS (Elastic Kubernetes Service)**.

The application exposes:
- REST API on port **8080**
- Health check endpoint at `/actuator/health` (Spring Boot Actuator)
- H2 in-memory database (for development; production should use an external database)

---

## Prerequisites

### System Requirements

| Component | Minimum Version |
|---|---|
| Docker | 20.10+ |
| AWS CLI | 2.0+ |
| kubectl | 1.21+ |
| eksctl | 0.100+ |
| Java (for local builds) | 1.8 |
| Maven (for local builds) | 3.6+ |

### AWS Permissions

The IAM user/role running the deployment scripts must have:
- `AmazonEC2ContainerRegistryFullAccess` (for ECR push/pull)
- `AmazonEKSClusterPolicy` and `AmazonEKSWorkerNodePolicy` (for EKS)
- `AmazonEKS_CNI_Policy` (for VPC CNI)
- `AmazonEKSALBIngressControllerPolicy` (for ALB Ingress)

---

## Local Setup with Docker Compose

For local development and testing:

```bash
# Build and start the application locally
docker-compose up --build

# The application will be available at:
# http://localhost:8080
# Health check: http://localhost:8080/actuator/health
# H2 Console: http://localhost:8080/h2-console
```

### Environment Variables

| Variable | Default | Description |
|---|---|---|
| `SPRING_PROFILES_ACTIVE` | `prod` | Spring Boot active profile |
| `CONFIG_PATH` | `/app/config` | Directory for report files (replaces hardcoded `/var/legacy/reports/`) |
| `BACKUP_PATH` | `/app/backups` | Directory for backup files (replaces hardcoded `C:\ResortBackups\nightly\`) |
| `TZ` | `UTC` | Timezone |
| `JAVA_OPTS` | `-Xmx512m -Xms256m ...` | JVM tuning options |

---

## Building and Pushing the Container Image

### Using the build-push script (recommended)

**Linux/macOS:**
```bash
chmod +x scripts/build-push.sh
./scripts/build-push.sh
```

**Windows:**
```cmd
scripts\build-push.bat
```

The script will:
1. Ask you to choose between **AWS ECR** or **Docker Hub**
2. Prompt for registry details (AWS region and account ID for ECR, or Docker Hub credentials)
3. Build the Docker image using the multi-stage Dockerfile
4. Push the image to the selected registry

### Manual build

```bash
# Build
docker build -f Dockerfile -t resortslite:latest .

# Tag for ECR
docker tag resortslite:latest <AWS_ACCOUNT_ID>.dkr.ecr.<AWS_REGION>.amazonaws.com/resortslite:latest

# Push
docker push <AWS_ACCOUNT_ID>.dkr.ecr.<AWS_REGION>.amazonaws.com/resortslite:latest
```

---

## Deploying to AWS EKS

### EKS Cluster Setup

If you don't have an EKS cluster yet:

```bash
# Create EKS cluster using eksctl
eksctl create cluster --name resortslite-cluster --region us-east-1 --nodegroup-name resortslite-nodes --node-type t3.medium --nodes 2 --nodes-max 4

# Or using the AWS CLI
aws eks create-cluster --name resortslite-cluster --role-arn <EKS_CLUSTER_ROLE_ARN> --resources-vpc-config file://vpc-config.json
```

### Configure kubectl

```bash
aws eks update-kubeconfig --region <AWS_REGION> --name <CLUSTER_NAME>
kubectl cluster-info
```

### Deploy using the deploy-image script

**Linux/macOS:**
```bash
chmod +x scripts/deploy-image.sh
./scripts/deploy-image.sh
```

**Windows:**
```cmd
scripts\deploy-image.bat
```

The script will:
1. Ask for AWS region and EKS cluster name
2. Prompt for the full image URI (from the build-push step)
3. Configure kubectl for your EKS cluster
4. Ask for environment variables and credentials
5. Create a Kubernetes Secret for credentials
6. Apply namespace, ConfigMap, deployment, service, and ingress manifests
7. Wait for the deployment rollout to complete
8. Display pod/service/ingress status and the application URL

### Manual deployment

```bash
# 1. Create namespace
kubectl apply -f kubernetes/namespace.yaml

# 2. Create ConfigMap (or edit kubernetes/configmap.yaml with your values)
kubectl apply -f kubernetes/configmap.yaml

# 3. Create Secret for credentials
kubectl create secret generic resortslite-secrets -n resortslite \
  --from-literal=DB_PASSWORD=<password> \
  --from-literal=DB_USERNAME=<username> \
  --from-literal=DB_HOST=<host> \
  --from-literal=PAYMENT_API_URL=<url>

# 4. Replace IMAGE_URI placeholder and apply deployment
sed 's|{{IMAGE_URI}}|<your-ecr-image-uri>|g' kubernetes/deployment.yaml | kubectl apply -f -

# 5. Apply service and ingress
kubectl apply -f kubernetes/service.yaml
kubectl apply -f kubernetes/ingress.yaml

# 6. Check rollout status
kubectl rollout status deployment/resortslite -n resortslite

# 7. Verify
kubectl get pods,svc,ingress -n resortslite
```

---

## Kubernetes Manifests

| File | Description |
|---|---|
| `kubernetes/namespace.yaml` | Namespace `resortslite` |
| `kubernetes/configmap.yaml` | ConfigMap with non-sensitive configuration (paths, profiles, JVM options) |
| `kubernetes/deployment.yaml` | Deployment with 2 replicas, resource limits, liveness/readiness probes |
| `kubernetes/service.yaml` | ClusterIP service on port 80 → container port 8080 |
| `kubernetes/ingress.yaml` | ALB Ingress with `internet-facing` scheme, health check on `/actuator/health` |

### Deployment Details

- **Replicas:** 2 (for high availability)
- **Container Port:** 8080
- **Resource Requests:** CPU 250m, Memory 512Mi
- **Resource Limits:** CPU 500m, Memory 1Gi
- **Liveness Probe:** HTTP GET `/actuator/health` on port 8080, initial delay 30s, period 10s
- **Readiness Probe:** HTTP GET `/actuator/health` on port 8080, initial delay 15s, period 10s
- **Health Endpoint:** `/actuator/health` (Spring Boot Actuator)

### Ingress Details

- **Ingress Class:** ALB (`kubernetes.io/ingress.class: alb`)
- **Scheme:** Internet-facing
- **Target Type:** IP
- **Host:** `resortslite.example.com`
- **Health Check Path:** `/actuator/health`

---

## Configuration Management

### Non-sensitive configuration

Non-sensitive configuration values are stored in a Kubernetes ConfigMap (`kubernetes/configmap.yaml`) and injected as environment variables:

| ConfigMap Key | Environment Variable | Description |
|---|---|---|
| `CONFIG_PATH` | `CONFIG_PATH` | Report file directory |
| `BACKUP_PATH` | `BACKUP_PATH` | Backup file directory |
| `SPRING_PROFILES_ACTIVE` | `SPRING_PROFILES_ACTIVE` | Spring profile |
| `TZ` | `TZ` | Timezone |
| `JAVA_OPTS` | `JAVA_OPTS` | JVM options |

### Sensitive configuration (credentials)

Sensitive values (database passwords, API keys, etc.) are stored in a Kubernetes Secret named `resortslite-secrets` and injected into the pod. The secret is created during deployment using `kubectl create secret`.

---

## Security Considerations

1. **Credentials:** Never hardcode credentials in source code or Docker images. Use Kubernetes Secrets or AWS Secrets Manager.
2. **Non-root user:** The Docker image runs as a non-root user (`appuser`) for reduced attack surface.
3. **Minimal base image:** The runtime stage uses `amazoncorretto:8` with no package manager or unnecessary tools.
4. **Health checks:** The liveness and readiness probes use the application's own `/actuator/health` endpoint. No external tools (curl, wget) are installed in the container.
5. **Network:** The ALB Ingress is configured as internet-facing; restrict access using security groups or WAF as needed.
6. **Image scanning:** Scan container images for vulnerabilities before pushing to production registries.

---

## Java Notes

### JVM Settings

The application runs with the following JVM options (configurable via `JAVA_OPTS` environment variable):

```
-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0
```

- **`-Xmx512m`**: Maximum heap size of 512 MB
- **`-Xms256m`**: Initial heap size of 256 MB
- **`-XX:+UseContainerSupport`**: Enables container-aware JVM behavior (Docker CPU/memory limits)
- **`-XX:MaxRAMPercentage=75.0`**: Uses 75% of the container's memory limit for the heap

These settings align with the Kubernetes resource limits (512Mi request, 1Gi limit).

### Spring Profiles

The application uses `SPRING_PROFILES_ACTIVE=prod` by default in the container. This activates the production configuration. The Spring Boot profile can be overridden via the environment variable.

### Health Endpoints

Spring Boot Actuator is included in the application. The following endpoints are exposed:

- **`/actuator/health`**: Health check endpoint used by Kubernetes liveness and readiness probes
- **`/actuator/info`**: Application information endpoint

The health endpoint is available from application startup and remains available for the lifetime of the process.

### Application Port

The application listens on port **8080** (configured via `server.port=8080` in `application.properties`). The container exposes port 8080, and the Kubernetes Service maps port 80 to the container port.

---

## Troubleshooting

### Pod fails to start

```bash
# Check pod status
kubectl describe pod -n resortslite <pod-name>

# Check pod logs
kubectl logs -n resortslite <pod-name>

# Check events
kubectl get events -n resortslite --sort-by='.lastTimestamp'
```

### Health check failures

```bash
# Verify the health endpoint is responding inside the pod
kubectl exec -it -n resortslite <pod-name> -- curl -s http://localhost:8080/actuator/health

# Check probe configuration
kubectl describe pod -n resortslite <pod-name>
```

### Service issues

```bash
# Check service
kubectl describe svc -n resortslite resortslite-service

# Test connectivity from another pod
kubectl exec -it -n resortslite <pod-name> -- curl -s http://resortslite-service:80/actuator/health
```

### Ingress problems

```bash
# Check ingress
kubectl describe ingress -n resortslite resortslite-ingress

# Check ALB logs in AWS Console
# Verify the ALB was created with internet-facing scheme
```

### Image pull errors

```bash
# Verify ECR authentication
aws ecr get-login-password --region <AWS_REGION> | docker login --username AWS --password-stdin <AWS_ACCOUNT_ID>.dkr.ecr.<AWS_REGION>.amazonaws.com

# Check image exists in ECR
aws ecr describe-images --repository-name resortslite --region <AWS_REGION>
```

---

## Scaling and Management

### Horizontal Pod Autoscaler (HPA)

```bash
# Create HPA based on CPU utilization
kubectl autoscale deployment resortslite -n resortslite --cpu-percent=70 --min=2 --max=5

# Check HPA status
kubectl get hpa -n resortslite
```

### Rolling Updates

```bash
# Update the image
kubectl set image deployment/resortslite resortslite=<new-image-uri> -n resortslite

# Monitor rollout
kubectl rollout status deployment/resortslite -n resortslite

# Pause rollout if needed
kubectl rollout pause deployment/resortslite -n resortslite

# Resume rollout
kubectl rollout resume deployment/resortslite -n resortslite
```

### Rollback

```bash
# Rollback to previous revision
kubectl rollout undo deployment/resortslite -n resortslite

# Rollback to a specific revision
kubectl rollout undo deployment/resortslite -n resortslite --to-revision=<revision-number>

# View rollout history
kubectl rollout history deployment/resortslite -n resortslite
```
