<#
.SYNOPSIS
    Đồng bộ 6 Docker Images của Plane v1.5.0 vào Amazon ECR từ máy cá nhân.
    Dùng khi chạy với AWS Learner Lab (Credential thay đổi mỗi phiên 4 giờ).
#>
param(
    [string]$Region = "us-east-1",
    [string]$Tag = "v1.5.0",
    [string]$Prefix = "plane-dev"
)

$ErrorActionPreference = "Stop"

$AccountId = (aws sts get-caller-identity --query "Account" --output text)
$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"

Write-Host ">>> Đăng nhập Amazon ECR: $Registry" -ForegroundColor Cyan
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $Registry

$ImageMap = @{
    "plane-api"      = "makeplane/plane-backend"
    "plane-worker"   = "makeplane/plane-backend"
    "plane-beat"     = "makeplane/plane-backend"
    "plane-migrator" = "makeplane/plane-backend"
    "plane-frontend" = "makeplane/plane-frontend"
    "plane-live"     = "makeplane/plane-live"
}

foreach ($svc in $ImageMap.Keys) {
    $src = "$($ImageMap[$svc]):$Tag"
    $dst = "$Registry/$Prefix/${svc}:$Tag"
    Write-Host ">>> Pull & Push [$svc]: $src -> $dst" -ForegroundColor Yellow
    docker pull $src
    docker tag $src $dst
    docker push $dst
}

Write-Host "✅ Đã đồng bộ xong 6 images lên Amazon ECR!" -ForegroundColor Green
