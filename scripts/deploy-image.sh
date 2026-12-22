#!/bin/bash
set -e
set -o pipefail

PROJECT_NAME="${PROJECT_NAME:-resortsl}"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=========================================="
echo " Deploy image: ${IMAGE_NAME}"
echo "=========================================="

# --- 1. Cluster details & image URI ------------------------------------------
echo ""
echo "Enter the target platform's cluster details:"
read -r -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
read -r -p "Enter EKS cluster name: " CLUSTER_NAME
read -r -p "Enter full image URI (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com/${IMAGE_NAME}:latest): " IMAGE_URI

# --- 2. Environment variables -------------------------------------------------
declare -A DEFAULTS=(
  [APP_PAYMENT_ENDPOINT]="http://payment-svc.internal:9090/charge"
  [APP_INVENTORY_ENDPOINT]="http://inventory-svc.internal:8081/rooms"
  [APP_NOTIFICATION_ENDPOINT]="http://notify.internal:7070/send"
  [REPORT_BASE_PATH]="/app/reports/"
  [BACKUP_PATH]="/app/backups/"
)

echo ""
echo "Enter the environment variables the application's configuration needs (Enter to keep the application default):"
for VAR in APP_PAYMENT_ENDPOINT APP_INVENTORY_ENDPOINT APP_NOTIFICATION_ENDPOINT REPORT_BASE_PATH BACKUP_PATH; do
  read -r -p "Enter value for ${VAR} (or press Enter to skip): " VALUE
  if [ -z "${VALUE}" ]; then
    VALUE="${DEFAULTS[${VAR}]}"
    echo "  -> Using default: ${VALUE}"
  fi
  printf -v "${VAR}" '%s' "${VALUE}"
done

NAMESPACE="resortsl"

# --- 3. Configure kubectl ------------------------------------------------------
echo ""
echo "==> Configuring kubectl for EKS cluster ${CLUSTER_NAME} (${AWS_REGION})"
if ! aws eks update-kubeconfig --region "${AWS_REGION}" --name "${CLUSTER_NAME}"; then
  echo "Error: could not configure kubectl for cluster ${CLUSTER_NAME}" >&2
  echo "Check: AWS credentials, the region and the cluster name, then re-run."
  exit 1
fi

if ! kubectl cluster-info; then
  echo "Error: kubectl cannot reach the cluster. Is 'aws eks update-kubeconfig' configured?" >&2
  exit 1
fi

# --- 4. Apply the namespace -----------------------------------------------------
echo ""
echo "==> Applying namespace ${NAMESPACE}"
if ! kubectl apply -f kubernetes/namespace.yaml; then
  echo "Error: failed to apply namespace.yaml" >&2
  echo "Rollback instructions:"
  echo "  kubectl get all -n ${NAMESPACE}"
  exit 1
fi

# --- 5. Credentials: this application has none ---------------------------------
echo ""
echo "==> Credential check"
echo "This application reads no credential environment variables; the Secret ${IMAGE_NAME}-secrets is not created."

# --- 6. Substitute every placeholder -------------------------------------------
echo ""
echo "==> Substituting image and environment variable placeholders"
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml kubernetes/service.yaml kubernetes/ingress.yaml
rm -f kubernetes/deployment.yaml.bak kubernetes/service.yaml.bak kubernetes/ingress.yaml.bak
sed -i.bak 's|{{APP_PAYMENT_ENDPOINT}}|'"$APP_PAYMENT_ENDPOINT"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak
sed -i.bak 's|{{APP_INVENTORY_ENDPOINT}}|'"$APP_INVENTORY_ENDPOINT"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak
sed -i.bak 's|{{APP_NOTIFICATION_ENDPOINT}}|'"$APP_NOTIFICATION_ENDPOINT"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak
sed -i.bak 's|{{REPORT_BASE_PATH}}|'"$REPORT_BASE_PATH"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak
sed -i.bak 's|{{BACKUP_PATH}}|'"$BACKUP_PATH"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

# --- 7. Apply the deployment -----------------------------------------------------
echo ""
echo "==> Applying deployment.yaml"
if ! kubectl apply -f kubernetes/deployment.yaml; then
  echo "Error: failed to apply deployment.yaml" >&2
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/${IMAGE_NAME} -n ${NAMESPACE}"
  exit 1
fi

echo "==> Applying service.yaml"
if ! kubectl apply -f kubernetes/service.yaml; then
  echo "Error: failed to apply service.yaml" >&2
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/${IMAGE_NAME} -n ${NAMESPACE}"
  exit 1
fi

echo "==> Applying ingress.yaml"
if ! kubectl apply -f kubernetes/ingress.yaml; then
  echo "Error: failed to apply ingress.yaml" >&2
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/${IMAGE_NAME} -n ${NAMESPACE}"
  exit 1
fi

# --- 8. Wait for rollout ----------------------------------------------------------
echo ""
echo "==> Waiting for rollout of deployment/${IMAGE_NAME}"
if ! kubectl rollout status deployment/${IMAGE_NAME} -n "${NAMESPACE}"; then
  echo "Error: deployment did not become ready" >&2
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/${IMAGE_NAME} -n ${NAMESPACE}"
  echo "  kubectl rollout status deployment/${IMAGE_NAME} -n ${NAMESPACE}"
  exit 1
fi

# --- 9. Show the result ----------------------------------------------------------
echo ""
echo "==> kubectl get pods,svc,ingress -n ${NAMESPACE}"
kubectl get pods,svc,ingress -n "${NAMESPACE}"

echo ""
echo "==> Application URL"
INGRESS_HOST=$(kubectl get ingress ${IMAGE_NAME}-ingress -n "${NAMESPACE}" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "${INGRESS_HOST}" ]; then
  echo "https://${INGRESS_HOST}"
else
  echo "Ingress is still provisioning; check later with:"
  echo "  kubectl get ingress ${IMAGE_NAME}-ingress -n ${NAMESPACE}"
fi

echo ""
echo "Deployment of ${IMAGE_NAME} is complete."
