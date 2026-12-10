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

# ---------- Amazon ECR: Private Registry (5 App Services + 5 Datastores/Brokers) ----------
module "ecr" {
  source = "../../modules/ecr"

  prefix = local.name
  repositories = [
    "ui",
    "catalog",
    "catalog-mysql",
    "carts",
    "carts-dynamodb",
    "orders",
    "orders-postgresql",
    "orders-rabbitmq",
    "checkout",
    "checkout-redis"
  ]
}
