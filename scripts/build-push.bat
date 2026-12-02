@echo off
setlocal enabledelayedexpansion

set PROJECT_NAME=resortslite

echo === ResortsLite Docker Build ^& Push ===
echo.

echo Choose target platform:
echo 1. AWS ECR
echo 2. Docker Hub
echo.
set /p PLATFORM_CHOICE="Enter choice (1 or 2): "
echo.

if "!PLATFORM_CHOICE!"=="1" (
    echo --- AWS ECR ---
    set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
    set /p REGISTRY_URL="Enter ECR registry URL (e.g., 123456789012.dkr.ecr.us-east-1.amazonaws.com): "
    set /p ECR_REPO="Enter ECR repository name: "
    set /p IMAGE_TAG="Enter IMAGE_TAG (press Enter for 'latest'): "

    if "!IMAGE_TAG!"=="" set IMAGE_TAG=latest

    set IMAGE_NAME=resortslite
    set FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!

    echo.
    echo Logging in to AWS ECR...
    aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
    if !ERRORLEVEL! neq 0 (
        echo ECR login failed
        exit /b 1
    )

    echo Checking if ECR repository exists...
    aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Creating ECR repository...
        aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    )

    echo Building Docker image...
    docker build -f Dockerfile -t "!FULL_IMAGE_NAME!" .
    if !ERRORLEVEL! neq 0 (
        echo Docker build failed
        exit /b 1
    )

    echo Pushing Docker image...
    docker push "!FULL_IMAGE_NAME!"
    if !ERRORLEVEL! neq 0 (
        echo Docker push failed
        exit /b 1
    )

    echo.
    echo === Build ^& Push Complete ===
    echo Image: !FULL_IMAGE_NAME!

) else if "!PLATFORM_CHOICE!"=="2" (
    echo --- Docker Hub ---
    set /p DOCKER_USERNAME="Enter Docker Hub username: "
    set /p DOCKER_PASSWORD="Enter Docker Hub password: "
    set /p DOCKER_REPO="Enter repository name (e.g., !PROJECT_NAME!): "
    set /p IMAGE_TAG="Enter IMAGE_TAG (press Enter for 'latest'): "

    if "!IMAGE_TAG!"=="" set IMAGE_TAG=latest

    set IMAGE_NAME=resortslite
    set FULL_IMAGE_NAME=!DOCKER_USERNAME!/!DOCKER_REPO!:!IMAGE_TAG!

    echo.
    echo Logging in to Docker Hub...
    echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
    if !ERRORLEVEL! neq 0 (
        echo Docker Hub login failed
        exit /b 1
    )

    echo Building Docker image...
    docker build -f Dockerfile -t "!FULL_IMAGE_NAME!" .
    if !ERRORLEVEL! neq 0 (
        echo Docker build failed
        exit /b 1
    )

    echo Pushing Docker image...
    docker push "!FULL_IMAGE_NAME!"
    if !ERRORLEVEL! neq 0 (
        echo Docker push failed
        exit /b 1
    )

    echo.
    echo === Build ^& Push Complete ===
    echo Image: !FULL_IMAGE_NAME!

) else (
    echo ERROR: Invalid choice. Please run again and select 1 or 2.
    exit /b 1
)

endlocal
