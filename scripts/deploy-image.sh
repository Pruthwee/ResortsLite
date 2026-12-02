#!/bin/bash
set -e
set -o pipefail

echo "=== ResortsLite Deploy to AWS EKS ==="

# Prompt for AWS details
read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME
read -p "Enter full image URI (registry/repo:tag): " IMAGE_URI

# Configure kubectl for EKS
echo "Configuring kubectl for EKS cluster..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"

# Verify cluster access
kubectl cluster-info || exit 1

# Prompt for environment variables
echo ""
echo "Enter values for environment variables (press Enter to skip):"
read -p "SERVER_PORT (default: 8080): " SERVER_PORT
read -p "REDIS_HOST: " REDIS_HOST
read -p "REDIS_PORT (default: 6379): " REDIS_PORT
read -p "REDIS_SSL (default: false): " REDIS_SSL
read -p "REPORT_BASE_PATH (default: /app/reports): " REPORT_BASE_PATH
read -p "BACKUP_PATH (default: /app/backups): " BACKUP_PATH
read -p "PAYMENT_API_ENDPOINT: " PAYMENT_API_ENDPOINT
read -p "INVENTORY_API_ENDPOINT: " INVENTORY_API_ENDPOINT
read -p "NOTIFICATION_API_ENDPOINT: " NOTIFICATION_API_ENDPOINT

# Prompt for credentials (without echoing)
echo ""
echo "Enter credential values (input will not be echoed):"
read -s -p "REDIS_PASSWORD: " REDIS_PASSWORD
echo ""

# Set defaults
SERVER_PORT="${SERVER_PORT:-8080}"
REDIS_PORT="${REDIS_PORT:-6379}"
REDIS_SSL="${REDIS_SSL:-false}"
REPORT_BASE_PATH="${REPORT_BASE_PATH:-/app/reports}"
BACKUP_PATH="${BACKUP_PATH:-/app/backups}"

# Apply namespace
echo "Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml

# Create Secret for credentials
echo "Creating Kubernetes Secret..."
kubectl create secret generic resortslite-secrets -n resortslite \
    --from-literal=REDIS_PASSWORD="$REDIS_PASSWORD" \
    --dry-run=client -o yaml | kubectl apply -f -

# Replace placeholders in deployment.yaml
echo "Deploying application..."
sed -i.bak "s|{{IMAGE_URI}}|$IMAGE_URI|g" kubernetes/deployment.yaml
sed -i.bak "s|{{SERVER_PORT}}|$SERVER_PORT|g" kubernetes/deployment.yaml
sed -i.bak "s|{{REDIS_HOST}}|$REDIS_HOST|g" kubernetes/deployment.yaml
sed -i.bak "s|{{REDIS_PORT}}|$REDIS_PORT|g" kubernetes/deployment.yaml
sed -i.bak "s|{{REDIS_SSL}}|$REDIS_SSL|g" kubernetes/deployment.yaml
sed -i.bak "s|{{REPORT_BASE_PATH}}|$REPORT_BASE_PATH|g" kubernetes/deployment.yaml
sed -i.bak "s|{{BACKUP_PATH}}|$BACKUP_PATH|g" kubernetes/deployment.yaml
sed -i.bak "s|{{PAYMENT_API_ENDPOINT}}|$PAYMENT_API_ENDPOINT|g" kubernetes/deployment.yaml
sed -i.bak "s|{{INVENTORY_API_ENDPOINT}}|$INVENTORY_API_ENDPOINT|g" kubernetes/deployment.yaml
sed -i.bak "s|{{NOTIFICATION_API_ENDPOINT}}|$NOTIFICATION_API_ENDPOINT|g" kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

# Apply deployment, service, and ingress
kubectl apply -f kubernetes/deployment.yaml
kubectl apply -f kubernetes/service.yaml
kubectl apply -f kubernetes/ingress.yaml

# Wait for deployment rollout
echo "Waiting for deployment rollout..."
kubectl rollout status deployment/resortslite -n resortslite

# Show resources
echo ""
echo "=== Deployment Status ==="
kubectl get pods,svc,ingress -n resortslite

# Show application URL
echo ""
echo "=== Application URL ==="
echo "https://resortslite.example.com"
echo ""
echo "=== Deployment complete ==="
echo "If the deployment fails, roll back with:"
echo "  kubectl rollout undo deployment/resortslite -n resortslite"
