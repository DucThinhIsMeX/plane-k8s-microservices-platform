data "aws_caller_identity" "current" {}

# Ubuntu Server 24.04 LTS mới nhất của Canonical
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Learner Lab không cho tạo IAM role: dùng instance profile và LabRole có sẵn
data "aws_iam_instance_profile" "lab" {
  name = var.instance_profile_name
}

data "aws_iam_role" "lab" {
  name = var.lab_role_name
}

locals {
  name = "${var.project}-${var.environment}"

  ingress_listeners = {
    http   = { port = 80, node_port = var.ingress_http_node_port }
    https  = { port = 443, node_port = var.ingress_https_node_port }
    argocd = { port = 30085, node_port = var.ingress_argocd_node_port }
  }
}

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

module "security" {
  source = "../../modules/security"

  name                = local.name
  vpc_id              = module.network.vpc_id
  private_subnet_cidr = module.network.private_subnet_cidr
  admin_cidrs         = var.admin_cidrs
  ingress_node_ports  = [var.ingress_http_node_port, var.ingress_https_node_port, var.ingress_argocd_node_port]
}

module "edge" {
  source = "../../modules/edge"

  name                   = local.name
  ami_id                 = data.aws_ami.ubuntu.id
  instance_type          = var.edge_instance_type
  subnet_id              = module.network.public_subnet_id
  private_ip             = var.edge_private_ip
  security_group_id      = module.security.edge_sg_id
  key_name               = var.key_name
  instance_profile       = data.aws_iam_instance_profile.lab.name
  private_subnet_cidr    = module.network.private_subnet_cidr
  private_route_table_id = module.network.private_route_table_id
}

# ---------- AWS EKS: Managed Kubernetes Service ----------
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

  depends_on = [module.edge]
}

# module "k8s_nodes" {
#   source = "../../modules/k8s-nodes"
# 
#   name              = local.name
#   ami_id            = data.aws_ami.ubuntu.id
#   subnet_id         = module.network.private_subnet_id
#   security_group_id = module.security.k8s_sg_id
#   key_name          = var.key_name
#   instance_profile  = data.aws_iam_instance_profile.lab.name
#   nodes             = var.k8s_nodes
# 
#   # Node cần NAT để tải gói ngay từ lần khởi động đầu
#   depends_on = [module.edge]
# }

# module "nlb" {
#   source = "../../modules/nlb"
# 
#   name                = local.name
#   vpc_id              = module.network.vpc_id
#   subnet_id           = module.network.public_subnet_id
#   security_group_id   = module.security.nlb_sg_id
#   worker_instance_ids = module.k8s_nodes.worker_instance_ids
#   listeners           = local.ingress_listeners
# }

# Máy ảo Rancher Server đặt ở Public Subnet để người quản trị truy cập Web Dashboard
resource "aws_instance" "rancher" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.medium"
  subnet_id                   = module.network.public_subnet_id
  vpc_security_group_ids      = [module.security.rancher_sg_id]
  key_name                    = var.key_name
  iam_instance_profile        = data.aws_iam_instance_profile.lab.name
  associate_public_ip_address = true

  root_block_device {
    volume_type = "gp3"
    volume_size = 30
  }

  user_data = <<-EOF
              #!/bin/bash
              apt-get update && apt-get install -y docker.io
              systemctl enable --now docker
              docker run -d --restart=unless-stopped -p 80:80 -p 443:443 --privileged rancher/rancher:latest
              EOF

  tags = {
    Name = "${local.name}-rancher"
    Role = "rancher"
  }
}

# ---------- AWS Native Services: Tầng Lưu trữ Stateful ----------
resource "random_password" "rds_password" {
  length  = 24
  special = false # Tránh ký tự đặc biệt làm hỏng URI postgresql://
}

resource "random_password" "plane_secret_key" {
  length  = 50
  special = false
}

resource "random_password" "live_secret_key" {
  length  = 32
  special = false
}

resource "random_password" "rabbitmq_password" {
  length  = 24
  special = false
}

module "rds" {
  source = "../../modules/rds"

  name              = local.name
  subnet_ids        = module.network.private_subnet_ids
  security_group_id = module.security.rds_sg_id
  instance_class    = var.db_instance_class
  allocated_storage = 20
  db_name           = var.db_name
  username          = var.db_username
  password          = random_password.rds_password.result
}

# Cho phép EKS Worker Nodes (mang Cluster Security Group mặc định của EKS) truy cập RDS cổng 5432
resource "aws_vpc_security_group_ingress_rule" "rds_from_eks" {
  security_group_id            = module.security.rds_sg_id
  description                  = "PostgreSQL port 5432 tu EKS Worker Nodes"
  referenced_security_group_id = module.eks.cluster_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

module "s3_plane" {
  source = "../../modules/s3-plane"

  bucket_name   = "${local.name}-plane-assets-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

# ---------- AWS Native Registry: Amazon ECR ----------
module "ecr" {
  source = "../../modules/ecr"

  prefix       = local.name
  repositories = ["plane-frontend", "plane-admin", "plane-space", "plane-api", "plane-live", "plane-worker", "plane-beat", "plane-migrator"]
}

module "secrets" {
  source = "../../modules/secrets"

  prefix  = local.name
  secrets = var.app_secrets
}

# Secret tổng hợp chuẩn Runtime để External Secrets Operator (ESO) kéo trực tiếp vào K8s Namespace 'plane'
resource "aws_secretsmanager_secret" "plane_runtime" {
  name                    = "${local.name}/plane-runtime"
  description             = "Thong tin ket noi RDS, RabbitMQ va khoa bao mat cho Plane microservices tren EKS"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "plane_runtime" {
  secret_id = aws_secretsmanager_secret.plane_runtime.id
  secret_string = jsonencode({
    POSTGRES_USER          = var.db_username
    POSTGRES_PASSWORD      = random_password.rds_password.result
    POSTGRES_HOST          = module.rds.address
    POSTGRES_PORT          = "5432"
    POSTGRES_DB            = var.db_name
    DATABASE_URL           = "postgresql://${var.db_username}:${random_password.rds_password.result}@${module.rds.endpoint}/${var.db_name}"
    SECRET_KEY             = random_password.plane_secret_key.result
    LIVE_SERVER_SECRET_KEY = random_password.live_secret_key.result
    RABBITMQ_USER          = "plane"
    RABBITMQ_PASSWORD      = random_password.rabbitmq_password.result
    AMQP_URL               = "amqp://plane:${random_password.rabbitmq_password.result}@plane-rabbitmq:5672/plane"
  })
}

# Sinh inventory và ssh config cho Ansible (danh rieng cho mo hinh EC2 self-hosted)
# resource "local_file" "ansible_inventory" {
#   filename        = "${path.root}/generated/inventory.ini"
#   file_permission = "0644"
#   content = templatefile("${path.root}/templates/inventory.ini.tftpl", {
#     edge_public_ip = module.edge.public_ip
#     masters        = module.k8s_nodes.masters
#     workers        = module.k8s_nodes.workers
#     ssh_user       = var.ssh_user
#     ssh_key_path   = var.ssh_private_key_path
#   })
# }
# 
# resource "local_file" "ssh_config" {
#   filename        = "${path.root}/generated/ssh_config"
#   file_permission = "0644"
#   content = templatefile("${path.root}/templates/ssh_config.tftpl", {
#     edge_public_ip = module.edge.public_ip
#     nodes          = merge(module.k8s_nodes.masters, module.k8s_nodes.workers)
#     ssh_user       = var.ssh_user
#     ssh_key_path   = var.ssh_private_key_path
#   })
# }
