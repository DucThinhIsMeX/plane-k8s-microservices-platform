# CẤU TRÚC TRIỂN KHAI KUBERNETES GITOPS CHO PLANE TRÊN AWS EKS

Thư mục này chứa toàn bộ cấu hình Kubernetes (Manifests) của hệ thống **Plane v1.5.0**, được tổ chức theo mô hình **Kustomize (`base` + `overlays`) & GitOps (ArgoCD)** chuẩn Production trên **Amazon EKS**.

---

## 1. NGUYÊN TẮC THIẾT KẾ KIẾN TRÚC

Hệ thống áp dụng triệt để nguyên tắc **Decoupled Architecture (Tách biệt Stateless và Stateful)** và **Zero-Trust Security**:

```text
Internet
   │
   ▼
[AWS Network Load Balancer] <── Tạo tự động bởi NGINX Ingress Controller
   │                             (k8s/addons/ingress-nginx-values.yaml)
   ▼
[plane-ingress (NGINX)]
   ├── /live/*            ──> [plane-live] (WebSocket Hocuspocus, HPA 2-4)
   ├── /api/*, /auth/*    ──> [plane-api]  (Django ASGI/Gunicorn, HPA 2-5)
   └── /*                 ──> [plane-frontend] (Caddy SPA, HPA 2-5)
                                     │
         ┌───────────────────────────┼───────────────────────────┐
         ▼                           ▼                           ▼
   [plane-redis]              [plane-rabbitmq]          [External Secrets (ESO)]
  (Cache & Live Pub/Sub)    (Celery Task Broker)       (Đồng bộ AWS Secrets Manager)
         ▲                           ▲
         └───────────┬───────────────┘
                     │
       [plane-worker] & [plane-beat]

   ════ Tầng Stateful bên ngoài EKS (AWS Managed PaaS) ════
   • Amazon RDS PostgreSQL 16.11 (Database quan hệ, Private Subnet)
   • Amazon S3 Bucket (Ảnh chụp, Tài liệu đính kèm; dùng LabRole IAM)
   • AWS Secrets Manager (plane-dev/plane-runtime)
   • Amazon ECR (6 repositories riêng biệt cho 6 microservices)
```

---

## 2. THỨ TỰ KHỞI CHẠY (ARGOCD SYNC-WAVES)

| Wave | Thành phần | Ý nghĩa kỹ thuật |
| :--- | :--- | :--- |
| **`-2`** | `Namespace/plane` | Tạo không gian làm việc với chuẩn bảo mật `baseline`. |
| **`-1`** | `ConfigMap`, `SecretStore`, `ExternalSecret` | Tải cấu hình và đồng bộ mật khẩu thật từ AWS Secrets Manager thành `Secret/plane-secret`. |
| **`0`** | `plane-redis`, `plane-rabbitmq`, `NetworkPolicy` | Khởi chạy tầng Cache/Broker nội bộ và thiết lập tường lửa giữa các Pod. |
| **`1`** | `Job/plane-migrator` | Chạy nâng cấp schema cơ sở dữ liệu trên AWS RDS trước khi API bật. |
| **`2`** | `plane-api`, `plane-live`, `plane-frontend` | Khởi động các dịch vụ chính (kèm `initContainers` đợi Redis và `startupProbe`/`readinessProbe`). |
| **`3`** | `plane-worker`, `plane-beat` | Khởi động tầng xử lý nền bất đồng bộ & cron scheduler (`replicas: 1`, `Recreate`). |
| **`4`** | `Ingress`, `HPA`, `PodDisruptionBudget` | Mở đường lưu lượng ngoài Internet và bật tự động co giãn / chống gián đoạn. |

---

## 3. CẤU TRÚC THƯ MỤC

```text
k8s/
├── base/                           # Cấu hình lõi dùng chung mọi môi trường
│   ├── kustomization.yaml
│   ├── 00-namespace.yaml
│   ├── 01-configs/configmap.yaml
│   ├── 02-broker/{redis,rabbitmq}.yaml
│   ├── 03-services/plane-{migrator,api,frontend,live,worker,beat}.yaml
│   ├── 04-ingress/ingress.yaml
│   └── 05-resilience/{hpa,pdb,network-policy}.yaml
├── overlays/
│   └── aws-eks/                    # Cấu hình ghi đè dành riêng cho AWS EKS
│       ├── kustomization.yaml
│       ├── external-secret.yaml    # Kết nối AWS Secrets Manager (không lộ mật khẩu trên Git)
│       └── image-patch.yaml        # Gắn 6 URI Image từ Amazon ECR
├── addons/
│   └── ingress-nginx-values.yaml   # Helm values tạo AWS Network Load Balancer
└── 99-argocd/
    └── application.yaml            # ArgoCD Application trỏ vào overlays/aws-eks
```

---

## 4. LỆNH TRIỂN KHAI & KIỂM TRA

```bash
# Kiểm tra bản render Kustomize hoàn chỉnh (tốn $0, chạy offline)
kubectl kustomize k8s/overlays/aws-eks

# Triển khai trực tiếp bằng Kustomize lên AWS EKS
kubectl apply -k k8s/overlays/aws-eks

# Hoặc triển khai tự động qua GitOps ArgoCD
kubectl apply -f k8s/99-argocd/application.yaml
```
