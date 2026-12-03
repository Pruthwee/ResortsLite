#!/bin/bash
set -e
set -o pipefail

PROJECT_NAME="resortslite"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=== Deploy $IMAGE_NAME to AWS EKS ==="

read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME
read -p "Enter full image URI (with registry and tag): " IMAGE_URI

echo "Configuring kubectl for EKS cluster: $CLUSTER_NAME in $AWS_REGION"
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"

echo "Checking cluster connectivity..."
kubectl cluster-info || exit 1

# Collect credentials (read without echoing)
echo "Enter credentials for the application (these will be stored in a Kubernetes Secret):"
read -s -p "Enter DB_PASSWORD (or press Enter to skip): " DB_PASSWORD
echo ""
read -s -p "Enter DB_USERNAME (or press Enter to skip): " DB_USERNAME
echo ""
read -s -p "Enter DB_HOST (or press Enter to skip): " DB_HOST
echo ""
read -s -p "Enter PAYMENT_API_URL (or press Enter to skip): " PAYMENT_API_URL
echo ""

# Build secret creation command
SECRET_ARGS=""
if [ -n "$DB_PASSWORD" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=DB_PASSWORD=\"$DB_PASSWORD\""
fi
if [ -n "$DB_USERNAME" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=DB_USERNAME=\"$DB_USERNAME\""
fi
if [ -n "$DB_HOST" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=DB_HOST=\"$DB_HOST\""
fi
if [ -n "$PAYMENT_API_URL" ]; then
    SECRET_ARGS="$SECRET_ARGS --from-literal=PAYMENT_API_URL=\"$PAYMENT_API_URL\""
fi

# Create Secret if any credentials were provided
if [ -n "$SECRET_ARGS" ]; then
    echo "Creating Kubernetes Secret..."
    eval "kubectl create secret generic ${IMAGE_NAME}-secrets -n ${IMAGE_NAME} $SECRET_ARGS --dry-run=client -o yaml | kubectl apply -f -"
fi

# Collect environment variables (non-credential)
read -p "Enter CONFIG_PATH (or press Enter to skip): " ENV_CONFIG_PATH
read -p "Enter BACKUP_PATH (or press Enter to skip): " ENV_BACKUP_PATH
read -p "Enter SPRING_PROFILES_ACTIVE (or press Enter to skip): " ENV_SPRING_PROFILES_ACTIVE
read -p "Enter TZ (or press Enter to skip): " ENV_TZ
read -p "Enter JAVA_OPTS (or press Enter to skip): " ENV_JAVA_OPTS

# Apply namespace
echo "Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml

# Apply configmap if env vars were provided
if [ -n "$ENV_CONFIG_PATH" ] || [ -n "$ENV_BACKUP_PATH" ] || [ -n "$ENV_SPRING_PROFILES_ACTIVE" ] || [ -n "$ENV_TZ" ] || [ -n "$ENV_JAVA_OPTS" ]; then
    echo "Creating ConfigMap..."
    CM_ARGS=""
    [ -n "$ENV_CONFIG_PATH" ] && CM_ARGS="$CM_ARGS --from-literal=CONFIG_PATH=\"$ENV_CONFIG_PATH\""
    [ -n "$ENV_BACKUP_PATH" ] && CM_ARGS="$CM_ARGS --from-literal=BACKUP_PATH=\"$ENV_BACKUP_PATH\""
    [ -n "$ENV_SPRING_PROFILES_ACTIVE" ] && CM_ARGS="$CM_ARGS --from-literal=SPRING_PROFILES_ACTIVE=\"$ENV_SPRING_PROFILES_ACTIVE\""
    [ -n "$ENV_TZ" ] && CM_ARGS="$CM_ARGS --from-literal=TZ=\"$ENV_TZ\""
    [ -n "$ENV_JAVA_OPTS" ] && CM_ARGS="$CM_ARGS --from-literal=JAVA_OPTS=\"$ENV_JAVA_OPTS\""
    eval "kubectl create configmap ${IMAGE_NAME}-config -n ${IMAGE_NAME} $CM_ARGS --dry-run=client -o yaml | kubectl apply -f -"
fi

# Replace placeholders in deployment.yaml
echo "Preparing deployment manifests..."
sed -i.bak "s|{{IMAGE_URI}}|${IMAGE_URI}|g" kubernetes/deployment.yaml
sed -i.bak "s|{{NAMESPACE}}|${IMAGE_NAME}|g" kubernetes/deployment.yaml
if [ -n "$ENV_CONFIG_PATH" ]; then
    sed -i.bak "s|{{CONFIG_PATH}}|${ENV_CONFIG_PATH}|g" kubernetes/deployment.yaml
fi
if [ -n "$ENV_BACKUP_PATH" ]; then
    sed -i.bak "s|{{BACKUP_PATH}}|${ENV_BACKUP_PATH}|g" kubernetes/deployment.yaml
fi
if [ -n "$ENV_SPRING_PROFILES_ACTIVE" ]; then
    sed -i.bak "s|{{SPRING_PROFILES_ACTIVE}}|${ENV_SPRING_PROFILES_ACTIVE}|g" kubernetes/deployment.yaml
fi
if [ -n "$ENV_TZ" ]; then
    sed -i.bak "s|{{TZ}}|${ENV_TZ}|g" kubernetes/deployment.yaml
fi
if [ -n "$ENV_JAVA_OPTS" ]; then
    sed -i.bak "s|{{JAVA_OPTS}}|${ENV_JAVA_OPTS}|g" kubernetes/deployment.yaml
fi

# Remove backup files
rm -f kubernetes/deployment.yaml.bak

# Apply deployment, service, and ingress
echo "Applying deployment..."
kubectl apply -f kubernetes/deployment.yaml

echo "Applying service..."
kubectl apply -f kubernetes/service.yaml

echo "Applying ingress..."
kubectl apply -f kubernetes/ingress.yaml

# Wait for rollout
echo "Waiting for deployment rollout..."
kubectl rollout status deployment/${IMAGE_NAME} -n ${IMAGE_NAME}

# Show status
echo "=== Deployment Status ==="
kubectl get pods,svc,ingress -n ${IMAGE_NAME}

echo ""
echo "Application URL: http://${IMAGE_NAME}.example.com"
echo ""
echo "=== Deployment Complete ==="
