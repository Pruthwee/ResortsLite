# ResortsLite — Deployment Guide

## Prerequisites and System Requirements

### Local Development
- **Java 8** (JDK 1.8)
- **Maven 3.6+**
- **Docker 20.10+**
- **Docker Compose 1.29+**

### AWS EKS Deployment
- **AWS CLI** 2.x
- **kubectl** 1.21+
- **eksctl** 0.99+
- **Docker** 20.10+
- IAM permissions for ECR, EKS, and Secrets Manager

### Application Requirements
- **Amazon ECR** repository for container images
- **Amazon ElastiCache for Redis** cluster (for session storage and caching)
- **Amazon RDS** or external database (for JDBC)
- Network connectivity between EKS nodes and all external services

## Local Setup with Docker Compose

1. Ensure Docker and Docker Compose are installed.
2. Set the required environment variables:

```bash
export DB_HOST=localhost
export DB_USER=sa
export DB_PASSWORD=
export REDIS_HOST=localhost
export REDIS_PORT=6379
export REDIS_PASSWORD=
export APP_PORT=8080
```

3. Build and run:

```bash
docker-compose up --build
```

4. Access the application at `http://localhost:8080`
5. Access the health endpoint at `http://localhost:8080/actuator/health`

## Building and Pushing the Container Image

### Using build-push.sh (Linux/macOS)

```bash
chmod +x scripts/build-push.sh
./scripts/build-push.sh
```

The script will prompt for:
- Target platform (AWS ECR or Docker Hub)
- Registry credentials and repository details
- Image tag (defaults to `latest`)

### Using build-push.bat (Windows)

```cmd
scripts\build-push.bat
```

### ECR Repository Creation

The build script automatically creates the ECR repository if it does not exist.

## AWS EKS Deployment

### 1. EKS Cluster Setup

```bash
# Create EKS cluster
eksctl create cluster --name resortslite-cluster --region us-east-1 --nodegroup-name resortslite-nodes --node-type t3.medium --nodes 2 --nodes-max 4

# Verify cluster
kubectl cluster-info
```

### 2. Deploy the Application

```bash
chmod +x scripts/deploy-image.sh
./scripts/deploy-image.sh
```

The deployment script will prompt for:
- AWS region
- EKS cluster name
- Full image URI (e.g., `123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest`)
- Environment variables (DB_HOST, DB_USER, DB_PASSWORD, REDIS_HOST, REDIS_PORT, REDIS_PASSWORD, PAYMENT_API_ENDPOINT, INVENTORY_API_ENDPOINT, NOTIFICATION_API_ENDPOINT)

### 3. Kubernetes Manifests

The following manifests are applied in order:

- **namespace.yaml** — Creates the `resortslite` namespace
- **deployment.yaml** — Deploys 2 replicas with resource limits, probes, and environment variables
- **service.yaml** — Exposes the application via ClusterIP service on port 80
- **ingress.yaml** — Creates an AWS ALB ingress for external access

### 4. Verify Deployment

```bash
# Check pods
kubectl get pods -n resortslite

# Check service
kubectl get svc -n resortslite

# Check ingress
kubectl get ingress -n resortslite

# Check rollout status
kubectl rollout status deployment/resortslite -n resortslite

# Test health endpoint
kubectl exec -n resortslite deployment/resortslite -- curl -s http://localhost:8080/actuator/health
```

## Configuration Management

### Environment Variables

| Variable | Description | Default | Required |
|----------|-------------|---------|----------|
| `APP_PORT` | Application server port | `8080` | No |
| `DB_HOST` | Database host | `localhost` | Yes |
| `DB_USER` | Database username | `sa` | Yes |
| `DB_PASSWORD` | Database password | (empty) | Yes |
| `REDIS_HOST` | Redis host for sessions/cache | `localhost` | Yes |
| `REDIS_PORT` | Redis port | `6379` | No |
| `REDIS_PASSWORD` | Redis password | (empty) | Yes |
| `PAYMENT_API_ENDPOINT` | Payment service URL | cluster-internal default | No |
| `INVENTORY_API_ENDPOINT` | Inventory service URL | cluster-internal default | No |
| `NOTIFICATION_API_ENDPOINT` | Notification service URL | cluster-internal default | No |
| `REPORT_BASE_PATH` | Report file storage path | `/app/config/reports` | No |
| `BACKUP_PATH` | Backup file storage path | `/app/config/backups` | No |
| `SPRING_PROFILES_ACTIVE` | Spring profile | `prod` | No |

### Kubernetes Secrets

Sensitive values (DB_PASSWORD, REDIS_PASSWORD) are stored in a Kubernetes Secret named `resortslite-secrets` in the `resortslite` namespace. The deployment script creates this secret automatically.

### Configuration Files

Non-sensitive configuration is managed through environment variables in the deployment manifest. Configuration files are mounted via volumes at `/app/config`.

## Security Considerations and Best Practices

1. **Credentials**: All database and Redis credentials are injected via Kubernetes Secrets, never hardcoded.
2. **Network**: The application communicates with internal services via Kubernetes DNS names, not IP addresses.
3. **Health Checks**: The application exposes `/actuator/health` for liveness and readiness probes.
4. **Non-root User**: The Docker image runs as a non-root user (UID 1001).
5. **HTTPS**: Internal service calls should use HTTPS in production. Update endpoint URLs accordingly.
6. **Redis TLS**: Enable Redis in-transit encryption and set `spring.redis.ssl=true` when using ElastiCache with encryption.
7. **Image Scanning**: Scan container images for vulnerabilities before pushing to ECR.
8. **IAM**: Use IRSA (IAM Roles for Service Accounts) for AWS service access.

## Java Notes

### JVM Settings

The container uses the following JVM settings optimized for the container's resource limits:

- `-Xmx512m` — Maximum heap size of 512 MB
- `-Xms256m` — Initial heap size of 256 MB
- `-XX:+UseContainerSupport` — Enables container-aware JVM optimizations (Java 8u252+)
- `-XX:MaxRAMPercentage=75.0` — Uses 75% of available container memory for heap

The Kubernetes deployment sets resource limits of 512Mi memory request and 1Gi memory limit, with 250m CPU request and 500m CPU limit.

### Spring Profiles

The application runs with the `prod` profile by default (`SPRING_PROFILES_ACTIVE=prod`). This profile should be used for all production deployments.

### Health Endpoints

The application uses Spring Boot Actuator for health checks:

- **Liveness Probe**: `GET /actuator/health` — Returns 200 when the application is running
- **Readiness Probe**: `GET /actuator/health` — Returns 200 when the application is ready to serve traffic

The actuator endpoints are configured in `application.properties`:

```properties
management.endpoints.web.exposure.include=health,info
management.endpoint.health.show-details=always
```

### Session Management

HTTP sessions are externalized to Redis via Spring Session. The `@EnableRedisHttpSession` annotation on the main application class ensures all `HttpSession` operations are backed by Redis, enabling horizontal scaling across multiple pod replicas.

### Caching

Application-level caching uses Redis via Spring Cache (`@Cacheable`, `@CacheEvict`). The cache type is set to Redis in `application.properties`, with a TTL of 10 minutes.

### Rollback Instructions

If a deployment fails:

```bash
# Rollback to previous revision
kubectl rollout undo deployment/resortslite -n resortslite

# Check rollout status
kubectl rollout status deployment/resortslite -n resortslite

# Describe failing pods
kubectl describe pods -n resortslite
```
