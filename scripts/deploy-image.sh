#!/bin/bash
# Deploys the pushed java-contblockers image to AWS EKS with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="java-contblockers"
NAMESPACE="java-contblockers"

command -v aws >/dev/null 2>&1 || { echo "AWS CLI is required"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "kubectl is required"; exit 1; }

echo "=== Deploy $APP_NAME to AWS EKS ==="
read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry/repository:tag): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "The region, the cluster name and the image URI are required"
  exit 1
fi

read -r -p "Enter value for SPRING_PROFILES_ACTIVE (or press Enter to skip): " SPRING_PROFILES_ACTIVE
SPRING_PROFILES_ACTIVE=${SPRING_PROFILES_ACTIVE:-prod}
read -r -p "Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip): " APP_PAYMENT_ENDPOINT
APP_PAYMENT_ENDPOINT=${APP_PAYMENT_ENDPOINT:-http://payment-svc.internal:9090/charge}
read -r -p "Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip): " APP_INVENTORY_ENDPOINT
APP_INVENTORY_ENDPOINT=${APP_INVENTORY_ENDPOINT:-http://inventory-svc.internal:8081/rooms}
read -r -p "Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip): " APP_NOTIFICATION_ENDPOINT
APP_NOTIFICATION_ENDPOINT=${APP_NOTIFICATION_ENDPOINT:-http://notify.internal:7070/send}

# The application has no credential: no Kubernetes Secret is needed.
# If one is added, create it here, after the namespace and before the deployment, with
#   kubectl create secret generic ${APP_NAME}-secrets -n ${NAMESPACE} --from-literal=KEY="$VALUE" --dry-run=client -o yaml | kubectl apply -f -

# Keep the template of deployment.yaml: the placeholders are replaced in place and restored on exit
TEMPLATE_COPY=$(mktemp)
cp kubernetes/deployment.yaml "$TEMPLATE_COPY"
cleanup() {
  cp "$TEMPLATE_COPY" kubernetes/deployment.yaml
  rm -f "$TEMPLATE_COPY" kubernetes/deployment.yaml.bak
}
trap cleanup EXIT

echo "Configuring kubectl for the cluster $CLUSTER_NAME..."
aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME || { echo "Could not configure kubectl for the EKS cluster"; exit 1; }
kubectl cluster-info || exit 1

echo "Filling in the deployment placeholders..."
sed -i.bak 's|{{IMAGE_URI}}|'$IMAGE_URI'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'$NAMESPACE'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{SPRING_PROFILES_ACTIVE}}|'$SPRING_PROFILES_ACTIVE'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_PAYMENT_ENDPOINT}}|'$APP_PAYMENT_ENDPOINT'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_INVENTORY_ENDPOINT}}|'$APP_INVENTORY_ENDPOINT'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_NOTIFICATION_ENDPOINT}}|'$APP_NOTIFICATION_ENDPOINT'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the manifests..."
kubectl apply -f kubernetes/namespace.yaml || { echo "Applying namespace.yaml failed"; exit 1; }
kubectl apply -f kubernetes/deployment.yaml || { echo "Applying deployment.yaml failed"; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "Applying service.yaml failed"; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "Applying ingress.yaml failed"; exit 1; }

echo "Waiting for the rollout..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=300s; then
  echo "The rollout failed. To go back to the previous version run"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "To inspect the pods run"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
  exit 1
fi

kubectl get pods,svc,ingress -n $NAMESPACE

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
  echo "Application URL: http://$INGRESS_HOST (health: http://$INGRESS_HOST/actuator/health)"
else
  echo "The load balancer address is not ready yet. Check later with"
  echo "  kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE"
fi
echo "Rollback if needed: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
