<#
.SYNOPSIS
    Install production EKS Cluster Add-ons:
    1. Metrics Server (for HPA CPU/Memory autoscaling)
    2. NGINX Ingress Controller (provisions AWS NLB in Public Subnets)
    3. External Secrets Operator (syncs AWS Secrets Manager -> K8s Secret)
    4. ArgoCD GitOps Engine & Plane Application
    5. kube-prometheus-stack (optional with -InstallMonitoring)
#>
param(
    [string]$ClusterName = "plane-dev-eks",
    [string]$Region = "us-east-1",
    [switch]$InstallMonitoring
)

$ErrorActionPreference = "Stop"

Write-Host ">>> 1. Updating kubeconfig for EKS Cluster '$ClusterName'..." -ForegroundColor Cyan
aws eks update-kubeconfig --region $Region --name $ClusterName
kubectl get nodes -o wide

Write-Host ">>> 2. Updating Helm repositories..." -ForegroundColor Cyan
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo add external-secrets https://charts.external-secrets.io
helm repo add argo https://argoproj.github.io/argo-helm
if ($InstallMonitoring) {
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
}
helm repo update

Write-Host ">>> 3. Installing Metrics Server..." -ForegroundColor Cyan
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

Write-Host ">>> 4. Installing NGINX Ingress Controller (AWS NLB)..." -ForegroundColor Cyan
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
    --namespace ingress-nginx --create-namespace `
    -f k8s/addons/ingress-nginx-values.yaml --wait

Write-Host ">>> 5. Installing External Secrets Operator..." -ForegroundColor Cyan
helm upgrade --install external-secrets external-secrets/external-secrets `
    --namespace external-secrets --create-namespace `
    --set installCRDs=true --wait

Write-Host ">>> 6. Installing ArgoCD & Plane GitOps Application..." -ForegroundColor Cyan
helm upgrade --install argocd argo/argo-cd `
    --namespace argocd --create-namespace `
    --set server.service.type=LoadBalancer --wait

kubectl apply -f k8s/99-argocd/application.yaml

if ($InstallMonitoring) {
    Write-Host ">>> 7. Installing Prometheus & Grafana..." -ForegroundColor Cyan
    helm upgrade --install monitoring prometheus-community/kube-prometheus-stack `
        --namespace monitoring --create-namespace `
        -f k8s/addons/monitoring-values.yaml --wait
}

Write-Host "`n============================================================" -ForegroundColor Green
Write-Host "[OK] EKS Add-ons installation complete!" -ForegroundColor Green
Write-Host "Wait 1-2 minutes for AWS Load Balancer DNS provisioning, then run:"
Write-Host "  kubectl get svc -n ingress-nginx ingress-nginx-controller"
Write-Host "  kubectl get svc -n argocd argocd-server"
Write-Host "============================================================" -ForegroundColor Green
