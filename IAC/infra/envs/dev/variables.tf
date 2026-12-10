variable "project" {
  description = "Tên dự án đồ án chuyên ngành (AWS Retail Store Microservices)"
  type        = string
  default     = "retail"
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

variable "az_b" {
  description = "AZ thứ 2 để triển khai EKS Multi-AZ Private/Public Subnets"
  type        = string
  default     = "us-east-1b"
}

# ---------- Mạng VPC ----------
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

variable "private_subnet_b_cidr" {
  description = "Subnet B trong Private Zone"
  type        = string
  default     = "10.0.12.0/24"
}

# ---------- IAM Role (AWS Learner Lab) ----------
variable "lab_role_name" {
  description = "IAM Role có sẵn trong Learner Lab cho EKS"
  type        = string
  default     = "LabRole"
}
