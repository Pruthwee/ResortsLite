@echo off
setlocal enabledelayedexpansion

echo === ResortsLite Deploy to AWS EKS ===
echo.

set "PROJECT_NAME=ResortsLite"
set "NAME=%PROJECT_NAME%"

set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter full image URI (registry/repo:tag): "

echo.
echo Enter values for application environment variables:
echo (Press Enter to skip a variable -- it will use the placeholder)
echo.

set /p DB_HOST_VALUE="Enter value for DB_HOST (or press Enter to skip): "
set /p DB_USER_VALUE="Enter value for DB_USER (or press Enter to skip): "
set /p PAYMENT_API_VALUE="Enter value for PAYMENT_API_ENDPOINT (or press Enter to skip): "
set /p INVENTORY_API_VALUE="Enter value for INVENTORY_API_ENDPOINT (or press Enter to skip): "
set /p NOTIFICATION_API_VALUE="Enter value for NOTIFICATION_API_ENDPOINT (or press Enter to skip): "

echo.
echo Enter credential values (not echoed):
echo.
set /p DB_PASSWORD_VALUE="Enter DB_PASSWORD: "
set /p SPRING_DATASOURCE_PASSWORD_VALUE="Enter SPRING_DATASOURCE_PASSWORD: "
echo.

echo Configuring kubectl for EKS cluster...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
  echo Failed to configure kubectl
  exit /b 1
)

echo Checking cluster connectivity...
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
  echo Cluster connectivity check failed
  exit /b 1
)

echo Applying namespace...
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
  echo Namespace application failed
  exit /b 1
)

REM Create Secret for credentials
echo Creating Kubernetes Secret for credentials...
set "SECRET_ARGS="
if not "!DB_PASSWORD_VALUE!"=="" (
  set "SECRET_ARGS=!SECRET_ARGS! --from-literal=DB_PASSWORD=!DB_PASSWORD_VALUE!"
)
if not "!SPRING_DATASOURCE_PASSWORD_VALUE!"=="" (
  set "SECRET_ARGS=!SECRET_ARGS! --from-literal=SPRING_DATASOURCE_PASSWORD=!SPRING_DATASOURCE_PASSWORD_VALUE!"
)

if not "!SECRET_ARGS!"=="" (
  kubectl create secret generic !NAME!-secrets -n !NAME! !SECRET_ARGS! --dry-run=client -o yaml | kubectl apply -f -
  if !ERRORLEVEL! neq 0 (
    echo Secret creation failed
    exit /b 1
  )
)

REM Replace placeholders in deployment.yaml
echo Replacing placeholders in deployment.yaml...
copy kubernetes\deployment.yaml kubernetes\deployment.yaml.bak >nul

powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{IMAGE_URI}}', '!IMAGE_URI!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{NAMESPACE}}', '!NAME!' | Out-File -encoding ASCII kubernetes\deployment.yaml"

if not "!DB_HOST_VALUE!"=="" (
  powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{DB_HOST}}', '!DB_HOST_VALUE!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
)
if not "!DB_USER_VALUE!"=="" (
  powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{DB_USER}}', '!DB_USER_VALUE!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
)
if not "!PAYMENT_API_VALUE!"=="" (
  powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{PAYMENT_API_ENDPOINT}}', '!PAYMENT_API_VALUE!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
)
if not "!INVENTORY_API_VALUE!"=="" (
  powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{INVENTORY_API_ENDPOINT}}', '!INVENTORY_API_VALUE!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
)
if not "!NOTIFICATION_API_VALUE!"=="" (
  powershell -Command "(gc kubernetes\deployment.yaml) -replace '{{NOTIFICATION_API_ENDPOINT}}', '!NOTIFICATION_API_VALUE!' | Out-File -encoding ASCII kubernetes\deployment.yaml"
)

del kubernetes\deployment.yaml.bak

echo Applying deployment...
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (
  echo Deployment application failed
  exit /b 1
)

echo Applying service...
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
  echo Service application failed
  exit /b 1
)

echo Applying ingress...
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
  echo Ingress application failed
  exit /b 1
)

echo Waiting for deployment rollout...
kubectl rollout status deployment/!NAME! -n !NAME!
if !ERRORLEVEL! neq 0 (
  echo Rollout failed
  exit /b 1
)

echo.
echo === Deployment complete ===
echo.
echo Pods:
kubectl get pods -n !NAME!
echo.
echo Services:
kubectl get svc -n !NAME!
echo.
echo Ingress:
kubectl get ingress -n !NAME!
echo.
echo Application URL: http://!NAME!.example.com
echo.
echo To rollback: kubectl rollout undo deployment/!NAME! -n !NAME!



