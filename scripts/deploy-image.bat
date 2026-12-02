@echo off
setlocal enabledelayedexpansion

echo === ResortsLite Deploy to AWS EKS ===

set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter full image URI (registry/repo:tag): "

echo Configuring kubectl for EKS cluster...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo Failed to configure kubectl
    exit /b 1
)

kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo Cluster check failed
    exit /b 1
)

echo.
echo Enter values for environment variables (press Enter to skip):
set /p SERVER_PORT="SERVER_PORT (default: 8080): "
set /p REDIS_HOST="REDIS_HOST: "
set /p REDIS_PORT="REDIS_PORT (default: 6379): "
set /p REDIS_SSL="REDIS_SSL (default: false): "
set /p REPORT_BASE_PATH="REPORT_BASE_PATH (default: /app/reports): "
set /p BACKUP_PATH="BACKUP_PATH (default: /app/backups): "
set /p PAYMENT_API_ENDPOINT="PAYMENT_API_ENDPOINT: "
set /p INVENTORY_API_ENDPOINT="INVENTORY_API_ENDPOINT: "
set /p NOTIFICATION_API_ENDPOINT="NOTIFICATION_API_ENDPOINT: "

echo.
echo Enter credential values:
set /p REDIS_PASSWORD="REDIS_PASSWORD: "

if "!SERVER_PORT!"=="" set SERVER_PORT=8080
if "!REDIS_PORT!"=="" set REDIS_PORT=6379
if "!REDIS_SSL!"=="" set REDIS_SSL=false
if "!REPORT_BASE_PATH!"=="" set REPORT_BASE_PATH=/app/reports
if "!BACKUP_PATH!"=="" set BACKUP_PATH=/app/backups

echo Applying namespace...
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Namespace apply failed
    exit /b 1
)

echo Creating Kubernetes Secret...
kubectl create secret generic resortslite-secrets -n resortslite --from-literal=REDIS_PASSWORD=!REDIS_PASSWORD! --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (
    echo Secret creation failed
    exit /b 1
)

echo Deploying application...
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{IMAGE_URI}}', '!IMAGE_URI!' | Set-Content kubernetes\deployment.yaml.tmp"
powershell -Command "(Get-Content kubernetes\deployment.yaml.tmp) -replace '{{SERVER_PORT}}', '!SERVER_PORT!' | Set-Content kubernetes\deployment.yaml"
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{REDIS_HOST}}', '!REDIS_HOST!' | Set-Content kubernetes\deployment.yaml.tmp"
powershell -Command "(Get-Content kubernetes\deployment.yaml.tmp) -replace '{{REDIS_PORT}}', '!REDIS_PORT!' | Set-Content kubernetes\deployment.yaml"
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{REDIS_SSL}}', '!REDIS_SSL!' | Set-Content kubernetes\deployment.yaml.tmp"
powershell -Command "(Get-Content kubernetes\deployment.yaml.tmp) -replace '{{REPORT_BASE_PATH}}', '!REPORT_BASE_PATH!' | Set-Content kubernetes\deployment.yaml"
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{BACKUP_PATH}}', '!BACKUP_PATH!' | Set-Content kubernetes\deployment.yaml.tmp"
powershell -Command "(Get-Content kubernetes\deployment.yaml.tmp) -replace '{{PAYMENT_API_ENDPOINT}}', '!PAYMENT_API_ENDPOINT!' | Set-Content kubernetes\deployment.yaml"
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{INVENTORY_API_ENDPOINT}}', '!INVENTORY_API_ENDPOINT!' | Set-Content kubernetes\deployment.yaml.tmp"
powershell -Command "(Get-Content kubernetes\deployment.yaml.tmp) -replace '{{NOTIFICATION_API_ENDPOINT}}', '!NOTIFICATION_API_ENDPOINT!' | Set-Content kubernetes\deployment.yaml"
del kubernetes\deployment.yaml.tmp

kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (
    echo Deployment apply failed
    exit /b 1
)

kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
    echo Service apply failed
    exit /b 1
)

kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Ingress apply failed
    exit /b 1
)

echo Waiting for deployment rollout...
kubectl rollout status deployment/resortslite -n resortslite
if !ERRORLEVEL! neq 0 (
    echo Rollout failed
    exit /b 1
)

echo.
echo === Deployment Status ===
kubectl get pods,svc,ingress -n resortslite

echo.
echo === Application URL ===
echo https://resortslite.example.com
echo.
echo === Deployment complete ===
echo If the deployment fails, roll back with:
echo   kubectl rollout undo deployment/resortslite -n resortslite

endlocal
