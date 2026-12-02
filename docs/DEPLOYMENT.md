# ResortsLite — Deployment Guide

## Prerequisites and System Requirements

### Local Development
- **Java**: JDK 8 (JAVA_HOME set)
- **Maven**: 3.6+
- **Docker**: 20.10+
- **Docker Compose**: 1.29+

### AWS EKS Deployment
- **AWS CLI**: 2.x
- **kubectl**: 1.21+ (matching your EKS cluster version)
- **eksctl**: 0.100+ (optional, for cluster creation)
- **IAM Permissions**: `eks:DescribeCluster`, `ecr:GetAuthorizationToken`, `ecr:BatchGetImage`, `ecr:PutImage`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerToRepository`
- **Docker**: for building and pushing images

## Local Setup with Docker Compose

1. Ensure Docker is running.
2. Set the required environment variables:

```bash
export REDIS_HOST=localhost
export REDIS_PASSWORD=your-redis-password
export PAYMENT_API_ENDPOINT=http://localhost:9090/payments/charge
export INVENTORY_API_ENDPOINT=http://localhost:8081/rooms
export NOTIFICATION_API_ENDPOINT=http://localhost:7070/send
```

3. Build and start the application:

```bash
docker-compose up --build
```

4. The application will be available at `http://localhost:8080`.
5. Health check endpoint: `http://localhost:8080/actuator/health`.
6. H2 Console: `http://localhost:8080/h2-console`.

### Docker Compose Volumes
- `reports-data`: persists report files at `/app/reports`
- `backups-data`: persists backup files at `/app/backups`

## Building and Pushing the Image

### Using the Shell Script (Linux/macOS)

```bash
./scripts/build-push.sh
```

The script will prompt for:
1. Target platform (AWS ECR or Docker Hub)
2. AWS region and ECR repository name (for ECR), or Docker Hub username (for Docker Hub)
3. Image tag (defaults to `latest`)

### Using the Batch Script (Windows)

```cmd
scripts\build-push.bat
```

### Manual Build

```bash
# AWS ECR
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account>.dkr.ecr.us-east-1.amazonaws.com
aws ecr create-repository --repository-name resortslite --region us-east-1
docker build -f Dockerfile -t <account>.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest .
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest

# Docker Hub
docker build -f Dockerfile -t <username>/resortslite:latest .
docker push <username>/resortslite:latest
```

## AWS EKS Deployment

### EKS Cluster Setup

If you need to create a new EKS cluster:

```bash
# Create EKS cluster with eksctl
eksctl create cluster \
  --name resortslite-cluster \
  --region us-east-1 \
  --nodegroup-name resortslite-nodes \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-min 2 \
  --nodes-max 4

# Configure kubectl
aws eks update-kubeconfig --region us-east-1 --name resortslite-cluster
```

### Deploying the Application

1. Push the image to ECR (see above).
2. Run the deployment script:

```bash
./scripts/deploy-image.sh
```

The script will prompt for:
- AWS region
- EKS cluster name
- Full image URI (e.g., `123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest`)
- Environment variables (SERVER_PORT, REDIS_HOST, REDIS_PORT, etc.)
- Redis password (entered securely, not echoed)

3. The script will:
   - Configure kubectl for your EKS cluster
   - Apply the namespace
   - Create a Kubernetes Secret for the Redis password
   - Replace placeholders in the deployment manifest
   - Apply deployment, service, and ingress manifests
   - Wait for the rollout to complete
   - Display pod, service, and ingress status

### Manual Deployment

```bash
# 1. Apply namespace
kubectl apply -f kubernetes/namespace.yaml

# 2. Create secrets
kubectl create secret generic resortslite-secrets -n resortslite \
  --from-literal=REDIS_PASSWORD=your-redis-password \
  --dry-run=client -o yaml | kubectl apply -f -

# 3. Replace placeholders in deployment.yaml
sed -i.bak "s|{{IMAGE_URI}}|<account>.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest|g" kubernetes/deployment.yaml
sed -i.bak "s|{{REDIS_HOST}}|redis-cluster.xxx.cache.amazonaws.com|g" kubernetes/deployment.yaml
# ... replace other placeholders ...
rm -f kubernetes/deployment.yaml.bak

# 4. Apply manifests
kubectl apply -f kubernetes/deployment.yaml
kubectl apply -f kubernetes/service.yaml
kubectl apply -f kubernetes/ingress.yaml

# 5. Wait for rollout
kubectl rollout status deployment/resortslite -n resortslite
```

### Kubernetes Manifests Overview

#### namespace.yaml
Creates the `resortslite` namespace for all resources.

#### deployment.yaml
- **Replicas**: 2 (for high availability)
- **Container**: `resortslite` with the built image
- **Port**: 8080
- **Environment Variables**: Configured via placeholders, replaced at deploy time
- **Credentials**: Redis password from Kubernetes Secret `resortslite-secrets`
- **Resources**: 250m CPU / 512Mi memory (requests), 500m CPU / 1Gi memory (limits)
- **Liveness Probe**: HTTP GET on `/actuator/health` (30s initial delay, 15s interval)
- **Readiness Probe**: HTTP GET on `/actuator/health` (15s initial delay, 10s interval)

#### service.yaml
- **Type**: ClusterIP
- **Port**: 80 → targetPort 8080
- Routes traffic to pods with label `app: resortslite`

#### ingress.yaml
- **Ingress Class**: ALB (AWS Load Balancer Controller)
- **Scheme**: internet-facing
- **Host**: `resortslite.example.com`
- **Path**: `/` → service port 80

### Application URL
After deployment, access the application at: `https://resortslite.example.com`

## Configuration Management

### Environment Variables

| Variable | Description | Default | Source |
|---|---|---|---|
| `SERVER_PORT` | Application server port | `8080` | ConfigMap / env |
| `REDIS_HOST` | Redis host for sessions and cache | `localhost` | ConfigMap / env |
| `REDIS_PORT` | Redis port | `6379` | ConfigMap / env |
| `REDIS_PASSWORD` | Redis authentication password | — | Kubernetes Secret |
| `REDIS_SSL` | Enable Redis TLS | `false` | ConfigMap / env |
| `REPORT_BASE_PATH` | Report file storage path | `/app/reports` | ConfigMap / env |
| `BACKUP_PATH` | Backup file storage path | `/app/backups` | ConfigMap / env |
| `PAYMENT_API_ENDPOINT` | Payment service URL | — | ConfigMap / env |
| `INVENTORY_API_ENDPOINT` | Inventory service URL | — | ConfigMap / env |
| `NOTIFICATION_API_ENDPOINT` | Notification service URL | — | ConfigMap / env |
| `SPRING_PROFILES_ACTIVE` | Spring profile | `prod` | env |

### Kubernetes Secret
The `resortslite-secrets` Secret stores the Redis password. It is created during deployment via:

```bash
kubectl create secret generic resortslite-secrets -n resortslite \
  --from-literal=REDIS_PASSWORD=<value>
```

### H2 Database
The application uses H2 in-memory database for local development (configured in `application.properties`). In production, replace with an external database by setting `SPRING_DATASOURCE_URL`, `SPRING_DATASOURCE_USERNAME`, and `SPRING_DATASOURCE_PASSWORD` environment variables.

## Health Check Endpoint

The application exposes health check endpoints via Spring Boot Actuator:

- **Liveness**: `GET /actuator/health` — returns 200 when the application is running
- **Readiness**: `GET /actuator/health` — returns 200 when the application is ready to serve traffic
- **Info**: `GET /actuator/info` — returns application information

These endpoints are used by Kubernetes liveness and readiness probes.

## Security Considerations and Best Practices

1. **Credentials**: Never hardcode credentials in source code or configuration files. All credentials are externalized via environment variables and Kubernetes Secrets.
2. **Redis**: Use AWS ElastiCache for Redis in production with in-transit encryption (TLS) enabled.
3. **Network**: The ALB ingress is internet-facing; consider restricting access with WAF or security groups.
4. **Image Scanning**: Scan container images for vulnerabilities before pushing to ECR.
5. **Least Privilege**: The EKS service account should have minimal IAM permissions.
6. **HTTPS**: The ingress terminates TLS; ensure certificate management via AWS Certificate Manager.
7. **Pod Security**: The container runs as a non-root user (UID 1000).

## Java Notes

### JVM Settings
The container runs with the following JVM options:
- `-Xmx512m` — maximum heap size
- `-Xms256m` — initial heap size
- `-XX:+UseContainerSupport` — enables container-aware memory management
- `-XX:MaxRAMPercentage=75.0` — uses 75% of container memory for heap

These settings are tuned for the Kubernetes resource limits (512Mi request, 1Gi limit).

### Spring Profiles
The application uses the `prod` profile by default (`SPRING_PROFILES_ACTIVE=prod`). Profile-specific configuration can be added via `application-prod.yml`.

### Actuator Endpoints
Spring Boot Actuator provides health check and monitoring endpoints:
- `/actuator/health` — health status
- `/actuator/info` — application info

The management endpoints are exposed on the same port (8080) with `management.endpoints.web.exposure.include=health,info`.

### Session Management
Sessions are stored in Redis via Spring Session (`@EnableRedisHttpSession`), enabling horizontal scaling across multiple pod replicas without sticky sessions.

### Caching
The application uses Redis-backed caching (`@EnableCaching`) with Spring Cache abstraction, replacing the previous in-memory HashMap cache.

## Troubleshooting

### Pod Failures
```bash
# Check pod status
kubectl get pods -n resortslite

# Check pod logs
kubectl logs -n resortslite <pod-name>

# Describe pod for events
kubectl describe pod -n resortslite <pod-name>
```

### Service Issues
```bash
# Check service
kubectl get svc -n resortslite

# Test connectivity from within a pod
kubectl exec -it -n resortslite <pod-name> -- curl -v http://resortslite-service:80/actuator/health
```

### Ingress Problems
```bash
# Check ingress
kubectl get ingress -n resortslite

# Check ALB target groups
kubectl describe ingress -n resortslite resortslite-ingress
```

### Rolling Back
```bash
# Rollback deployment
kubectl rollout undo deployment/resortslite -n resortslite

# Check rollout status
kubectl rollout status deployment/resortslite -n resortslite
```

### Scaling
```bash
# Scale deployment
kubectl scale deployment/resortslite --replicas=3 -n resortslite

# Horizontal Pod Autoscaler (manual setup)
kubectl autoscale deployment/resortslite --cpu-percent=70 --min=2 --max=10 -n resortslite
```
