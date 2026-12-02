@echo off & setlocal enabledelayedexpansion
rem Deploys the pushed image to AWS EKS. Run from the repository root with scripts\deploy-image.bat

set "APP_NAME=withblocker"
set "NAMESPACE=withblocker"

echo === Deploy !APP_NAME! to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (echo The AWS CLI is required & exit /b 1)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (echo kubectl is required & exit /b 1)

set /p AWS_REGION="Enter the AWS region (for example us-east-1): "
set /p CLUSTER_NAME="Enter the EKS cluster name: "
set /p IMAGE_URI="Enter the full image URI (registry/repository and tag): "

if "!AWS_REGION!"=="" (echo The region is required & exit /b 1)
if "!CLUSTER_NAME!"=="" (echo The cluster name is required & exit /b 1)
if "!IMAGE_URI!"=="" (echo The image URI is required & exit /b 1)

set /p APP_PAYMENT_ENDPOINT="Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip): "
if "!APP_PAYMENT_ENDPOINT!"=="" set "APP_PAYMENT_ENDPOINT=http://payment-svc.internal:9090/charge"
set /p APP_INVENTORY_ENDPOINT="Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip): "
if "!APP_INVENTORY_ENDPOINT!"=="" set "APP_INVENTORY_ENDPOINT=http://inventory-svc.internal:8081/rooms"
set /p APP_NOTIFICATION_ENDPOINT="Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip): "
if "!APP_NOTIFICATION_ENDPOINT!"=="" set "APP_NOTIFICATION_ENDPOINT=http://notify.internal:7070/send"

rem Keep the template, the manifest is filled in place
copy /y kubernetes\deployment.yaml kubernetes\deployment.yaml.tpl >nul

echo Configuring kubectl
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo Could not configure kubectl & goto :failed)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (echo The cluster is not reachable & goto :failed)

echo Filling in the placeholders
powershell -NoProfile -Command "(Get-Content 'kubernetes\deployment.yaml' -Raw).Replace('{{IMAGE_URI}}', $env:IMAGE_URI).Replace('{{NAMESPACE}}', $env:NAMESPACE).Replace('{{APP_PAYMENT_ENDPOINT}}', $env:APP_PAYMENT_ENDPOINT).Replace('{{APP_INVENTORY_ENDPOINT}}', $env:APP_INVENTORY_ENDPOINT).Replace('{{APP_NOTIFICATION_ENDPOINT}}', $env:APP_NOTIFICATION_ENDPOINT) | Set-Content -NoNewline 'kubernetes\deployment.yaml'"
if !ERRORLEVEL! neq 0 (echo Could not fill in the placeholders & goto :failed)

echo Applying the manifests
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (echo Applying the namespace failed & goto :failed)
rem The application has no credentials, so there is no Secret to create
kubectl apply -f kubernetes\configmap.yaml
if !ERRORLEVEL! neq 0 (echo Applying the ConfigMap failed & goto :failed)
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (echo Applying the deployment failed & goto :failed)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (echo Applying the service failed & goto :failed)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (echo Applying the ingress failed & goto :failed)

echo Waiting for the rollout
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 (
    echo The rollout failed. To go back to the previous version run
    echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
    echo To inspect the pods run
    echo   kubectl describe pods -l app=!APP_NAME! -n !NAMESPACE!
    goto :failed
)

kubectl get pods,svc,ingress -n !NAMESPACE!
echo Application URL, from the ingress address
kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].hostname}"
echo.
echo Deployment finished

move /y kubernetes\deployment.yaml.tpl kubernetes\deployment.yaml >nul
endlocal
exit /b 0

:failed
if exist kubernetes\deployment.yaml.tpl move /y kubernetes\deployment.yaml.tpl kubernetes\deployment.yaml >nul
endlocal
exit /b 1
