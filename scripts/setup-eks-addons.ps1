<#
.SYNOPSIS
    1-Click setup full EKS Cluster Add-ons for AWS Retail Store:
    1. AWS EBS CSI Driver Add-on + ebs-gp3 StorageClass
    2. Metrics Server (for HPA CPU autoscaling)
    3. NGINX Ingress Controller (AWS NLB in Public Subnets)
    4. cert-manager + Let's Encrypt ClusterIssuer (HTTPS TLS)
    5. ArgoCD GitOps Engine & AWS Retail Store Application
    6. PLG Observability (Prometheus + ServiceMonitors + Grafana + Loki + Alerts + AIOps Guardian)
.EXAMPLE
    .\scripts\setup-eks-addons.ps1
    .\scripts\setup-eks-addons.ps1 -UpdateSslipDomain -GeminiApiKey "..." -TelegramBotToken "..." -TelegramChatId "..."
#>
param(
    [string]$ClusterName = "retail-dev-eks",
    [string]$Region = "us-east-1",
    [switch]$SkipMonitoring,
    [switch]$UpdateSslipDomain,
    [string]$GeminiApiKey = $env:GEMINI_API_KEY,
    [string]$TelegramBotToken = $env:TELEGRAM_BOT_TOKEN,
    [string]$TelegramChatId = $env:TELEGRAM_CHAT_ID,
    [string]$DiscordWebhookUrl = $env:DISCORD_WEBHOOK_URL
)

$ErrorActionPreference = "Stop"

# Resolve helm executable (PATH or local fallback)
$HelmCmd = Get-Command helm -ErrorAction SilentlyContinue
if ($HelmCmd) {
    $HelmExe = $HelmCmd.Source
} elseif (Test-Path "C:\Users\Duc Thinh\Documents\terraform\helm.exe") {
    $HelmExe = "C:\Users\Duc Thinh\Documents\terraform\helm.exe"
} else {
    throw "Helm CLI not found in PATH or C:\Users\Duc Thinh\Documents\terraform\helm.exe"
}

Write-Host ">>> 1. Updating kubeconfig for EKS Cluster '$ClusterName' ($Region)..." -ForegroundColor Cyan
aws eks update-kubeconfig --region $Region --name $ClusterName
kubectl get nodes -o wide

Write-Host ">>> 2. Configuring AWS EBS CSI Driver & StorageClass (ebs-gp3)..." -ForegroundColor Cyan
$existingAddons = ((aws eks list-addons --cluster-name $ClusterName --region $Region --query "addons" --output text) -join " ")
if ($existingAddons -notmatch "aws-ebs-csi-driver") {
    # Khong truyen --service-account-role-arn tren Learner Lab (khong co OIDC IRSA);
    # EBS CSI Controller tu ke thua LabRole qua EC2 Node IMDSv2 (HopLimit = 2)
    aws eks create-addon --cluster-name $ClusterName --addon-name aws-ebs-csi-driver --region $Region | Out-Null
    Write-Host "Waiting for aws-ebs-csi-driver add-on to become ACTIVE..."
    aws eks wait addon-active --cluster-name $ClusterName --addon-name aws-ebs-csi-driver --region $Region
} else {
    Write-Host "aws-ebs-csi-driver already installed."
}
kubectl apply -f k8s/addons/ebs-storageclass.yaml

Write-Host ">>> 3. Updating Helm repositories..." -ForegroundColor Cyan
& $HelmExe repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
& $HelmExe repo add jetstack https://charts.jetstack.io
& $HelmExe repo add argo https://argoproj.github.io/argo-helm
if (-not $SkipMonitoring) {
    & $HelmExe repo add prometheus-community https://prometheus-community.github.io/helm-charts
    & $HelmExe repo add grafana https://grafana.github.io/helm-charts
    & $HelmExe repo add external-secrets https://charts.external-secrets.io
}
& $HelmExe repo update

Write-Host ">>> 4. Installing Metrics Server & Cluster Autoscaler..." -ForegroundColor Cyan
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl apply -f k8s/addons/cluster-autoscaler.yaml

Write-Host ">>> 4b. Installing External Secrets Operator (AWS Secrets Manager sync)..." -ForegroundColor Cyan
& $HelmExe upgrade --install external-secrets external-secrets/external-secrets `
    --namespace external-secrets --create-namespace `
    --set installCRDs=true --disable-openapi-validation --wait

Write-Host ">>> 5. Installing NGINX Ingress Controller (AWS NLB)..." -ForegroundColor Cyan
& $HelmExe upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
    --namespace ingress-nginx --create-namespace `
    -f k8s/addons/ingress-nginx-values.yaml --wait

Write-Host ">>> 6. Installing cert-manager & Let's Encrypt ClusterIssuer..." -ForegroundColor Cyan
& $HelmExe upgrade --install cert-manager jetstack/cert-manager `
    --namespace cert-manager --create-namespace `
    --set crds.enabled=true --wait
kubectl apply -f k8s/addons/cert-manager-issuers.yaml

Write-Host ">>> 7. Installing ArgoCD & Retail Store GitOps Application..." -ForegroundColor Cyan
& $HelmExe upgrade --install argocd argo/argo-cd `
    --namespace argocd --create-namespace `
    --set server.service.type=LoadBalancer --wait
kubectl apply -f k8s/99-argocd/application.yaml
kubectl apply -f k8s/99-argocd/addons-application.yaml

if (-not $SkipMonitoring) {
    Write-Host ">>> 8. Installing PLG Observability (Prometheus, Grafana, Loki, ServiceMonitors, Alerts) & AIOps Guardian..." -ForegroundColor Cyan
    & $HelmExe upgrade --install monitoring prometheus-community/kube-prometheus-stack `
        --namespace monitoring --create-namespace `
        -f k8s/addons/monitoring-values.yaml `
        --set prometheusOperator.admissionWebhooks.enabled=false `
        --set prometheusOperator.tls.enabled=false `
        --disable-openapi-validation --timeout 10m

    & $HelmExe upgrade --install loki grafana/loki-stack `
        --namespace monitoring `
        -f k8s/addons/loki-values.yaml --disable-openapi-validation --wait

    kubectl apply -f k8s/addons/loki-datasource.yaml
    kubectl apply -f k8s/addons/retail-grafana-dashboard.yaml
    kubectl apply -f k8s/addons/retail-servicemonitors.yaml
    kubectl apply -f k8s/addons/retail-alerts.yaml
    kubectl apply -f k8s/addons/alertmanager-aiops-config.yaml

    if ($GeminiApiKey -or $TelegramBotToken -or $TelegramChatId -or $DiscordWebhookUrl) {
        Write-Host "Creating/updating Secret/aiops-secrets in namespace monitoring..." -ForegroundColor Yellow
        kubectl create secret generic aiops-secrets -n monitoring `
            --from-literal=GEMINI_API_KEY="$GeminiApiKey" `
            --from-literal=TELEGRAM_BOT_TOKEN="$TelegramBotToken" `
            --from-literal=TELEGRAM_CHAT_ID="$TelegramChatId" `
            --from-literal=DISCORD_WEBHOOK_URL="$DiscordWebhookUrl" `
            --dry-run=client -o yaml | kubectl apply -f -
    } else {
        Write-Host "[INFO] No AI/Telegram credentials supplied; AIOps Guardian runs in Deterministic K8s Engine mode." -ForegroundColor Yellow
    }

    kubectl apply -f k8s/addons/aiops-guardian.yaml
    kubectl apply -f k8s/addons/aiops-ingress.yaml
}

Write-Host "`n>>> 9. Resolving Ingress NLB endpoint & sslip.io domain..." -ForegroundColor Cyan
$nlbHost = ""
for ($i = 0; $i -lt 12; $i++) {
    $nlbHost = (kubectl get svc -n ingress-nginx ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>$null)
    if ($nlbHost) { break }
    Start-Sleep -Seconds 5
}

$nlbIp = ""
if ($nlbHost) {
    for ($i = 0; $i -lt 12; $i++) {
        try {
            $ips = [System.Net.Dns]::GetHostAddresses($nlbHost) | Where-Object { $_.AddressFamily -eq 'InterNetwork' }
            if ($ips) {
                $nlbIp = $ips[0].IPAddressToString
                break
            }
        } catch {}
        Start-Sleep -Seconds 5
    }
}

if ($nlbIp) {
    Write-Host "NLB Hostname: $nlbHost"
    Write-Host "NLB Public IPv4: $nlbIp (sslip.io domain: shop.$nlbIp.sslip.io)" -ForegroundColor Green
    if ($UpdateSslipDomain) {
        $filesToUpdate = @(
            "k8s/overlays/aws-eks/ingress-tls-patch.yaml",
            "k8s/addons/aiops-ingress.yaml"
        )
        foreach ($file in $filesToUpdate) {
            if (Test-Path $file) {
                $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                $fullPath = (Resolve-Path $file).Path
                $content = [System.IO.File]::ReadAllText($fullPath, $utf8NoBom)
                $updated = [regex]::Replace($content, '(shop|aiops)\.\d{1,3}(?:\.\d{1,3}){3}\.sslip\.io', "`$1.$nlbIp.sslip.io")
                if ($updated -ne $content) {
                    [System.IO.File]::WriteAllText($fullPath, $updated, $utf8NoBom)
                    Write-Host "Updated sslip.io IP -> $nlbIp in $file" -ForegroundColor Yellow
                }
            }
        }
        kubectl apply -f k8s/addons/aiops-ingress.yaml
        Write-Host "[ACTION REQUIRED] Commit & push updated sslip.io files to Git so ArgoCD & cert-manager sync HTTPS for $nlbIp!" -ForegroundColor Magenta
    }
}

Write-Host "`n============================================================" -ForegroundColor Green
Write-Host "[OK] Full EKS Add-ons, PLG & AIOps installation complete!" -ForegroundColor Green
Write-Host "Check endpoints:"
Write-Host "  Retail Store : https://shop.$nlbIp.sslip.io"
Write-Host "  AIOps UI     : https://aiops.$nlbIp.sslip.io"
Write-Host "  ArgoCD LB    : kubectl get svc -n argocd argocd-server"
Write-Host "  Grafana LB   : kubectl get svc -n monitoring monitoring-grafana"
Write-Host "============================================================" -ForegroundColor Green
