data "aws_caller_identity" "current" {}

# Learner Lab không cho tạo IAM role mới: dùng LabRole có sẵn của AWS Academy
data "aws_iam_role" "lab" {
  name = var.lab_role_name
}

locals {
  name = "${var.project}-${var.environment}"
}

# ---------- AWS Managed Networking (VPC + Multi-AZ Subnets + NAT Gateway + S3 Endpoint) ----------
module "network" {
  source = "../../modules/network"

  name                  = local.name
  region                = var.region
  az                    = var.az
  az_b                  = var.az_b
  vpc_cidr              = var.vpc_cidr
  public_subnet_cidr    = var.public_subnet_cidr
  private_subnet_cidr   = var.private_subnet_cidr
  private_subnet_b_cidr = var.private_subnet_b_cidr
}

# ---------- Amazon EKS: Managed Kubernetes Control Plane & Node Group ----------
module "eks" {
  source = "../../modules/eks"

  name                     = local.name
  cluster_role_arn         = data.aws_iam_role.lab.arn
  node_role_arn            = data.aws_iam_role.lab.arn
  subnet_ids               = module.network.private_subnet_ids
  control_plane_subnet_ids = module.network.all_subnet_ids
  instance_types           = ["t3.medium"]
  desired_size             = 4
  min_size                 = 2
  max_size                 = 5

  depends_on = [module.network]
}

# ---------- Amazon ECR: Private Registry (5 App Microservices) ----------
module "ecr" {
  source = "../../modules/ecr"

  prefix = local.name
  repositories = [
    "ui",
    "catalog",
    "carts",
    "orders",
    "checkout"
  ]
}

# ---------- AWS Managed Data & Messaging Services (RDS Multi-AZ, DynamoDB, ElastiCache, SQS, Secrets Manager) ----------
module "data" {
  source = "../../modules/data"

  name               = local.name
  vpc_id             = module.network.vpc_id
  vpc_cidr           = var.vpc_cidr
  private_subnet_ids = module.network.private_subnet_ids
  multi_az           = true

  depends_on = [module.network]
}

# Tự động cập nhật Endpoint của RDS/DynamoDB/ElastiCache/SQS vào Kustomize Overlay
resource "local_file" "k8s_cloud_native_patch" {
  filename = "${path.module}/../../../k8s/overlays/aws-eks/cloud-native-patch.yaml"
  content  = <<-YAML
    # Cấu hình kết nối trực tiếp tới AWS Managed Databases & Messaging Services (sinh tự động bởi Terraform)
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: catalog
      namespace: retail
    data:
      RETAIL_CATALOG_PERSISTENCE_ENDPOINT: "${module.data.rds_mysql_endpoint}"
    ---
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: carts
      namespace: retail
    data:
      AWS_REGION: "${var.region}"
      RETAIL_CART_PERSISTENCE_DYNAMODB_TABLE_NAME: "${module.data.dynamodb_carts_table}"
      RETAIL_CART_PERSISTENCE_DYNAMODB_CREATE_TABLE: "false"
      RETAIL_CART_PERSISTENCE_DYNAMODB_ENDPOINT: ""
    ---
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: orders
      namespace: retail
    data:
      AWS_REGION: "${var.region}"
      RETAIL_ORDERS_PERSISTENCE_ENDPOINT: "${module.data.rds_postgresql_endpoint}"
      RETAIL_ORDERS_MESSAGING_PROVIDER: "sqs"
      RETAIL_ORDERS_MESSAGING_SQS_TOPIC: "${module.data.sqs_orders_queue_name}"
      RETAIL_ORDERS_MESSAGING_RABBITMQ_ADDRESSES: ""
    ---
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: orders
      namespace: retail
    spec:
      template:
        spec:
          containers:
            - name: orders
              envFrom:
                - configMapRef:
                    name: orders
                - secretRef:
                    name: orders-db
    ---
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: checkout
      namespace: retail
    data:
      RETAIL_CHECKOUT_PERSISTENCE_REDIS_URL: "redis://${module.data.elasticache_redis_endpoint}"
  YAML
}
