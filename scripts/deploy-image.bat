@echo off
setlocal enabledelayedexpansion

set "IMAGE_NAME=resortsl"
set "NAMESPACE=resortsl"

echo ==========================================
echo Deploy resortsl to AWS EKS
echo ==========================================

set /p "AWS_REGION=Enter AWS region"
set /p "CLUSTER_NAME=Enter EKS cluster name"
set /p "IMAGE_URI=Enter full image URI"

echo Enter the environment variables the application configuration needs (Enter keeps the application default)
set /p "APP_PAYMENT_ENDPOINT=Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip)"
if "!APP_PAYMENT_ENDPOINT!"=="" set "APP_PAYMENT_ENDPOINT=http://payment-svc.internal:9090/charge"
set /p "APP_INVENTORY_ENDPOINT=Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip)"
if "!APP_INVENTORY_ENDPOINT!"=="" set "APP_INVENTORY_ENDPOINT=http://inventory-svc.internal:8081/rooms"
set /p "APP_NOTIFICATION_ENDPOINT=Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip)"
if "!APP_NOTIFICATION_ENDPOINT!"=="" set "APP_NOTIFICATION_ENDPOINT=http://notify.internal:7070/send"
set /p "REPORT_BASE_PATH=Enter value for REPORT_BASE_PATH (or press Enter to skip)"
if "!REPORT_BASE_PATH!"=="" set "REPORT_BASE_PATH=/app/reports/"
set /p "BACKUP_PATH=Enter value for BACKUP_PATH (or press Enter to skip)"
if "!BACKUP_PATH!"=="" set "BACKUP_PATH=/app/backups/"

echo Configuring kubectl
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo Unable to configure kubectl & exit /b 1)

kubectl cluster-info
if !ERRORLEVEL! neq 0 (echo kubectl cannot reach the cluster & exit /b 1)

echo Applying namespace
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (echo namespace apply failed & exit /b 1)

echo This application reads no credential environment variables; the Secret resortsl-secrets is not created

echo Substituting image and environment variable placeholders
powershell -NoProfile -Command "$m=[System.IO.File]::ReadAllText('kubernetes/deployment.yaml'); $m=$m.Replace('{{IMAGE_URI}}',$env:IMAGE_URI).Replace('{{NAMESPACE}}',$env:NAMESPACE).Replace('{{APP_PAYMENT_ENDPOINT}}',$env:APP_PAYMENT_ENDPOINT).Replace('{{APP_INVENTORY_ENDPOINT}}',$env:APP_INVENTORY_ENDPOINT).Replace('{{APP_NOTIFICATION_ENDPOINT}}',$env:APP_NOTIFICATION_ENDPOINT).Replace('{{REPORT_BASE_PATH}}',$env:REPORT_BASE_PATH).Replace('{{BACKUP_PATH}}',$env:BACKUP_PATH); [System.IO.File]::WriteAllText('kubernetes/deployment.yaml',$m); foreach($f in 'kubernetes/service.yaml','kubernetes/ingress.yaml'){ $n=[System.IO.File]::ReadAllText($f); $n=$n.Replace('{{NAMESPACE}}',$env:NAMESPACE); [System.IO.File]::WriteAllText($f,$n) }"

echo Applying deployment
kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (
  echo deployment apply failed
  echo Rollback instructions: kubectl rollout undo deployment/resortsl -n resortsl
  exit /b 1
)

echo Applying service
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
  echo service apply failed
  echo Rollback instructions: kubectl rollout undo deployment/resortsl -n resortsl
  exit /b 1
)

echo Applying ingress
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
  echo ingress apply failed
  echo Rollback instructions: kubectl rollout undo deployment/resortsl -n resortsl
  exit /b 1
)

echo Waiting for rollout
kubectl rollout status deployment/resortsl -n resortsl
if !ERRORLEVEL! neq 0 (
  echo deployment did not become ready
  echo Rollback instructions:
  echo   kubectl rollout undo deployment/resortsl -n resortsl
  echo   kubectl rollout status deployment/resortsl -n resortsl
  exit /b 1
)

echo kubectl get pods,svc,ingress
kubectl get pods,svc,ingress -n resortsl

powershell -NoProfile -Command "$host_ = (kubectl get ingress resortsl-ingress -n resortsl -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'); if($host_){ Write-Output ('Application URL: https://' + $host_) } else { Write-Output 'Ingress is still provisioning; check with kubectl get ingress resortsl-ingress -n resortsl' }"

echo Deployment of resortsl is complete
exit /b 0
