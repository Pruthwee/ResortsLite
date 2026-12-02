#!/bin/bash
# Deploys the pushed image to AWS EKS. Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="withblocker"
NAMESPACE="withblocker"

echo "=== Deploy ${APP_NAME} to AWS EKS ==="

command -v aws >/dev/null 2>&1 || { echo "The AWS CLI is required but not installed."; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "kubectl is required but not installed."; exit 1; }

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the full image URI (registry/repository:tag): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
    echo "The region, the cluster name and the image URI are required."
    exit 1
fi

# Environment variables of the application (press Enter to keep the default of application.properties)
read -r -p "Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip): " APP_PAYMENT_ENDPOINT
APP_PAYMENT_ENDPOINT=${APP_PAYMENT_ENDPOINT:-http://payment-svc.internal:9090/charge}
read -r -p "Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip): " APP_INVENTORY_ENDPOINT
APP_INVENTORY_ENDPOINT=${APP_INVENTORY_ENDPOINT:-http://inventory-svc.internal:8081/rooms}
read -r -p "Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip): " APP_NOTIFICATION_ENDPOINT
APP_NOTIFICATION_ENDPOINT=${APP_NOTIFICATION_ENDPOINT:-http://notify.internal:7070/send}

# The manifests are filled in place, so keep the templates and restore them on exit
TEMPLATE_DIR=$(mktemp -d)
cp kubernetes/deployment.yaml "$TEMPLATE_DIR/deployment.yaml"
restore_templates() {
    cp "$TEMPLATE_DIR/deployment.yaml" kubernetes/deployment.yaml
    rm -rf "$TEMPLATE_DIR"
    rm -f kubernetes/*.bak
}
trap restore_templates EXIT

echo "Configuring kubectl for cluster ${CLUSTER_NAME} in ${AWS_REGION} ..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" || { echo "Could not configure kubectl for the cluster."; exit 1; }
kubectl cluster-info || exit 1

echo "Filling in the placeholders ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_PAYMENT_ENDPOINT}}|'"$APP_PAYMENT_ENDPOINT"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_INVENTORY_ENDPOINT}}|'"$APP_INVENTORY_ENDPOINT"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APP_NOTIFICATION_ENDPOINT}}|'"$APP_NOTIFICATION_ENDPOINT"'|g' kubernetes/deployment.yaml
rm -f kubernetes/*.bak

echo "Applying the manifests ..."
kubectl apply -f kubernetes/namespace.yaml || { echo "Applying the namespace failed."; exit 1; }
# The application has no credentials, so there is no Secret to create. If you add one, create it here with
# kubectl create secret generic ${APP_NAME}-secrets -n ${NAMESPACE} --from-literal=KEY="$VALUE" --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f kubernetes/configmap.yaml || { echo "Applying the ConfigMap failed."; exit 1; }
kubectl apply -f kubernetes/deployment.yaml || { echo "Applying the deployment failed."; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "Applying the service failed."; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "Applying the ingress failed."; exit 1; }

echo "Waiting for the rollout ..."
if ! kubectl rollout status deployment/${APP_NAME} -n ${NAMESPACE} --timeout=300s; then
    echo "The rollout failed. To go back to the previous version run:"
    echo "  kubectl rollout undo deployment/${APP_NAME} -n ${NAMESPACE}"
    echo "To inspect the pods run:"
    echo "  kubectl describe pods -l app=${APP_NAME} -n ${NAMESPACE}"
    echo "  kubectl logs -l app=${APP_NAME} -n ${NAMESPACE} --tail=100"
    exit 1
fi

kubectl get pods,svc,ingress -n ${NAMESPACE}

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n ${NAMESPACE} -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
    echo "Application URL: http://${INGRESS_HOST}/ (health: http://${INGRESS_HOST}/actuator/health)"
else
    echo "The load balancer address is not ready yet. Check later with: kubectl get ingress -n ${NAMESPACE}"
fi
echo "Deployment finished."
