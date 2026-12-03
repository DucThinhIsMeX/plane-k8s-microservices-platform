<#
.SYNOPSIS
    Cài đặt toàn bộ Cluster Add-ons chuẩn Production lên cụm AWS EKS:
    1. Metrics Server (để HPA tự động co giãn Pod theo CPU/RAM)
    2. NGINX Ingress Controller (tạo AWS Network Load Balancer ở Public Subnet)
    3. External Secrets Operator (đồng bộ AWS Secrets Manager -> K8s Secret)
    4. ArgoCD GitOps Engine & đăng ký Plane Application
    5. Kube-Prometheus-Stack (tùy chọn với -InstallMonitoring để bật Grafana + Prometheus)
#>
param(
    [string]$ClusterName = "plane-dev-eks",
    [string]$Region = "us-east-1",
    [switch]$InstallMonitoring
)

$ErrorActionPreference = "Stop"

Write-Host ">>> 1. Kết nối kubeconfig tới EKS Cluster '$ClusterName'..." -ForegroundColor Cyan
aws eks update-kubeconfig --region $Region --name $ClusterName
kubectl get nodes -o wide

Write-Host ">>> 2. Cập nhật Helm Repositories..." -ForegroundColor Cyan
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo add external-secrets https://charts.external-secrets.io
helm repo add argo https://argoproj.github.io/argo-helm
if ($InstallMonitoring) {
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
}
helm repo update

Write-Host ">>> 3. Cài đặt Metrics Server (bắt buộc cho HPA)..." -ForegroundColor Cyan
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

Write-Host ">>> 4. Cài đặt NGINX Ingress Controller (tạo AWS NLB)..." -ForegroundColor Cyan
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
    --namespace ingress-nginx --create-namespace `
    -f k8s/addons/ingress-nginx-values.yaml --wait

Write-Host ">>> 5. Cài đặt External Secrets Operator (đồng bộ AWS Secrets Manager)..." -ForegroundColor Cyan
helm upgrade --install external-secrets external-secrets/external-secrets `
    --namespace external-secrets --create-namespace `
    --set installCRDs=true --wait

Write-Host ">>> 6. Cài đặt ArgoCD & Triển khai ứng dụng Plane GitOps..." -ForegroundColor Cyan
helm upgrade --install argocd argo/argo-cd `
    --namespace argocd --create-namespace `
    --set server.service.type=LoadBalancer --wait

kubectl apply -f k8s/99-argocd/application.yaml

if ($InstallMonitoring) {
    Write-Host ">>> 7. Cài đặt Prometheus & Grafana (Observability Stack)..." -ForegroundColor Cyan
    helm upgrade --install monitoring prometheus-community/kube-prometheus-stack `
        --namespace monitoring --create-namespace `
        --set grafana.service.type=LoadBalancer
}

Write-Host "`n============================================================" -ForegroundColor Green
Write-Host "🎉 CÀI ĐẶT ADD-ONS HOÀN TẤT!" -ForegroundColor Green
Write-Host "Chờ 1-2 phút để AWS cấp DNS cho Load Balancer, kiểm tra bằng:"
Write-Host "  kubectl get svc -n ingress-nginx ingress-nginx-controller"
Write-Host "  kubectl get svc -n argocd argocd-server"
Write-Host "============================================================" -ForegroundColor Green
