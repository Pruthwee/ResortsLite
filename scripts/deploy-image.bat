@echo off
setlocal enabledelayedexpansion

set "PROJECT_NAME=resortslite"
set "IMAGE_NAME=%PROJECT_NAME%"

echo === Deploy %IMAGE_NAME% to AWS EKS ===

set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter full image URI (with registry and tag): "

echo Configuring kubectl for EKS cluster: !CLUSTER_NAME! in !AWS_REGION!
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

echo Enter credentials for the application (these will be stored in a Kubernetes Secret):
set /p DB_PASSWORD="Enter DB_PASSWORD (or press Enter to skip): "
set /p DB_USERNAME="Enter DB_USERNAME (or press Enter to skip): "
set /p DB_HOST="Enter DB_HOST (or press Enter to skip): "
set /p PAYMENT_API_URL="Enter PAYMENT_API_URL (or press Enter to skip): "

set "SECRET_ARGS="
if not "!DB_PASSWORD!"=="" set "SECRET_ARGS=!SECRET_ARGS! --from-literal=DB_PASSWORD=""!DB_PASSWORD!"""
if not "!DB_USERNAME!"=="" set "SECRET_ARGS=!SECRET_ARGS! --from-literal=DB_USERNAME=""!DB_USERNAME!"""
if not "!DB_HOST!"=="" set "SECRET_ARGS=!SECRET_ARGS! --from-literal=DB_HOST=""!DB_HOST!"""
if not "!PAYMENT_API_URL!"=="" set "SECRET_ARGS=!SECRET_ARGS! --from-literal=PAYMENT_API_URL=""!PAYMENT_API_URL!"""

if not "!SECRET_ARGS!"=="" (
    echo Creating Kubernetes Secret...
    kubectl create secret generic !IMAGE_NAME!-secrets -n !IMAGE_NAME! !SECRET_ARGS! --dry-run=client -o yaml | kubectl apply -f -
    if !ERRORLEVEL! neq 0 (
        echo Failed to create Secret
        exit /b 1
    )
)

set /p ENV_CONFIG_PATH="Enter CONFIG_PATH (or press Enter to skip): "
set /p ENV_BACKUP_PATH="Enter BACKUP_PATH (or press Enter to skip): "
set /p ENV_SPRING_PROFILES_ACTIVE="Enter SPRING_PROFILES_ACTIVE (or press Enter to skip): "
set /p ENV_TZ="Enter TZ (or press Enter to skip): "
set /p ENV_JAVA_OPTS="Enter JAVA_OPTS (or press Enter to skip): "

echo Applying namespace...
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply namespace
    exit /b 1
)

set "CM_ARGS="
if not "!ENV_CONFIG_PATH!"=="" set "CM_ARGS=!CM_ARGS! --from-literal=CONFIG_PATH=""!ENV_CONFIG_PATH!"""
if not "!ENV_BACKUP_PATH!"=="" set "CM_ARGS=!CM_ARGS! --from-literal=BACKUP_PATH=""!ENV_BACKUP_PATH!"""
if not "!ENV_SPRING_PROFILES_ACTIVE!"=="" set "CM_ARGS=!CM_ARGS! --from-literal=SPRING_PROFILES_ACTIVE=""!ENV_SPRING_PROFILES_ACTIVE!"""
if not "!ENV_TZ!"=="" set "CM_ARGS=!CM_ARGS! --from-literal=TZ=""!ENV_TZ!"""
if not "!ENV_JAVA_OPTS!"=="" set "CM_ARGS=!CM_ARGS! --from-literal=JAVA_OPTS=""!ENV_JAVA_OPTS!"""

if not "!CM_ARGS!"=="" (
    echo Creating ConfigMap...
    kubectl create configmap !IMAGE_NAME!-config -n !IMAGE_NAME! !CM_ARGS! --dry-run=client -o yaml | kubectl apply -f -
    if !ERRORLEVEL! neq 0 (
        echo Failed to create ConfigMap
        exit /b 1
    )
)

echo Preparing deployment manifests...
sed -i.bak "s|{{IMAGE_URI}}|!IMAGE_URI!|g" kubernetes\deployment.yaml
sed -i.bak "s|{{NAMESPACE}}|!IMAGE_NAME!|g" kubernetes\deployment.yaml
if not "!ENV_CONFIG_PATH!"=="" sed -i.bak "s|{{CONFIG_PATH}}|!ENV_CONFIG_PATH!|g" kubernetes\deployment.yaml
if not "!ENV_BACKUP_PATH!"=="" sed -i.bak "s|{{BACKUP_PATH}}|!ENV_BACKUP_PATH!|g" kubernetes\deployment.yaml
if not "!ENV_SPRING_PROFILES_ACTIVE!"=="" sed -i.bak "s|{{SPRING_PROFILES_ACTIVE}}|!ENV_SPRING_PROFILES_ACTIVE!|g" kubernetes\deployment.yaml
if not "!ENV_TZ!"=="" sed -i.bak "s|{{TZ}}|!ENV_TZ!|g" kubernetes\deployment.yaml
if not "!ENV_JAVA_OPTS!"=="" sed -i.bak "s|{{JAVA_OPTS}}|!ENV_JAVA_OPTS!|g" kubernetes\deployment.yaml

del kubernetes\deployment.yaml.bak >nul 2>&1

echo Applying deployment...
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply deployment
    exit /b 1
)

echo Applying service...
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply service
    exit /b 1
)

echo Applying ingress...
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply ingress
    exit /b 1
)

echo Waiting for deployment rollout...
kubectl rollout status deployment\!IMAGE_NAME! -n !IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
    echo Deployment rollout failed
    exit /b 1
)

echo === Deployment Status ===
kubectl get pods,svc,ingress -n !IMAGE_NAME!

echo.
echo Application URL: http://!IMAGE_NAME!.example.com
echo.
echo === Deployment Complete ===
