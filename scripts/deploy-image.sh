#!/bin/bash
set -e
set -o pipefail

PROJECT_NAME="resortslite"

echo "=== ResortsLite EKS Deployment ==="
echo ""

# Ask for AWS region and EKS cluster name
read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME
read -p "Enter full image URI (e.g., 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest): " IMAGE_URI
echo ""

# Ask for environment variables
echo "Enter values for environment variables (press Enter to skip for default):"
echo ""

read -p "Enter DB_HOST (or press Enter to skip): " DB_HOST
read -p "Enter DB_USER (or press Enter to skip): " DB_USER
read -s -p "Enter DB_PASSWORD (or press Enter to skip): " DB_PASSWORD
echo ""
read -p "Enter REDIS_HOST (or press Enter to skip): " REDIS_HOST
read -p "Enter REDIS_PORT (or press Enter to skip): " REDIS_PORT
read -s -p "Enter REDIS_PASSWORD (or press Enter to skip): " REDIS_PASSWORD
echo ""
read -p "Enter PAYMENT_API_ENDPOINT (or press Enter to skip): " PAYMENT_API_ENDPOINT
read -p "Enter INVENTORY_API_ENDPOINT (or press Enter to skip): " INVENTORY_API_ENDPOINT
read -p "Enter NOTIFICATION_API_ENDPOINT (or press Enter to skip): " NOTIFICATION_API_ENDPOINT
echo ""

echo "Configuring kubectl for EKS cluster..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"

echo "Checking cluster connectivity..."
kubectl cluster-info || exit 1

echo ""
echo "Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml

echo ""
echo "Creating Kubernetes Secret for credentials..."
SECRET_ARGS=""
if [ -n "$DB_PASSWORD" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=DB_PASSWORD=$DB_PASSWORD"
fi
if [ -n "$REDIS_PASSWORD" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=REDIS_PASSWORD=$REDIS_PASSWORD"
fi

if [ -n "$SECRET_ARGS" ]; then
    kubectl create secret generic ${PROJECT_NAME}-secrets -n ${PROJECT_NAME} $SECRET_ARGS --dry-run=client -o yaml | kubectl apply -f -
fi

echo ""
echo "Applying deployment with placeholders replaced..."
# Create a temporary copy of deployment.yaml with placeholders replaced
TEMP_DEPLOY=$(mktemp)
cp kubernetes/deployment.yaml "$TEMP_DEPLOY"

sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{DB_HOST}}|'"${DB_HOST:-db-host}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{DB_USER}}|'"${DB_USER:-dbuser}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{REDIS_HOST}}|'"${REDIS_HOST:-redis-host}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{REDIS_PORT}}|'"${REDIS_PORT:-6379}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{PAYMENT_API_ENDPOINT}}|'"${PAYMENT_API_ENDPOINT:-http://payment-svc.default.svc.cluster.local:9090/payments/charge}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{INVENTORY_API_ENDPOINT}}|'"${INVENTORY_API_ENDPOINT:-http://inventory-svc.default.svc.cluster.local:8081/rooms}"'|g' "$TEMP_DEPLOY"
sed -i.bak 's|{{NOTIFICATION_API_ENDPOINT}}|'"${NOTIFICATION_API_ENDPOINT:-http://notify.default.svc.cluster.local:7070/send}"'|g' "$TEMP_DEPLOY"

# Remove backup files
rm -f "${TEMP_DEPLOY}.bak"

kubectl apply -f "$TEMP_DEPLOY"
rm -f "$TEMP_DEPLOY"

echo ""
echo "Applying service..."
kubectl apply -f kubernetes/service.yaml

echo ""
echo "Applying ingress..."
kubectl apply -f kubernetes/ingress.yaml

echo ""
echo "Waiting for deployment rollout..."
kubectl rollout status deployment/${PROJECT_NAME} -n ${PROJECT_NAME}

echo ""
echo "=== Deployment Complete ==="
echo ""
echo "Pods:"
kubectl get pods -n ${PROJECT_NAME}
echo ""
echo "Services:"
kubectl get svc -n ${PROJECT_NAME}
echo ""
echo "Ingress:"
kubectl get ingress -n ${PROJECT_NAME}
echo ""
echo "Application URL: https://${PROJECT_NAME}.example.com"
echo ""
echo "To rollback on failure:"
echo "  kubectl rollout undo deployment/${PROJECT_NAME} -n ${PROJECT_NAME}"
