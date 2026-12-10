output "vpc_id" {
  description = "ID cua AWS VPC"
  value       = module.network.vpc_id
}

output "nat_gateway_public_ip" {
  description = "IP public cua AWS Managed NAT Gateway"
  value       = module.network.nat_gateway_public_ip
}

# ---------- AWS EKS Outputs ----------
output "eks_cluster_name" {
  description = "Ten cua EKS Cluster"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Endpoint API Server cua EKS"
  value       = module.eks.cluster_endpoint
}

output "eks_update_kubeconfig_cmd" {
  description = "Lenh cap nhat Kubeconfig tren may ca nhan de ket noi toi EKS"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

# ---------- AWS ECR Outputs ----------
output "ecr_registry" {
  description = "Dia chi AWS ECR Registry de push docker images"
  value       = module.ecr.registry
}

output "ecr_repositories" {
  description = "Danh sach ECR Repository URLs cho tung microservice Retail Store"
  value       = module.ecr.repository_urls
}
