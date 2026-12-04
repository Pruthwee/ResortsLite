@echo off & setlocal enabledelayedexpansion

rem Deploys the pushed java-contblockers image to AWS EKS with kubectl.
rem Run from the repository root with scripts\deploy-image.bat

set "APP_NAME=java-contblockers"
set "NAMESPACE=java-contblockers"

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (echo AWS CLI is required & exit /b 1)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (echo kubectl is required & exit /b 1)

echo === Deploy !APP_NAME! to AWS EKS ===
set /p AWS_REGION="Enter the AWS region, for example us-east-1 "
set /p CLUSTER_NAME="Enter the EKS cluster name "
set /p IMAGE_URI="Enter the image URI, registry/repository and tag "

if "!AWS_REGION!"=="" (echo The region is required & exit /b 1)
if "!CLUSTER_NAME!"=="" (echo The cluster name is required & exit /b 1)
if "!IMAGE_URI!"=="" (echo The image URI is required & exit /b 1)

set /p SPRING_PROFILES_ACTIVE="Enter value for SPRING_PROFILES_ACTIVE (or press Enter to skip) "
if "!SPRING_PROFILES_ACTIVE!"=="" set "SPRING_PROFILES_ACTIVE=prod"
set /p APP_PAYMENT_ENDPOINT="Enter value for APP_PAYMENT_ENDPOINT (or press Enter to skip) "
set /p APP_INVENTORY_ENDPOINT="Enter value for APP_INVENTORY_ENDPOINT (or press Enter to skip) "
set /p APP_NOTIFICATION_ENDPOINT="Enter value for APP_NOTIFICATION_ENDPOINT (or press Enter to skip) "

rem The application has no credential, so no Kubernetes Secret is created.

rem Keep the template of deployment.yaml, the placeholders are replaced in place and the file is restored at the end
copy /Y kubernetes\deployment.yaml "%TEMP%\deployment.yaml.template" >nul

echo Configuring kubectl for the cluster !CLUSTER_NAME!...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo Could not configure kubectl for the EKS cluster & exit /b 1)

kubectl cluster-info
if !ERRORLEVEL! neq 0 (echo kubectl cannot reach the cluster & exit /b 1)

echo Filling in the deployment placeholders...
powershell -NoProfile -Command "$f='kubernetes\deployment.yaml'; $p=$env:APP_PAYMENT_ENDPOINT; if (-not $p) { $p='http://payment-svc.internal:9090/charge' }; $i=$env:APP_INVENTORY_ENDPOINT; if (-not $i) { $i='http://inventory-svc.internal:8081/rooms' }; $n=$env:APP_NOTIFICATION_ENDPOINT; if (-not $n) { $n='http://notify.internal:7070/send' }; $c=Get-Content -Raw $f; $c=$c.Replace('{{IMAGE_URI}}',$env:IMAGE_URI).Replace('{{NAMESPACE}}',$env:NAMESPACE).Replace('{{SPRING_PROFILES_ACTIVE}}',$env:SPRING_PROFILES_ACTIVE).Replace('{{APP_PAYMENT_ENDPOINT}}',$p).Replace('{{APP_INVENTORY_ENDPOINT}}',$i).Replace('{{APP_NOTIFICATION_ENDPOINT}}',$n); Set-Content -Path $f -Value $c -NoNewline"
if !ERRORLEVEL! neq 0 (echo Filling in the placeholders failed & goto :restore_fail)

echo Applying the manifests...
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (echo Applying namespace.yaml failed & goto :restore_fail)
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (echo Applying deployment.yaml failed & goto :restore_fail)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (echo Applying service.yaml failed & goto :restore_fail)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (echo Applying ingress.yaml failed & goto :restore_fail)

copy /Y "%TEMP%\deployment.yaml.template" kubernetes\deployment.yaml >nul
del "%TEMP%\deployment.yaml.template" >nul 2>&1

echo Waiting for the rollout...
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 (
    echo The rollout failed. To go back to the previous version run
    echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
    echo To inspect the pods run
    echo   kubectl describe pods -n !NAMESPACE!
    exit /b 1
)

kubectl get pods,svc,ingress -n !NAMESPACE!
echo Get the application URL from the ADDRESS column of the ingress above, the health path is /actuator/health
echo Rollback if needed with kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
endlocal
exit /b 0

:restore_fail
copy /Y "%TEMP%\deployment.yaml.template" kubernetes\deployment.yaml >nul
del "%TEMP%\deployment.yaml.template" >nul 2>&1
exit /b 1
