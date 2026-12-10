# BÁO CÁO KIẾN TRÚC & KẾ HOẠCH TRIỂN KHAI NỀN TẢNG MICROSERVICES TRÊN KUBERNETES & AWS CLOUD

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Link ứng dụng gốc (Upstream Online Boutique):** https://github.com/GoogleCloudPlatform/microservices-demo *(v0.10.7)*  
> **Link kho lưu trữ đồ án (GitOps & IaC):** https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform *(bản cũ lưu tại nhánh `archive/plane`)*  
> **Môi trường Cloud:** Amazon Web Services — Region `us-east-1` (AWS Academy Learner Lab)

---

## 1. Tóm tắt tổng quan (Executive Summary)

- **Mục tiêu:** Xây dựng nền tảng triển khai và vận hành kiến trúc microservices tách bạch chuẩn Cloud-Native trên **Amazon EKS**, sử dụng ứng dụng thực nghiệm **Google Online Boutique (`v0.10.7`)** gồm **11 microservices đa ngôn ngữ (Polyglot)** giao tiếp qua **gRPC** cùng **`redis-cart`**.
- **Phạm vi công việc:** Thiết kế mạng Multi-AZ VPC, cụm **Amazon EKS (`v1.35`)**, **12 kho Amazon ECR**, **AWS EBS CSI (`ebs-gp3`)**, **NGINX Ingress (AWS NLB)**, **cert-manager (HTTPS Let's Encrypt)**, **ArgoCD GitOps**, **13 Zero-Trust NetworkPolicy** phân tách từng dịch vụ, **HPA/PDB**, giám sát **PLG (Prometheus–Loki–Grafana)** và **AIOps Guardian (Gemini AI + Telegram)**.
- **Trạng thái hiện tại:** Đã hoàn tất chuyển đổi toàn bộ mã nguồn IaC ([IAC/](IAC)), bộ manifest Kubernetes ([k8s/](k8s)), pipeline CI/CD ([ci-cd.yml](.github/workflows/ci-cd.yml)) và kịch bản tự động ([scripts/](scripts)); sẵn sàng triển khai lên AWS EKS để kiểm chứng trực tiếp.

---

## 2. Kiến trúc & Môi trường triển khai

### 2.1. Sơ đồ 11 Microservices Polyglot & Luồng giao tiếp gRPC

```mermaid
flowchart TB
    USER["Người dùng (HTTPS)"] --> INGRESS["NGINX Ingress + HTTPS Let's Encrypt"]
    LOCUST["loadgenerator (Python Locust)"] -->|HTTP Load| FE
    INGRESS --> FE["frontend (Go · HTTP :8080)"]

    FE -->|gRPC :3550| CAT["productcatalogservice (Go)"]
    FE -->|gRPC :7000| CUR["currencyservice (Node.js)"]
    FE -->|gRPC :7070| CART["cartservice (C# .NET)"]
    FE -->|gRPC :8080| REC["recommendationservice (Python)"]
    FE -->|gRPC :50051| SHIP["shippingservice (Go)"]
    FE -->|gRPC :9555| AD["adservice (Java)"]
    FE -->|gRPC :5050| CHK["checkoutservice (Go · Orchestrator)"]

    REC -->|gRPC :3550| CAT
    CART -->|TCP :6379| REDIS[("redis-cart + EBS 2Gi gp3")]

    CHK -->|gRPC :3550| CAT
    CHK -->|gRPC :7000| CUR
    CHK -->|gRPC :7070| CART
    CHK -->|gRPC :50051| SHIP
    CHK -->|gRPC :50051| PAY["paymentservice (Node.js)"]
    CHK -->|gRPC :5000->8080| EMAIL["emailservice (Python)"]
```

### 2.2. Sơ đồ kiến trúc hạ tầng AWS Cloud-Native & GitOps

```mermaid
flowchart TB
    subgraph GITOPS["1. Quy trình CI/CD DevSecOps & GitOps"]
        direction TB
        DEV["Kỹ sư DevOps"]
        REPO["GitHub Repo (k8s/, IAC/)"]
        GHA["GitHub Actions CI (5 Stages: Terraform, Trivy, Kustomize, Kubeconform, ECR Sync)"]
        ARGO["ArgoCD Controller (Sync-Wave 0 -> 4, Self-Heal)"]
        DEV -->|git push| REPO
        REPO --> GHA
        REPO -.->|Auto-Sync main| ARGO
    end

    subgraph AWS_VPC["2. Hạ tầng AWS Cloud (VPC 10.0.0.0/16 — us-east-1a & us-east-1b)"]
        direction TB
        subgraph PUB["Public Subnets (Tag: kubernetes.io/role/elb = 1)"]
            NLB["AWS Network Load Balancer (Ports 80, 443)"]
            EDGE["Edge EC2 t3.small (NAT iptables + SSH Bastion)"]
            RANCHER["Rancher Server EC2 t3.medium (Web UI :443)"]
        end

        ECR["Amazon ECR (12 Private Repos: IMMUTABLE, scan_on_push)"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24)"]
            subgraph EKS["Amazon EKS v1.35 (4 x t3.medium, IMDSv2 HopLimit=2)"]
                INGRESS["NGINX Ingress Controller + cert-manager (Let's Encrypt)"]
                EBS_CSI["AWS EBS CSI Driver (StorageClass ebs-gp3)"]
                BOUTIQUE_PODS["Namespace boutique: 11 Microservices + redis-cart + HPA/PDB/13 NetPol"]
            end
        end
    end

    USER["Người dùng Internet"] -->|HTTPS sslip.io| NLB
    NLB --> INGRESS
    INGRESS -->|Path /| BOUTIQUE_PODS
    ARGO -->|Deploy Kustomize| BOUTIQUE_PODS
    ECR -.->|Pull Images| BOUTIQUE_PODS
    EBS_CSI -->|Cấp PVC 2Gi gp3 cho redis-cart| BOUTIQUE_PODS
    RANCHER -.->|Cattle Agent| EKS
```

### 2.3. Sơ đồ luồng PLG Observability & AIOps Incident Pipeline

```mermaid
flowchart LR
    PODS["Boutique Pods & EKS Nodes"] -->|Metrics :9100/:8080/:10254| PROM["Prometheus Server"]
    PODS -->|Container stdout/stderr| PROMTAIL["Promtail DaemonSet (4 Nodes)"]
    PROMTAIL --> LOKI["Loki Log Store"]
    PROM & LOKI --> GRAFANA["Grafana Dashboard (boutique-eks-overview)"]
    PROM -->|Đánh giá 4 PrometheusRules| AM["Alertmanager"]
    AM -->|AlertmanagerConfig Webhook| AIOPS["AIOps Guardian (Python 3.12 + RBAC)"]
    AIOPS -->|Đọc Pods/Events/HPA| K8S_API["Kubernetes API Server"]
    AIOPS -->|Prompt chẩn đoán SRE| GEMINI["Gemini API (gemini-3.5-flash-lite + fallback)"]
    AIOPS -->|Push thông báo| TG["Telegram Bot (@dacn_helper_bot)"]
    AIOPS -->|Web Dashboard & Metrics| AI_WEB["https://aiops.<NLB_IP>.sslip.io"]
```

### 2.4. Bảng tổng hợp thành phần & thông số cấu hình

| Lớp | Công cụ / Dịch vụ | Thông số cấu hình | File tham chiếu |
| :--- | :--- | :--- | :--- |
| **Infrastructure as Code (IaC)** | Terraform `v1.16.4` | 5 modules active (`network`, `security`, `edge`, `eks`, `ecr`); Node Group `4` `t3.medium` (`min=2`, `max=5`), IMDSv2 `HopLimit=2`, 12 ECR repos (`boutique-dev/*`). | [main.tf](IAC/infra/envs/dev/main.tf) |
| **GitOps & K8s** | Kustomize, ArgoCD | Kustomize `base` + `overlays/aws-eks`; ArgoCD Sync-Wave `0` → `4`, `ServerSideApply=true`, `ignoreDifferences` trên `/spec/replicas`. | [application.yaml](k8s/99-argocd/application.yaml) |
| **Routing & TLS** | `ingress-nginx`, `cert-manager` | 1 AWS NLB cho `shop.<IP>.sslip.io` & `aiops.<IP>.sslip.io` với `ClusterIssuer/letsencrypt-prod` (HTTP-01), bật `ssl-redirect: "true"`. | [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml) |
| **Persistence** | `aws-ebs-csi-driver` | `StorageClass/ebs-gp3` mặc định, PVC `2Gi` cho `redis-cart` (`Recreate` strategy). | [redis-pvc.yaml](k8s/overlays/aws-eks/redis-pvc.yaml) |
| **Resilience & Zero-Trust** | HPA v2, PDB, NetworkPolicy | HPA cho `frontend` (`2–5`), `checkoutservice` (`2–5`), `productcatalogservice` (`2–5`), `cartservice` (`2–4`), `recommendationservice` (`1–4`); `PDB minAvailable=1`; 13 `NetworkPolicy` (`deny-all` + allowlist gRPC từng service). | [hpa.yaml](k8s/base/04-resilience/hpa.yaml), [network-policies.yaml](k8s/base/04-resilience/network-policies.yaml) |
| **Observability** | `kube-prometheus-stack`, `loki-stack` | Prometheus (`retention: 24h`, `15s`), Grafana LoadBalancer, Loki (`isDefault: false`), Promtail DaemonSet, 7-panel Dashboard, 4 Alert rules. | [monitoring-values.yaml](k8s/addons/monitoring-values.yaml), [boutique-grafana-dashboard.yaml](k8s/addons/boutique-grafana-dashboard.yaml) |
| **AIOps** | `aiops-guardian` (Python 3.12) | ClusterRole read-only; Gemini `gemini-3.5-flash-lite` (fallback + rule engine); Telegram Bot `@dacn_helper_bot`; `aiops-secrets` tạo ngoài Git. | [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml) |
| **CI/CD (IaC & GitOps CI)** | GitHub Actions | Kiểm chuẩn `IAC/` (`terraform fmt/validate`), quét cấu hình `Trivy`, dựng & kiểm chuẩn `k8s/` (`Kustomize + Kubeconform + YAML addons`), và sync/quét CVE 12 image sang ECR + bump tag `[skip ci]` khi bật `sync_ecr=true`. | [ci-cd.yml](.github/workflows/ci-cd.yml) |

---

## 3. Quy trình triển khai & Kiểm chuẩn

### 3.1. Quy trình triển khai chuẩn từ A–Z

1. **Phần 1 — Khởi tạo hạ tầng AWS qua Terraform ([IAC/](IAC)):**
   - Tạo VPC Multi-AZ (`us-east-1a`, `us-east-1b`) với Public/Private Subnets và Edge EC2 NAT/Bastion.
   - Tạo cụm **Amazon EKS `boutique-dev-eks`** (`v1.35`) cùng `4` node `t3.medium` đặt trong Private Subnets, bật `HopLimit = 2` để Pod dùng quyền `LabRole`.
   - Tạo **12 kho Amazon ECR riêng tư** (`boutique-dev/*`, bật `IMMUTABLE` + `scan_on_push`) và **Rancher EC2 Server**.
2. **Phần 2 — Đồng bộ 12 Docker Images lên Amazon ECR:**
   - Kéo **11 image chính thức `v0.10.7`** từ `us-central1-docker.pkg.dev/online-boutique-ci/microservices-demo` cùng `redis:alpine`, gắn thẻ và đẩy toàn bộ sang Amazon ECR.
3. **Phần 3 — Cài đặt thành phần nền EKS, HTTPS & ArgoCD:**
   - Cài **AWS EBS CSI Driver** (tạo ổ cứng `ebs-gp3` cho `redis-cart`), **Metrics Server**, **NGINX Ingress Controller (AWS NLB)**, **cert-manager** (`letsencrypt-prod`) và **ArgoCD**.
   - Cập nhật IP công khai mới của NLB vào tên miền `shop.<IP>.sslip.io` và `aiops.<IP>.sslip.io`, đẩy lên nhánh `main` để ArgoCD triển khai tự động toàn bộ namespace `boutique` theo thứ tự **Sync-Wave `0 → 4`**.
4. **Phần 4 — Cài đặt PLG Observability, AIOps Guardian & Kiểm thử chịu tải:**
   - Cài **Prometheus, Grafana, Loki, Promtail**, nạp Dashboard `boutique-eks-overview`, 4 rule cảnh báo [boutique-alerts.yaml](k8s/addons/boutique-alerts.yaml) và dịch vụ **AIOps Guardian** kết nối Gemini + Telegram.
   - Kết hợp `loadgenerator` sẵn có hoặc `k6` ([load-test-k6.js](scripts/load-test-k6.js)) và Chaos test ([run-resilience-tests.ps1](scripts/run-resilience-tests.ps1)) để kiểm chứng `HPA` tự co giãn và tự phục hồi khi Pod bị xóa.

### 3.2. Kết quả kiểm chuẩn mã nguồn hiện tại

- **Terraform IAC:** `terraform fmt -check` và `terraform validate` trên `IAC/infra/envs/dev` đạt **hợp lệ (Valid)** với cấu trúc mới (đã loại bỏ RDS/S3/Secrets thừa).
- **Kubernetes Manifests:** `kubectl kustomize k8s/base` và `kubectl kustomize k8s/overlays/aws-eks` biên dịch thành công đủ `12` ECR images, `redis-cart-pvc` và Ingress `sslip.io`.
- **Triển khai thực tế trên AWS EKS:** *(Đang chờ chạy lại `terraform apply` trên phiên AWS Learner Lab mới để thu thập ảnh chụp thực tế của `Online Boutique v0.10.7`, `HPA` và `AIOps`)*.
