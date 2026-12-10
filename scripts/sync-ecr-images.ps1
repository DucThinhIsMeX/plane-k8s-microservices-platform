<#
.SYNOPSIS
    Sync all 5 AWS Retail Store v1.6.3 App Services + 5 Datastores/Brokers into Amazon ECR.
#>
param(
    [string]$Region = "us-east-1",
    [string]$Tag = "1.6.3",
    [string]$Prefix = "retail-dev"
)

$ErrorActionPreference = "Stop"

$AccountId = (aws sts get-caller-identity --query "Account" --output text)
$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"

Write-Host ">>> Logging into Amazon ECR: $Registry" -ForegroundColor Cyan
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $Registry

$ImageMap = @{
    "ui"                = "public.ecr.aws/aws-containers/retail-store-sample-ui:$Tag"
    "catalog"           = "public.ecr.aws/aws-containers/retail-store-sample-catalog:$Tag"
    "carts"             = "public.ecr.aws/aws-containers/retail-store-sample-cart:$Tag"
    "orders"            = "public.ecr.aws/aws-containers/retail-store-sample-orders:$Tag"
    "checkout"          = "public.ecr.aws/aws-containers/retail-store-sample-checkout:$Tag"
    "catalog-mysql"     = "public.ecr.aws/docker/library/mysql:8.0"
    "carts-dynamodb"    = "public.ecr.aws/aws-dynamodb-local/aws-dynamodb-local:1.25.1"
    "orders-postgresql" = "public.ecr.aws/docker/library/postgres:16.1"
    "orders-rabbitmq"   = "public.ecr.aws/docker/library/rabbitmq:3-management"
    "checkout-redis"    = "redis:6.0-alpine"
}

foreach ($svc in $ImageMap.Keys) {
    $src = $ImageMap[$svc]
    $dst = "$Registry/$Prefix/${svc}:$Tag"
    Write-Host ">>> Pull & Push [$svc]: $src -> $dst" -ForegroundColor Yellow
    docker pull $src
    docker tag $src $dst
    docker push $dst
}

Write-Host "[OK] Synced all 10 AWS Retail Store images to Amazon ECR successfully!" -ForegroundColor Green
