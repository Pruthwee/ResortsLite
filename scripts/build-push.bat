@echo off
setlocal enabledelayedexpansion

echo === ResortsLite Build & Push Script ===

set PROJECT_NAME=ResortsLite
set IMAGE_NAME=resortslite

echo.
echo Select target platform:
echo   1) AWS ECR
echo   2) Docker Hub
set /p PLATFORM_CHOICE="Enter choice (1 or 2): "

if "!PLATFORM_CHOICE!"=="1" (
    set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
    set /p AWS_ACCOUNT_ID="Enter AWS account ID: "
    set /p ECR_REPO="Enter ECR repository name (e.g., resortslite): "

    set REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com

    echo Logging in to AWS ECR...
    for /f "delims=" %%i in ('aws ecr get-login-password --region !AWS_REGION!') do set ECR_PASSWORD=%%i
    echo !ECR_PASSWORD! | docker login --username AWS --password-stdin !REGISTRY_URL!
    if !ERRORLEVEL! neq 0 (
        echo ECR login failed
        exit /b 1
    )

    aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Creating ECR repository...
        aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    )

    set FULL_REPO=!REGISTRY_URL!/!ECR_REPO!
) else if "!PLATFORM_CHOICE!"=="2" (
    set /p DOCKER_USERNAME="Enter Docker Hub username: "
    echo Logging in to Docker Hub...
    docker login --username !DOCKER_USERNAME!
    if !ERRORLEVEL! neq 0 (
        echo Docker Hub login failed
        exit /b 1
    )
    set FULL_REPO=!DOCKER_USERNAME!/!IMAGE_NAME!
) else (
    echo Invalid choice. Exiting.
    exit /b 1
)

set /p IMAGE_TAG="Enter image tag (press Enter for 'latest'): "
if "!IMAGE_TAG!"=="" set IMAGE_TAG=latest

set FULL_IMAGE_NAME=!FULL_REPO!:!IMAGE_TAG!

echo.
echo Building Docker image...
echo   Image: !FULL_IMAGE_NAME!
docker build -f Dockerfile -t "!FULL_IMAGE_NAME!" .
if !ERRORLEVEL! neq 0 (
    echo Docker build failed
    exit /b 1
)

echo.
echo Pushing Docker image...
docker push "!FULL_IMAGE_NAME!"
if !ERRORLEVEL! neq 0 (
    echo Docker push failed
    exit /b 1
)

echo.
echo === Build and push complete ===
echo Image: !FULL_IMAGE_NAME!

endlocal
