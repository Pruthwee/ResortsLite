#!/bin/bash
set -e
set -o pipefail

echo "=== ResortsLite Deploy to AWS EKS ==="
echo ""

PROJECT_NAME="ResortsLite"
NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME
read -p "Enter full image URI (registry/repo:tag): " IMAGE_URI

# Collect environment variable values for the application
echo ""
echo "Enter values for application environment variables:"
echo "(Press Enter to skip a variable — it will use the placeholder)"
echo ""

read -p "Enter value for DB_HOST (or press Enter to skip): " DB_HOST_VALUE
read -p "Enter value for DB_USER (or press Enter to skip): " DB_USER_VALUE
read -p "Enter value for PAYMENT_API_ENDPOINT (or press Enter to skip): " PAYMENT_API_VALUE
read -p "Enter value for INVENTORY_API_ENDPOINT (or press Enter to skip): " INVENTORY_API_VALUE
read -p "Enter value for NOTIFICATION_API_ENDPOINT (or press Enter to skip): " NOTIFICATION_API_VALUE

# Collect credential values (without echoing)
echo ""
echo "Enter credential values (not echoed):"
echo ""
read -s -p "Enter DB_PASSWORD: " DB_PASSWORD_VALUE
echo ""
read -s -p "Enter SPRING_DATASOURCE_PASSWORD: " SPRING_DATASOURCE_PASSWORD_VALUE
echo ""

echo "Configuring kubectl for EKS cluster..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"

echo "Checking cluster connectivity..."
kubectl cluster-info || exit 1

echo "Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml

# Create Secret for credentials
echo "Creating Kubernetes Secret for credentials..."
SECRET_ARGS=""
if [ -n "$DB_PASSWORD_VALUE" ]; then
  SECRET_ARGS="$SECRET_ARGS --from-literal=DB_PASSWORD=$DB_PASSWORD_VALUE"
fi
if [ -n "$SPRING_DATASOURCE_PASSWORD_VALUE" ]; then
  SECRET_ARGS="$SECRET_ARGS --from-literal=SPRING_DATASOURCE_PASSWORD=$SPRING_DATASOURCE_PASSWORD_VALUE"
fi

if [ -n "$SECRET_ARGS" ]; then
  kubectl create secret generic "${NAME}-secrets" -n "$NAME" $SECRET_ARGS --dry-run=client -o yaml | kubectl apply -f -
fi

# Replace placeholders in deployment.yaml
echo "Replacing placeholders in deployment.yaml..."
cp kubernetes/deployment.yaml kubernetes/deployment.yaml.bak
sed -i.bak "s|{{IMAGE_URI}}|$IMAGE_URI|g" kubernetes/deployment.yaml
sed -i.bak "s|{{NAMESPACE}}|$NAME|g" kubernetes/deployment.yaml

if [ -n "$DB_HOST_VALUE" ]; then
  sed -i.bak "s|{{DB_HOST}}|$DB_HOST_VALUE|g" kubernetes/deployment.yaml
fi
if [ -n "$DB_USER_VALUE" ]; then
  sed -i.bak "s|{{DB_USER}}|$DB_USER_VALUE|g" kubernetes/deployment.yaml
fi
if [ -n "$PAYMENT_API_VALUE" ]; then
  sed -i.bak "s|{{PAYMENT_API_ENDPOINT}}|$PAYMENT_API_VALUE|g" kubernetes/deployment.yaml
fi
if [ -n "$INVENTORY_API_VALUE" ]; then
  sed -i.bak "s|{{INVENTORY_API_ENDPOINT}}|$INVENTORY_API_VALUE|g" kubernetes/deployment.yaml
fi
if [ -n "$NOTIFICATION_API_VALUE" ]; then
  sed -i.bak "s|{{NOTIFICATION_API_ENDPOINT}}|$NOTIFICATION_API_VALUE|g" kubernetes/deployment.yaml
fi

rm -f kubernetes/deployment.yaml.bak

# Apply deployment, service, and ingress
echo "Applying deployment..."
kubectl apply -f kubernetes/deployment.yaml

echo "Applying service..."
kubectl apply -f kubernetes/service.yaml

echo "Applying ingress..."
kubectl apply -f kubernetes/ingress.yaml

echo "Waiting for deployment rollout..."
kubectl rollout status deployment/${NAME} -n ${NAME}

echo ""
echo "=== Deployment complete ==="
echo ""
echo "Pods:"
kubectl get pods -n ${NAME}
echo ""
echo "Services:"
kubectl get svc -n ${NAME}
echo ""
echo "Ingress:"
kubectl get ingress -n ${NAME}
echo ""
echo "Application URL: http://${NAME}.example.com"
echo ""
echo "To rollback: kubectl rollout undo deployment/${NAME} -n ${NAME}"

