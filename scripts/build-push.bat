@echo off
setlocal enabledelayedexpansion

:: Calls docker build and docker push for the ResortsL container.
:: Cannot use for /f (it breaks pipes and the login).

echo ========================================
echo Build and push ResortsL
echo ========================================
echo Docker is required

echo Choose a registry
echo  1) AWS ECR target platform
echo  2) Docker Hub
set /p "REGISTRY_CHOICE=Enter choice"

if "!REGISTRY_CHOICE!"=="1" (
  echo AWS ECR
  set /p "AWS_REGION=Enter AWS region"
  set /p "ECR_REPO=Enter ECR repository name"
  set /p "REGISTRY_URL=Enter registry URL"
  set /p "RAW_TAG=Enter image tag"
  powershell -NoProfile -Command "$t=$env:RAW_TAG.ToLower() -replace '[^a-z0-9._-]+','-' -replace '^-+|-+$',''; if(-not $t){$t='latest'}; Write-Output $t" | set /p "IMAGE_TAG="
  set "IMAGE_PREFIX=!REGISTRY_URL!/!ECR_REPO!"
  echo Logging in to ECR
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo Creating ECR repository
    aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    if !ERRORLEVEL! neq 0 (echo ECR repository creation failed & exit /b 1)
  )
  echo Building image
  docker build -f Dockerfile -t "!IMAGE_PREFIX!:!IMAGE_TAG!" .
  if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
  echo Pushing image
  docker push "!IMAGE_PREFIX!:!IMAGE_TAG!"
  if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
  echo Image pushed
  exit /b 0
) else if "!REGISTRY_CHOICE!"=="2" (
  echo Docker Hub
  set /p "DOCKER_USERNAME=Enter Docker Hub username"
  set /p "DOCKER_REPO=Enter repository name"
  set /p "DOCKER_PASSWORD=Enter Docker Hub password"
  set /p "RAW_TAG=Enter image tag"
  powershell -NoProfile -Command "$t=$env:RAW_TAG.ToLower() -replace '[^a-z0-9._-]+','-' -replace '^-+|-+$',''; if(-not $t){$t='latest'}; Write-Output $t" | set /p "IMAGE_TAG="
  set "IMAGE_PREFIX=!DOCKER_USERNAME!/!DOCKER_REPO!"
  echo Building image
  docker build -f Dockerfile -t "!IMAGE_PREFIX!:!IMAGE_TAG!" .
  if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
  echo Logging in to Docker Hub
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (echo Docker login failed & exit /b 1)
  echo Pushing image
  docker push "!IMAGE_PREFIX!:!IMAGE_TAG!"
  if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
  echo Image pushed
  exit /b 0
) else (
  echo Invalid registry choice
  exit /b 1
)

