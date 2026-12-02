@echo off
setlocal enabledelayedexpansion

echo === ResortsLite Build and Push Script ===
echo.

set "PROJECT_NAME=ResortsLite"
set "IMAGE_NAME=%PROJECT_NAME%"
echo Image name: %IMAGE_NAME%
echo.

set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
set /p AWS_ACCOUNT_ID="Enter AWS account ID: "
set /p ECR_REPO_INPUT="Enter ECR repository name (or press Enter to use '%IMAGE_NAME%'): "
if "%ECR_REPO_INPUT%"=="" (
  set "ECR_REPO=%IMAGE_NAME%"
) else (
  set "ECR_REPO=%ECR_REPO_INPUT%"
)
set /p IMAGE_TAG_INPUT="Enter image tag (or press Enter for 'latest'): "
if "%IMAGE_TAG_INPUT%"=="" (
  set "IMAGE_TAG=latest"
) else (
  set "IMAGE_TAG=%IMAGE_TAG_INPUT%"
)

set "REGISTRY_URL=%AWS_ACCOUNT_ID%.dkr.ecr.%AWS_REGION%.amazonaws.com"
set "FULL_IMAGE_NAME=%REGISTRY_URL%/%ECR_REPO%:%IMAGE_TAG%"

echo.
echo Registry URL: %REGISTRY_URL%
echo Repository: %ECR_REPO%
echo Full image name: %FULL_IMAGE_NAME%
echo.

echo Logging in to Amazon ECR...
aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
if !ERRORLEVEL! neq 0 (
  echo ECR login failed
  exit /b 1
)

echo Creating ECR repository if it does not exist...
aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo Creating ECR repository...
  aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
)

echo Building Docker image...
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)

echo Pushing Docker image...
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
  echo Docker push failed
  exit /b 1
)

echo.
echo === Build and push complete ===
echo Image: !FULL_IMAGE_NAME!
