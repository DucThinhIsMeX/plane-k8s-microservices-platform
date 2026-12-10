output "edge_public_ip" {
  description = "IP public của edge (bastion)"
  value       = module.edge.public_ip
}

# ---------- AWS EKS Outputs ----------
output "eks_cluster_name" {
  description = "Tên của EKS Cluster"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Endpoint API Server của EKS"
  value       = module.eks.cluster_endpoint
}

output "eks_update_kubeconfig_cmd" {
  description = "Lệnh cập nhật Kubeconfig trên máy cá nhân để kết nối tới EKS"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

# output "nlb_dns_name" {
#   description = "Địa chỉ truy cập ứng dụng"
#   value       = "http://${module.nlb.dns_name}"
# }
# 
# output "k8s_masters" {
#   value = module.k8s_nodes.masters
# }
# 
# output "k8s_workers" {
#   value = module.k8s_nodes.workers
# }

# ---------- AWS ECR Outputs ----------
output "ecr_registry" {
  description = "Dia chi AWS ECR Registry de push docker images"
  value       = module.ecr.registry
}

output "ecr_repositories" {
  description = "Danh sach ECR Repository URLs cho tung microservice Online Boutique"
  value       = module.ecr.repository_urls
}

output "rancher_url" {
  description = "Giao dien Web Dashboard cua Rancher"
  value       = "https://${aws_instance.rancher.public_ip}/dashboard"
}
