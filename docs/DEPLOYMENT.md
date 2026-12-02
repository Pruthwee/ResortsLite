# ResortsLite — Deployment Guide

## Prerequisites and System Requirements

### Local Development
- Java 8 (JDK 1.8)
- Maven 3.8+
- Docker 20.10+

### AWS EKS Deployment
- AWS CLI 2.x
- kubectl 1.21+
- eksctl (optional, for cluster creation)
- Docker (for building images)
- IAM permissions for ECR, EKS, and Secrets Manager

### Target Platform
- **Platform**: AWS EKS (Elastic Kubernetes Service)
- **Base image**: amazoncorretto:8
- **Java version**: Java 8
- **Build tool**: Maven
- **Framework**: Spring Boot 2.7.18

## Local Setup with Docker Compose

1. Set required environment variables:
   ```bash
   export DB_HOST=your-db-host
   export DB_USER=your-db-user
   export DB_PASSWORD=your-db-password
   export PAYMENT_API_ENDPOINT=http://your-payment-service/charge
   export INVENTORY_API_ENDPOINT=http://your-inventory-service/rooms
   export NOTIFICATION_API_ENDPOINT=http://your-notification-service/send
   ```

2. Build and run locally:
   ```bash
   docker-compose up --build
   ```

3. Access the application at `http://localhost:8080`
4. Health check endpoint: `http://localhost:8080/actuator/health`

## Building and Pushing the Container Image

### Using the build-push script (recommended)

**Linux/macOS:**
```bash
./scripts/build-push.sh
```

**Windows:**
```cmd
scripts\build-push.bat
```

The script will prompt for:
- AWS region (e.g., `us-east-1`)
- AWS account ID
- ECR repository name (defaults to `resortslite`)
- Image tag (defaults to `latest`)

It will:
1. Log in to Amazon ECR
2. Create the ECR repository if it does not exist
3. Build the Docker image with `docker build`
4. Push the image to ECR

### Manual build
```bash
docker build -f Dockerfile -t <account>.dkr.ecr.<region>.amazonaws.com/resortslite:latest .
docker push <account>.dkr.ecr.<region>.amazonaws.com/resortslite:latest
```

## AWS EKS Deployment

### EKS Cluster Setup

1. Create an EKS cluster (if not already available):
   ```bash
   eksctl create cluster --name resortslite-cluster --region us-east-1 --nodegroup-name resortslite-nodes --node-type t3.medium --nodes 2 --nodes-max 4
   ```

2. Configure kubectl:
   ```bash
   aws eks update-kubeconfig --region us-east-1 --name resortslite-cluster
   ```

3. Verify connectivity:
   ```bash
   kubectl cluster-info
   ```

### Deploying the Application

**Linux/macOS:**
```bash
./scripts/deploy-image.sh
```

**Windows:**
```cmd
scripts\deploy-image.bat
```

The script will prompt for:
- AWS region
- EKS cluster name
- Full image URI (the ECR image path with tag)
- Environment variable values (DB_HOST, DB_USER, PAYMENT_API_ENDPOINT, etc.)
- Credential values (DB_PASSWORD, SPRING_DATASOURCE_PASSWORD) — entered without echoing

The script will:
1. Configure kubectl for the EKS cluster
2. Apply the namespace
3. Create a Kubernetes Secret for credentials
4. Replace placeholders in the deployment manifest
5. Apply the deployment, service, and ingress
6. Wait for rollout to complete
7. Display pod, service, and ingress status

### Kubernetes Manifests

The `kubernetes/` directory contains:

| File | Description |
|------|-------------|
| `namespace.yaml` | Creates the `resortslite` namespace |
| `deployment.yaml` | Deployment with 2 replicas, resource limits, liveness/readiness probes, and env vars |
| `service.yaml` | ClusterIP service routing port 80 to container port 8080 |
| `ingress.yaml` | ALB ingress for `resortslite.example.com` with HTTPS |

### Rollback Instructions

If the deployment fails:
```bash
kubectl rollout undo deployment/resortslite -n resortslite
```

To check rollout status:
```bash
kubectl rollout status deployment/resortslite -n resortslite
```

### Troubleshooting

**Pod failures:**
```bash
kubectl describe pod -n resortslite <pod-name>
kubectl logs -n resortslite <pod-name>
```

**Service issues:**
```bash
kubectl get svc -n resortslite
kubectl describe svc resortslite-service -n resortslite
```

**Ingress problems:**
```bash
kubectl describe ingress resortslite-ingress -n resortslite
kubectl get ingress -n resortslite
```

Check the ALB controller logs if the ingress does not become active:
```bash
kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
```

## Configuration Management

All configuration is externalized via environment variables:

| Variable | Description | Default |
|----------|-------------|---------|
| `SPRING_PROFILES_ACTIVE` | Spring profile to activate | `prod` |
| `REPORT_PATH` | Directory for report files | `/app/reports` |
| `BACKUP_PATH` | Directory for backup files | `/app/backups` |
| `DB_HOST` | Database hostname | — |
| `DB_USER` | Database username | — |
| `DB_PASSWORD` | Database password | From Kubernetes Secret |
| `PAYMENT_API_ENDPOINT` | Payment service URL | — |
| `INVENTORY_API_ENDPOINT` | Inventory service URL | — |
| `NOTIFICATION_API_ENDPOINT` | Notification service URL | — |

Credentials are stored in Kubernetes Secrets and never in plain text in the manifests.

## Security Considerations and Best Practices

- **Secrets**: Database passwords and other credentials are stored in Kubernetes Secrets, not in ConfigMaps or plain text
- **Health checks**: The application exposes `/actuator/health` for liveness and readiness probes
- **Non-root user**: The container runs as a non-root user (`appuser`)
- **Resource limits**: CPU and memory limits are set to prevent resource exhaustion
- **Base image**: Uses `amazoncorretto:8` (Amazon Linux 2 based) for security updates
- **No package manager**: The runtime stage does not install additional packages

## EKS Scaling and Management

### Horizontal Pod Autoscaler (HPA)

To enable auto-scaling:
```bash
kubectl autoscale deployment resortslite --cpu-percent=70 --min=2 --max=5 -n resortslite
```

### Rolling Updates

To update the application:
```bash
# Update the image in the deployment
kubectl set image deployment/resortslite resortslite=<new-image-uri> -n resortslite

# Or re-run the deploy script with a new image URI
./scripts/deploy-image.sh
```

### Manual Scaling

```bash
kubectl scale deployment resortslite --replicas=3 -n resortslite
```

## Java Notes

### JVM Settings

The container uses the following JVM settings via the `JAVA_OPTS` environment variable:

- `-Xmx512m`: Maximum heap size of 512 MB
- `-Xms256m`: Initial heap size of 256 MB
- `-XX:+UseContainerSupport`: Enables container-aware JVM behavior
- `-XX:MaxRAMPercentage=75.0`: Uses 75% of the container's memory limit for the heap

These settings are tuned for the container's memory limits (512Mi requests, 1Gi limits) and ensure the JVM does not exceed the container's memory allocation.

### Spring Profiles

- The application uses the `prod` profile by default (`SPRING_PROFILES_ACTIVE=prod`)
- The `application.properties` file configures the embedded Tomcat server on port 8080
- The actuator endpoints are available on the same port (8080)

### Health Check Endpoints

The application uses Spring Boot Actuator for health checks:

- **Liveness probe**: `GET /actuator/health` on port 8080
- **Readiness probe**: `GET /actuator/health` on port 8080

The `spring-boot-starter-actuator` dependency provides the `/actuator/health` endpoint, which is used by the Kubernetes liveness and readiness probes defined in the deployment manifest.
