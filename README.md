# Nền Tảng Vận Hành Microservices Polyglot Trên Amazon EKS (Online Boutique)

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Ứng dụng thực nghiệm (Upstream):** [GoogleCloudPlatform/microservices-demo](https://github.com/GoogleCloudPlatform/microservices-demo) *(Online Boutique `v0.10.7`)*  
> **Repository:** [DucThinhIsMeX/plane-k8s-microservices-platform](https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform) *(bản lưu Plane cũ nằm tại nhánh `archive/plane`)*

---

## 1. Kiến trúc Microservices tách bạch (11 Services + Redis)

Hệ thống thương mại điện tử **Online Boutique (`v0.10.7`)** gồm **11 microservices độc lập đa ngôn ngữ (Polyglot)** giao tiếp qua **gRPC**, kèm **`redis-cart`** lưu giỏ hàng bền vững trên **AWS EBS `gp3`**:

| Service | Ngôn ngữ | Cổng & Giao thức | Trách nhiệm |
| :--- | :--- | :--- | :--- |
| **`frontend`** | Go | HTTP `:80` → `:8080` | Web UI & API Gateway tiếp nhận request qua NGINX Ingress |
| **`checkoutservice`** | Go | gRPC `:5050` | Điều phối quy trình thanh toán (gọi 6 services liên quan) |
| **`productcatalogservice`** | Go | gRPC `:3550` | Quản lý danh mục sản phẩm và tìm kiếm |
| **`shippingservice`** | Go | gRPC `:50051` | Tính phí vận chuyển và tạo mã vận đơn |
| **`cartservice`** | C# (.NET) | gRPC `:7070` | Quản lý giỏ hàng, lưu trữ dữ liệu vào `redis-cart` |
| **`redis-cart`** | Redis | TCP `:6379` | Lưu dữ liệu giỏ hàng gắn ổ đĩa AWS EBS `2Gi` (`ebs-gp3`) |
| **`currencyservice`** | Node.js | gRPC `:7000` | Quy đổi tỷ giá tiền tệ |
| **`paymentservice`** | Node.js | gRPC `:50051` | Xử lý thanh toán thẻ giả lập |
| **`recommendationservice`** | Python | gRPC `:8080` | Gợi ý sản phẩm dựa trên danh mục |
| **`emailservice`** | Python | gRPC `:5000` → `:8080` | Gửi email xác nhận đơn hàng giả lập |
| **`adservice`** | Java | gRPC `:9555` | Hiển thị quảng cáo theo ngữ cảnh |
| **`loadgenerator`** | Python (Locust) | Client HTTP | Giả lập lưu lượng người dùng liên tục lên `frontend` |

---

## 2. Hạ tầng AWS, GitOps & Observability

- **IaC (`IAC/infra/envs/dev`):** Terraform cấp phát VPC Multi-AZ (`us-east-1a`, `us-east-1b`), Edge NAT/Bastion EC2, cụm **Amazon EKS `v1.35`** (`4` nodes `t3.medium`, IMDSv2 `HopLimit=2`), **12 kho Amazon ECR Private**, và **Rancher Server EC2**.
- **Kubernetes & GitOps (`k8s/`):** Kustomize `base` + `overlays/aws-eks`, ArgoCD `Sync-Wave 0 → 4` (`selfHeal: true`), AWS EBS CSI (`ebs-gp3`), NGINX Ingress Controller (AWS NLB), `cert-manager` (HTTPS Let's Encrypt qua `sslip.io`).
- **Bảo mật & Chịu tải (`k8s/base/04-resilience/`):**
  - **13 Zero-Trust `NetworkPolicy`**: `deny-all` mặc định + phân luồng chặt từng service (ví dụ chỉ `cartservice` gọi được `redis-cart:6379`; chỉ `checkoutservice` gọi được `paymentservice` và `emailservice`).
  - **HPA (`autoscaling/v2`)** cho `frontend`, `checkoutservice`, `productcatalogservice`, `cartservice`, `recommendationservice` và **PDB (`minAvailable: 1`)**.
- **PLG + AIOps Guardian (`k8s/addons/`):** Prometheus + Alertmanager + Loki + Promtail + Grafana Dashboard tùy biến + **AIOps Guardian** (Python 3.12 + Gemini AI + Telegram Bot).

---

## 3. Quy trình triển khai nhanh

```powershell
# 1. Cấp phát hạ tầng AWS
terraform -chdir="IAC\infra\envs\dev" init
terraform -chdir="IAC\infra\envs\dev" apply -auto-approve

# 2. Đồng bộ 12 Docker images (v0.10.7) sang Amazon ECR
.\scripts\sync-ecr-images.ps1

# 3. Cài EKS Add-ons, NGINX NLB, HTTPS, ArgoCD, PLG & AIOps
.\scripts\setup-eks-addons.ps1 -UpdateSslipDomain -GeminiApiKey "<KEY>" -TelegramBotToken "<TOKEN>" -TelegramChatId "<ID>"

# 4. Cập nhật tên miền sslip.io mới lên GitHub để ArgoCD đồng bộ
git add k8s/overlays/aws-eks/ingress-tls-patch.yaml k8s/addons/aiops-ingress.yaml
git commit -m "chore(gitops): update sslip.io domain"
git push origin main

# 5. Dọn sạch tài nguyên AWS sau khi demo
.\scripts\cleanup-eks.ps1 -Force
aws eks delete-addon --cluster-name boutique-dev-eks --addon-name aws-ebs-csi-driver --region us-east-1
terraform -chdir="IAC\infra\envs\dev" destroy -auto-approve
```
