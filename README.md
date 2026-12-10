# Nền Tảng Vận Hành Microservices Chuẩn AWS EKS (AWS Retail Store Sample App)

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Ứng dụng thực nghiệm (Upstream AWS Containers):** [aws-containers/retail-store-sample-app](https://github.com/aws-containers/retail-store-sample-app) *(v1.6.3)*  
> **Repository:** [DucThinhIsMeX/plane-k8s-microservices-platform](https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform) *(bản cũ: `archive/plane`, `archive/online-boutique`)*

---

## 1. Kiến trúc Microservices & Database-per-Service

Hệ thống thương mại điện tử **AWS Retail Store (`v1.6.3`)** tách bạch **5 microservices ứng dụng** đi kèm **5 cơ sở dữ liệu / message broker độc lập** (mỗi service sở hữu một datastore riêng biệt):

| Service | Ngôn ngữ | Datastore / Broker sở hữu riêng | Metrics & Giao tiếp |
| :--- | :--- | :--- | :--- |
| **`ui`** | Java (Spring Boot) | Không giữ DB riêng | HTTP `:8080`, `/actuator/prometheus`, gọi `catalog`, `carts`, `checkout`, `orders` |
| **`catalog`** | Go | **`catalog-mysql`** (MySQL 8.0 + EBS `2Gi`) | HTTP `:8080`, `/metrics` |
| **`carts`** | Java (Spring Boot) | **`carts-dynamodb`** (DynamoDB Local `:8000`) | HTTP `:8080`, `/actuator/prometheus` |
| **`orders`** | Java (Spring Boot) | **`orders-postgresql`** (PostgreSQL 16 + EBS `2Gi`) & **`orders-rabbitmq`** (RabbitMQ `:5672` + EBS `2Gi`) | HTTP `:8080`, `/actuator/prometheus`, Event-driven |
| **`checkout`** | Node.js | **`checkout-redis`** (Redis 6 `:6379`) | HTTP `:8080`, `/metrics`, gọi `http://orders:80` |

---

## 2. Hạ tầng AWS, GitOps & Observability

- **IaC (`IAC/infra/envs/dev`):** Terraform thuần dịch vụ AWS Managed (không tạo EC2 riêng lẻ): VPC Multi-AZ (`us-east-1a`, `us-east-1b`), **AWS Managed NAT Gateway**, cụm **Amazon EKS `retail-dev-eks` (`v1.35`, `4 x t3.medium`, IMDSv2 `HopLimit=2`)**, và **10 kho Amazon ECR Private**.
- **Kubernetes & GitOps (`k8s/`):** Kustomize `base` + `overlays/aws-eks`, ArgoCD `Sync-Wave 0 → 4` (`selfHeal: true`), AWS EBS CSI (`ebs-gp3` cho MySQL, PostgreSQL, RabbitMQ), NGINX Ingress (AWS NLB), `cert-manager` (HTTPS Let's Encrypt qua `sslip.io`).
- **Bảo mật & Chịu tải (`k8s/base/04-resilience/`):**
  - **11 Zero-Trust `NetworkPolicy`** (`deny-all` mặc định + cô lập Database-per-Service: ví dụ chỉ `catalog` gọi được `catalog-mysql:3306`, chỉ `carts` gọi được `carts-dynamodb:8000`, chỉ `orders` gọi được PostgreSQL/RabbitMQ, chỉ `checkout` gọi được `checkout-redis:6379`).
  - **HPA (`autoscaling/v2`)** cho `ui`, `catalog`, `carts`, `orders`, `checkout` và **PDB (`minAvailable: 1`)** cho `ui`, `catalog`.
- **PLG + ServiceMonitors + AIOps Guardian (`k8s/addons/`):** Prometheus (`retail-servicemonitors.yaml` thu thập `/actuator/prometheus` & `/metrics` trực tiếp từ 5 services) + Alertmanager + Loki + Promtail + Grafana Custom Dashboard + **AIOps Guardian** (Python 3.12 + Gemini AI + Telegram Bot).

---

## 3. Quy trình triển khai nhanh

```powershell
# 1. Cấp phát hạ tầng AWS
terraform -chdir="IAC\infra\envs\dev" init
terraform -chdir="IAC\infra\envs\dev" apply -auto-approve

# 2. Đồng bộ 10 Docker images (v1.6.3) sang Amazon ECR
.\scripts\sync-ecr-images.ps1

# 3. Cài EKS Add-ons, NGINX NLB, HTTPS, ArgoCD, PLG & AIOps
.\scripts\setup-eks-addons.ps1 -UpdateSslipDomain -GeminiApiKey "<KEY>" -TelegramBotToken "<TOKEN>" -TelegramChatId "<ID>"

# 4. Cập nhật tên miền sslip.io mới lên GitHub để ArgoCD đồng bộ
git add k8s/overlays/aws-eks/ingress-tls-patch.yaml k8s/addons/aiops-ingress.yaml
git commit -m "chore(gitops): update sslip.io domain"
git push origin main

# 5. Dọn sạch tài nguyên AWS sau khi demo
.\scripts\cleanup-eks.ps1 -Force
aws eks delete-addon --cluster-name retail-dev-eks --addon-name aws-ebs-csi-driver --region us-east-1
terraform -chdir="IAC\infra\envs\dev" destroy -auto-approve
```
