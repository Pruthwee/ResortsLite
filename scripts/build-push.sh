#!/bin/bash
set -e

echo "=== ResortsLite Build and Push Script ==="
echo ""

PROJECT_NAME="ResortsLite"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "Image name: $IMAGE_NAME"
echo ""

read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
read -p "Enter AWS account ID: " AWS_ACCOUNT_ID
read -p "Enter ECR repository name (or press Enter to use '$IMAGE_NAME'): " ECR_REPO_INPUT
ECR_REPO="${ECR_REPO_INPUT:-$IMAGE_NAME}"
read -p "Enter image tag (or press Enter for 'latest'): " IMAGE_TAG_INPUT
IMAGE_TAG="${IMAGE_TAG_INPUT:-latest}"

REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
ECR_REPO="${ECR_REPO}"
FULL_IMAGE_NAME="${REGISTRY_URL}/${ECR_REPO}:${IMAGE_TAG}"

echo ""
echo "Registry URL: $REGISTRY_URL"
echo "Repository: $ECR_REPO"
echo "Full image name: $FULL_IMAGE_NAME"
echo ""

echo "Logging in to Amazon ECR..."
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"

echo "Creating ECR repository if it does not exist..."
aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" > /dev/null 2>&1 || \
  aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"

echo "Building Docker image..."
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .

echo "Pushing Docker image..."
docker push "$FULL_IMAGE_NAME"

echo ""
echo "=== Build and push complete ==="
echo "Image: $FULL_IMAGE_NAME"
