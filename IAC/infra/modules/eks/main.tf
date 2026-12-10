resource "aws_eks_cluster" "this" {
  name     = "${var.name}-eks"
  role_arn = var.cluster_role_arn
  version  = var.cluster_version

  vpc_config {
    subnet_ids              = var.control_plane_subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = ["0.0.0.0/0"]
  }

  tags = {
    Name        = "${var.name}-eks"
    Environment = var.name
    ManagedBy   = "Terraform"
  }
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.name}-ng-v2"
  node_role_arn   = var.node_role_arn
  subnet_ids      = var.subnet_ids

  instance_types = var.instance_types
  capacity_type  = "ON_DEMAND"

  scaling_config {
    desired_size = var.desired_size
    max_size     = var.max_size
    min_size     = var.min_size
  }

  update_config {
    max_unavailable = 1
  }

  tags = {
    Name        = "${var.name}-eks-node"
    Environment = var.name
    ManagedBy   = "Terraform"
  }

  depends_on = [
    aws_eks_cluster.this
  ]
}

# Cho phép Pods bên trong container gọi EC2 IMDSv2 (LabRole) để External Secrets & S3 SDK chạy không cần Access Key tĩnh
resource "terraform_data" "eks_nodes_imdsv2" {
  triggers_replace = [aws_eks_node_group.this.id]

  provisioner "local-exec" {
    command     = "foreach ($id in ((aws ec2 describe-instances --region us-east-1 --filters 'Name=tag:eks:nodegroup-name,Values=${aws_eks_node_group.this.node_group_name}' 'Name=instance-state-name,Values=running' --query 'Reservations[*].Instances[*].InstanceId' --output text) -split '\\s+' | Where-Object { $_ })) { aws ec2 modify-instance-metadata-options --region us-east-1 --instance-id $id --http-put-response-hop-limit 2 --http-endpoint enabled | Out-Null }"
    interpreter = ["powershell", "-Command"]
  }
}

# Bật thực thi eBPF NetworkPolicy trực tiếp trên AWS VPC CNI add-on
resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "vpc-cni"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  configuration_values = jsonencode({
    enableNetworkPolicy = "true"
  })

  depends_on = [aws_eks_node_group.this]
}
