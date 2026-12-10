<#
.SYNOPSIS
    Sync all 11 Google Online Boutique v0.10.7 Microservices + redis-cart into Amazon ECR.
#>
param(
    [string]$Region = "us-east-1",
    [string]$Tag = "v0.10.7",
    [string]$Prefix = "boutique-dev"
)

$ErrorActionPreference = "Stop"

$AccountId = (aws sts get-caller-identity --query "Account" --output text)
$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"
$UpstreamRegistry = "us-central1-docker.pkg.dev/online-boutique-ci/microservices-demo"

Write-Host ">>> Logging into Amazon ECR: $Registry" -ForegroundColor Cyan
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $Registry

$ImageMap = @{
    "adservice"             = "$UpstreamRegistry/adservice:$Tag"
    "cartservice"           = "$UpstreamRegistry/cartservice:$Tag"
    "checkoutservice"       = "$UpstreamRegistry/checkoutservice:$Tag"
    "currencyservice"       = "$UpstreamRegistry/currencyservice:$Tag"
    "emailservice"          = "$UpstreamRegistry/emailservice:$Tag"
    "frontend"              = "$UpstreamRegistry/frontend:$Tag"
    "loadgenerator"         = "$UpstreamRegistry/loadgenerator:$Tag"
    "paymentservice"        = "$UpstreamRegistry/paymentservice:$Tag"
    "productcatalogservice" = "$UpstreamRegistry/productcatalogservice:$Tag"
    "recommendationservice" = "$UpstreamRegistry/recommendationservice:$Tag"
    "shippingservice"       = "$UpstreamRegistry/shippingservice:$Tag"
    "redis-cart"            = "redis:alpine"
}

foreach ($svc in $ImageMap.Keys) {
    $src = $ImageMap[$svc]
    $dst = "$Registry/$Prefix/${svc}:$Tag"
    Write-Host ">>> Pull & Push [$svc]: $src -> $dst" -ForegroundColor Yellow
    docker pull $src
    docker tag $src $dst
    docker push $dst
}

Write-Host "[OK] Synced all 12 Online Boutique images to Amazon ECR successfully!" -ForegroundColor Green
