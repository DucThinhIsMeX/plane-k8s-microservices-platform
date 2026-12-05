<#
.SYNOPSIS
    Safely clean up Kubernetes LoadBalancers, Ingresses, ArgoCD Apps, and EBS PVCs
    BEFORE running `terraform destroy` so AWS NLBs and EBS volumes do not orphan or block VPC deletion.
.EXAMPLE
    .\scripts\cleanup-eks.ps1
    .\scripts\cleanup-eks.ps1 -Force
#>
param(
    [string]$ClusterName = "plane-dev-eks",
    [string]$Region = "us-east-1",
    [switch]$Force
)

$ErrorActionPreference = "Continue"

if (-not $Force) {
    $confirm = Read-Host "This will delete Plane ArgoCD App, all LoadBalancer services, Helm addons, and EBS PVCs on '$ClusterName'. Type YES to continue"
    if ($confirm -ne "YES") {
        Write-Host "Aborted." -ForegroundColor Yellow
        exit 0
    }
}

$HelmCmd = Get-Command helm -ErrorAction SilentlyContinue
if ($HelmCmd) {
    $HelmExe = $HelmCmd.Source
} elseif (Test-Path "C:\Users\Duc Thinh\Documents\terraform\helm.exe") {
    $HelmExe = "C:\Users\Duc Thinh\Documents\terraform\helm.exe"
} else {
    throw "Helm CLI not found in PATH or C:\Users\Duc Thinh\Documents\terraform\helm.exe"
}

Write-Host ">>> 1. Ensuring kubeconfig points to '$ClusterName'..." -ForegroundColor Cyan
aws eks update-kubeconfig --region $Region --name $ClusterName

Write-Host ">>> 2. Deleting ArgoCD Plane Application & Plane namespace/PVCs..." -ForegroundColor Cyan
kubectl delete application plane-platform -n argocd --ignore-not-found --wait=true --timeout=120s
kubectl delete pvc --all -n plane --ignore-not-found --wait=true --timeout=60s
kubectl delete namespace plane --ignore-not-found --wait=true --timeout=120s

Write-Host ">>> 3. Deleting AIOps & Monitoring resources (including Grafana LoadBalancer)..." -ForegroundColor Cyan
kubectl delete -f k8s/addons/aiops-ingress.yaml --ignore-not-found
kubectl delete -f k8s/addons/aiops-guardian.yaml --ignore-not-found
kubectl delete -f k8s/addons/alertmanager-aiops-config.yaml --ignore-not-found
kubectl delete -f k8s/addons/plane-alerts.yaml --ignore-not-found
kubectl delete -f k8s/addons/plane-grafana-dashboard.yaml --ignore-not-found
kubectl delete -f k8s/addons/loki-datasource.yaml --ignore-not-found
& $HelmExe uninstall loki -n monitoring 2>$null
& $HelmExe uninstall monitoring -n monitoring 2>$null

Write-Host ">>> 4. Uninstalling ArgoCD, External Secrets, cert-manager, and ingress-nginx (AWS NLBs)..." -ForegroundColor Cyan
& $HelmExe uninstall argocd -n argocd 2>$null
kubectl delete -f k8s/addons/cert-manager-issuers.yaml --ignore-not-found
& $HelmExe uninstall cert-manager -n cert-manager 2>$null
& $HelmExe uninstall external-secrets -n external-secrets 2>$null
& $HelmExe uninstall ingress-nginx -n ingress-nginx 2>$null

Write-Host ">>> 5. Removing EBS StorageClass & residual namespaces..." -ForegroundColor Cyan
kubectl delete -f k8s/addons/ebs-storageclass.yaml --ignore-not-found
foreach ($ns in @("monitoring", "argocd", "cert-manager", "external-secrets", "ingress-nginx")) {
    kubectl delete namespace $ns --ignore-not-found --timeout=60s
}

Write-Host ">>> 6. Waiting 30s for AWS Load Balancers & EBS volumes to detach cleanly..." -ForegroundColor Yellow
Start-Sleep -Seconds 30

Write-Host "`nRemaining LoadBalancers / PVs (should be empty):" -ForegroundColor Cyan
kubectl get svc -A | Select-String "LoadBalancer"
kubectl get pv

Write-Host "`n[OK] Kubernetes cleanup complete! Now you can safely run:" -ForegroundColor Green
Write-Host "  cd IAC\infra\envs\dev"
Write-Host "  terraform destroy"
