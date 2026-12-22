#!/bin/bash
set -e
set -o pipefail

PROJECT_NAME="${PROJECT_NAME:-resortsl}"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=========================================="
echo " Build & push: ${IMAGE_NAME}"
echo "=========================================="

# --- 1. Choose the registry -------------------------------------------------
echo ""
echo "Choose a registry:"
echo "  1) AWS ECR (target platform)"
echo "  2) Docker Hub"
read -r -p "Enter choice (1 or 2): " REGISTRY_CHOICE

case "${REGISTRY_CHOICE}" in
  1)
    echo ""
    echo "--- AWS ECR ---"
    read -r -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
    read -r -p "Enter ECR repository name: " ECR_REPO
    read -r -p "Enter registry URL (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com): " REGISTRY_URL
    ;;
  2)
    echo ""
    echo "--- Docker Hub ---"
    read -r -p "Enter Docker Hub username: " DOCKER_USERNAME
    read -r -p "Enter repository name: " DOCKER_REPO
    read -r -s -p "Enter Docker Hub password: " DOCKER_PASSWORD
    echo ""
    ;;
  *)
    echo "Invalid choice: ${REGISTRY_CHOICE}" >&2
    exit 1
    ;;
esac

# --- 2. Image tag ------------------------------------------------------------
read -r -p "Enter image tag (leave empty for 'latest'): " IMAGE_TAG
IMAGE_TAG=$(echo "${IMAGE_TAG}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-' | sed 's/^-*//;s/-*$//')
if [ -z "${IMAGE_TAG}" ]; then
  IMAGE_TAG="latest"
fi

# --- 3. Build the full image name --------------------------------------------
if [ "${REGISTRY_CHOICE}" = "1" ]; then
  FULL_IMAGE_NAME="${REGISTRY_URL}/${ECR_REPO}:${IMAGE_TAG}"
else
  FULL_IMAGE_NAME="${DOCKER_USERNAME}/${DOCKER_REPO}:${IMAGE_TAG}"
fi

echo ""
echo "Image: ${FULL_IMAGE_NAME}"
echo ""

# --- 4. Build -----------------------------------------------------------------
echo "==> Building image (docker build -f Dockerfile -t ${FULL_IMAGE_NAME} .)"
docker build -f Dockerfile -t "${FULL_IMAGE_NAME}" .

# --- 5. Log in and push -------------------------------------------------------
if [ "${REGISTRY_CHOICE}" = "1" ]; then
  echo "==> Logging in to AWS ECR"
  aws ecr get-login-password --region "${AWS_REGION}" | docker login --username AWS --password-stdin "${REGISTRY_URL}"
  if ! aws ecr describe-repositories --repository-names "${ECR_REPO}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    echo "==> Creating ECR repository ${ECR_REPO}"
    aws ecr create-repository --repository-name "${ECR_REPO}" --region "${AWS_REGION}"
  fi
else
  echo "==> Logging in to Docker Hub"
  echo "${DOCKER_PASSWORD}" | docker login --username "${DOCKER_USERNAME}" --password-stdin
fi

echo "==> Pushing ${FULL_IMAGE_NAME}"
docker push "${FULL_IMAGE_NAME}"

echo ""
echo "Done: ${FULL_IMAGE_NAME} pushed."
