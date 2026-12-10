variable "project" {
  description = "Tên dự án đồ án chuyên ngành (Online Boutique Microservices)"
  type        = string
  default     = "boutique"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "region" {
  description = "Learner Lab chỉ cho phép us-east-1"
  type        = string
  default     = "us-east-1"
}

variable "az" {
  type    = string
  default = "us-east-1a"
}

# ---------- Mạng ----------
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  type    = string
  default = "10.0.1.0/24"
}

variable "private_subnet_cidr" {
  type    = string
  default = "10.0.11.0/24"
}

variable "admin_cidrs" {
  description = "IP public của bạn dạng /32, được phép SSH vào edge"
  type        = list(string)

  validation {
    condition     = !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "Không mở SSH cho toàn Internet."
  }
}

# ---------- Máy chủ ----------
variable "key_name" {
  description = "Key pair có sẵn trong Learner Lab"
  type        = string
  default     = "vockey"
}

variable "instance_profile_name" {
  description = "Instance profile có sẵn trong Learner Lab"
  type        = string
  default     = "LabInstanceProfile"
}

variable "lab_role_name" {
  description = "IAM Role có sẵn trong Learner Lab cho EKS"
  type        = string
  default     = "LabRole"
}

variable "edge_instance_type" {
  type    = string
  default = "t3.small"
}

variable "edge_private_ip" {
  type    = string
  default = "10.0.1.10"
}

variable "k8s_nodes" {
  description = "Các node Kubernetes. Tên node cũng là hostname"
  type = map(object({
    role          = string
    instance_type = string
    private_ip    = string
    volume_size   = number
  }))
  default = {
    k8s-master   = { role = "master", instance_type = "t3.medium", private_ip = "10.0.11.10", volume_size = 30 }
    k8s-worker-1 = { role = "worker", instance_type = "t3.large", private_ip = "10.0.11.21", volume_size = 40 }
    k8s-worker-2 = { role = "worker", instance_type = "t3.large", private_ip = "10.0.11.22", volume_size = 40 }
  }
}

# ---------- Ingress ----------
variable "ingress_http_node_port" {
  description = "NodePort HTTP của Traefik, phải khớp group_vars của Ansible"
  type        = number
  default     = 30080
}

variable "ingress_https_node_port" {
  description = "NodePort HTTPS của Traefik"
  type        = number
  default     = 30443
}

variable "ingress_argocd_node_port" {
  description = "NodePort của ArgoCD Web UI"
  type        = number
  default     = 30085
}

# ---------- Registry & Secrets ----------
variable "ssh_user" {
  type    = string
  default = "ubuntu"
}

variable "ssh_private_key_path" {
  description = "Đường dẫn file khóa tải từ Learner Lab (labsuser.pem)"
  type        = string
  default     = "~/.ssh/labsuser.pem"
}

# ---------- AWS Multi-AZ Networking ----------
variable "az_b" {
  description = "AZ thứ 2 để triển khai EKS Multi-AZ Private/Public Subnets"
  type        = string
  default     = "us-east-1b"
}

variable "private_subnet_b_cidr" {
  description = "Subnet B trong Private Zone"
  type        = string
  default     = "10.0.12.0/24"
}
