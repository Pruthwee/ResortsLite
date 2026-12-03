#!/bin/bash
# Deploys the pushed ResortsLite image to AWS EKS with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="resortslite"
NAMESPACE="resortslite"

echo "=== ResortsLite: deploy to AWS EKS ==="

command -v aws >/dev/null 2>&1 || { echo "ERROR: the AWS CLI is required"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "ERROR: kubectl is required"; exit 1; }

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the full image URI with registry and tag (for example 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
    echo "ERROR: region, cluster name and image URI are required"
    exit 1
fi

read -r -p "Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip): " APP_PAYMENT_ENDPOINT
read -r -p "Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip): " APP_INVENTORY_ENDPOINT
read -r -p "Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip): " APP_NOTIFICATION_ENDPOINT

# A skipped value keeps the application's own default from application.properties
APP_PAYMENT_ENDPOINT=${APP_PAYMENT_ENDPOINT:-http://payment-svc.internal:9090/charge}
APP_INVENTORY_ENDPOINT=${APP_INVENTORY_ENDPOINT:-http://inventory-svc.internal:8081/rooms}
APP_NOTIFICATION_ENDPOINT=${APP_NOTIFICATION_ENDPOINT:-http://notify.internal:7070/send}

# The application has no credentials, so no Kubernetes Secret is created.

echo "Configuring kubectl for the EKS cluster..."
if ! aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME; then
    echo "ERROR: could not configure kubectl for cluster $CLUSTER_NAME in $AWS_REGION"
    exit 1
fi
kubectl cluster-info || exit 1

echo "Replacing the placeholders in kubernetes/deployment.yaml..."
sed -i.bak "s|{{IMAGE_URI}}|${IMAGE_URI}|g" kubernetes/deployment.yaml
sed -i.bak "s|{{APP_PAYMENT_ENDPOINT}}|${APP_PAYMENT_ENDPOINT}|g" kubernetes/deployment.yaml
sed -i.bak "s|{{APP_INVENTORY_ENDPOINT}}|${APP_INVENTORY_ENDPOINT}|g" kubernetes/deployment.yaml
sed -i.bak "s|{{APP_NOTIFICATION_ENDPOINT}}|${APP_NOTIFICATION_ENDPOINT}|g" kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the manifests..."
kubectl apply -f kubernetes/namespace.yaml || { echo "ERROR: namespace failed"; exit 1; }
kubectl apply -f kubernetes/configmap.yaml || { echo "ERROR: configmap failed"; exit 1; }
kubectl apply -f kubernetes/deployment.yaml || { echo "ERROR: deployment failed"; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "ERROR: service failed"; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "ERROR: ingress failed"; exit 1; }

echo "Waiting for the rollout..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=300s; then
    echo "ERROR: the rollout did not finish."
    echo "Rollback: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
    echo "Inspect:  kubectl describe pods -n $NAMESPACE ; kubectl logs deployment/$APP_NAME -n $NAMESPACE"
    exit 1
fi

kubectl get pods,svc,ingress -n $NAMESPACE

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
    echo "Application URL: http://$INGRESS_HOST (health: http://$INGRESS_HOST/actuator/health)"
else
    echo "The load balancer address is not ready yet. Check again with: kubectl get ingress -n $NAMESPACE"
    echo "(the AWS Load Balancer Controller must be installed in the cluster)"
fi

echo "Deployment finished. Rollback if needed: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
