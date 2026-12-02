@echo off
setlocal enabledelayedexpansion

set PROJECT_NAME=resortslite

echo === ResortsLite EKS Deployment ===
echo.

set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter full image URI (e.g., 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest): "
echo.

echo Enter values for environment variables (press Enter to skip for default):
echo.

set /p DB_HOST="Enter DB_HOST (or press Enter to skip): "
set /p DB_USER="Enter DB_USER (or press Enter to skip): "
set /p DB_PASSWORD="Enter DB_PASSWORD (or press Enter to skip): "
set /p REDIS_HOST="Enter REDIS_HOST (or press Enter to skip): "
set /p REDIS_PORT="Enter REDIS_PORT (or press Enter to skip): "
set /p REDIS_PASSWORD="Enter REDIS_PASSWORD (or press Enter to skip): "
set /p PAYMENT_API_ENDPOINT="Enter PAYMENT_API_ENDPOINT (or press Enter to skip): "
set /p INVENTORY_API_ENDPOINT="Enter INVENTORY_API_ENDPOINT (or press Enter to skip): "
set /p NOTIFICATION_API_ENDPOINT="Enter NOTIFICATION_API_ENDPOINT (or press Enter to skip): "
echo.

echo Configuring kubectl for EKS cluster...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo kubectl configuration failed
    exit /b 1
)

echo Checking cluster connectivity...
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo Cluster connectivity check failed
    exit /b 1
)

echo.
echo Applying namespace...
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Namespace application failed
    exit /b 1
)

echo.
echo Creating Kubernetes Secret for credentials...
set SECRET_ARGS=
if not "!DB_PASSWORD!"=="" (
    set SECRET_ARGS=!SECRET_ARGS! --from-literal=DB_PASSWORD=!DB_PASSWORD!
)
if not "!REDIS_PASSWORD!"=="" (
    set SECRET_ARGS=!SECRET_ARGS! --from-literal=REDIS_PASSWORD=!REDIS_PASSWORD!
)

if not "!SECRET_ARGS!"=="" (
    kubectl create secret generic !PROJECT_NAME!-secrets -n !PROJECT_NAME! !SECRET_ARGS! --dry-run=client -o yaml | kubectl apply -f -
    if !ERRORLEVEL! neq 0 (
        echo Secret creation failed
        exit /b 1
    )
)

echo.
echo Applying deployment with placeholders replaced...
set TEMP_DEPLOY=%TEMP%\deployment_temp.yaml
copy kubernetes\deployment.yaml "!TEMP_DEPLOY!" >nul

set IMAGE_URI_ESC=!IMAGE_URI!
set DB_HOST_ESC=!DB_HOST!
if "!DB_HOST_ESC!"=="" set DB_HOST_ESC=db-host
set DB_USER_ESC=!DB_USER!
if "!DB_USER_ESC!"=="" set DB_USER_ESC=dbuser
set REDIS_HOST_ESC=!REDIS_HOST!
if "!REDIS_HOST_ESC!"=="" set REDIS_HOST_ESC=redis-host
set REDIS_PORT_ESC=!REDIS_PORT!
if "!REDIS_PORT_ESC!"=="" set REDIS_PORT_ESC=6379
set PAYMENT_API_ESC=!PAYMENT_API_ENDPOINT!
if "!PAYMENT_API_ESC!"=="" set PAYMENT_API_ESC=http://payment-svc.default.svc.cluster.local:9090/payments/charge
set INVENTORY_API_ESC=!INVENTORY_API_ENDPOINT!
if "!INVENTORY_API_ESC!"=="" set INVENTORY_API_ESC=http://inventory-svc.default.svc.cluster.local:8081/rooms
set NOTIFICATION_API_ESC=!NOTIFICATION_API_ENDPOINT!
if "!NOTIFICATION_API_ESC!"=="" set NOTIFICATION_API_ESC=http://notify.default.svc.cluster.local:7070/send

powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{IMAGE_URI}}', '!IMAGE_URI_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{DB_HOST}}', '!DB_HOST_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{DB_USER}}', '!DB_USER_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{REDIS_HOST}}', '!REDIS_HOST_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{REDIS_PORT}}', '!REDIS_PORT_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{PAYMENT_API_ENDPOINT}}', '!PAYMENT_API_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{INVENTORY_API_ENDPOINT}}', '!INVENTORY_API_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul
powershell -Command "(gc '!TEMP_DEPLOY!') -replace '{{NOTIFICATION_API_ENDPOINT}}', '!NOTIFICATION_API_ESC!' | Out-File -encoding ASCII '!TEMP_DEPLOY!.tmp'"
move /y "!TEMP_DEPLOY!.tmp" "!TEMP_DEPLOY!" >nul

kubectl apply -f "!TEMP_DEPLOY!"
if !ERRORLEVEL! neq 0 (
    echo Deployment application failed
    del "!TEMP_DEPLOY!"
    exit /b 1
)
del "!TEMP_DEPLOY!"

echo.
echo Applying service...
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
    echo Service application failed
    exit /b 1
)

echo.
echo Applying ingress...
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Ingress application failed
    exit /b 1
)

echo.
echo Waiting for deployment rollout...
kubectl rollout status deployment/!PROJECT_NAME! -n !PROJECT_NAME!
if !ERRORLEVEL! neq 0 (
    echo Rollout failed
    exit /b 1
)

echo.
echo === Deployment Complete ===
echo.
echo Pods:
kubectl get pods -n !PROJECT_NAME!
echo.
echo Services:
kubectl get svc -n !PROJECT_NAME!
echo.
echo Ingress:
kubectl get ingress -n !PROJECT_NAME!
echo.
echo Application URL: https://!PROJECT_NAME!.example.com
echo.
echo To rollback on failure:
echo   kubectl rollout undo deployment/!PROJECT_NAME! -n !PROJECT_NAME!

endlocal
