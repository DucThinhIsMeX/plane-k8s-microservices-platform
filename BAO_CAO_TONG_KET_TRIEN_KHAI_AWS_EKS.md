# BÁO CÁO KIẾN TRÚC & KẾ HOẠCH TRIỂN KHAI NỀN TẢNG MICROSERVICES TRÊN KUBERNETES & AWS CLOUD

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Link ứng dụng gốc (AWS Retail Store Sample App):** https://github.com/aws-containers/retail-store-sample-app *(v1.6.3)*  
> **Link kho lưu trữ đồ án (GitOps & IaC):** https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform *(nhánh lưu cũ: `archive/plane`, `archive/online-boutique`)*  
> **Môi trường Cloud:** Amazon Web Services — Region `us-east-1` (AWS Academy Learner Lab)

---

## 1. Tóm tắt tổng quan (Executive Summary)

- **Mục tiêu:** Xây dựng nền tảng triển khai và vận hành kiến trúc microservices tách bạch chuẩn **Database-per-Service** trên **Amazon EKS**, sử dụng ứng dụng thực nghiệm chính chủ AWS Containers **Retail Store Sample App (`v1.6.3`)** gồm **5 microservices đa ngôn ngữ** (**Java, Go, Node.js**) gắn **5 datastore/broker độc lập** (**MySQL, DynamoDB, PostgreSQL, Redis, RabbitMQ**).
- **Phạm vi công việc:** Thiết kế mạng Multi-AZ VPC kết hợp **AWS Managed NAT Gateway** (loại bỏ hoàn toàn các máy chủ EC2 tự quản trị như Bastion/NAT/Rancher), cụm **Amazon EKS (`v1.35`)**, **10 kho Amazon ECR**, **AWS EBS CSI (`ebs-gp3`)**, **NGINX Ingress (AWS NLB)**, **cert-manager (HTTPS Let's Encrypt)**, **ArgoCD GitOps**, **11 Zero-Trust NetworkPolicy**, **HPA/PDB**, giám sát **PLG (Prometheus + ServiceMonitors + Loki + Grafana)** và **AIOps Guardian (Gemini AI + Telegram)**.
- **Kết quả đạt được:** Đã triển khai và kiểm chứng trực tiếp hệ thống hoàn chỉnh trên AWS EKS (`us-east-1`): `40` tài nguyên hạ tầng AWS Managed hoạt động ổn định, `10` images đồng bộ trên Amazon ECR, ArgoCD trạng thái `Synced | Healthy`, `12/12` Pods ứng dụng & datastore `Running` (`0` restarts), chứng chỉ HTTPS Let's Encrypt hợp lệ cho cả `shop` và `aiops`, hệ thống PLG thu thập đủ `8/8` targets, cùng AIOps Guardian tích hợp Gemini AI & Telegram Bot.

---

## 2. Kiến trúc & Môi trường triển khai

### 2.1. Sơ đồ Microservices & Mô hình Database-per-Service

```mermaid
flowchart TB
    USER["Người dùng (HTTPS)"] --> INGRESS["NGINX Ingress + HTTPS Let's Encrypt"]
    INGRESS --> UI["UI (Java Spring Boot · :8080)"]

    UI -->|HTTP| ORDERS["Orders (Java Spring Boot · :8080)"]
    UI -->|HTTP| CHECKOUT["Checkout (Node.js · :8080)"]
    UI -->|HTTP| CARTS["Carts (Java Spring Boot · :8080)"]
    UI -->|HTTP| CATALOG["Catalog (Go · :8080)"]

    CHECKOUT -->|HTTP /orders| ORDERS

    ORDERS --> PG[("PostgreSQL 16 + EBS 2Gi")]
    ORDERS -.->|Async Event| RMQ(("RabbitMQ + EBS 2Gi"))
    CHECKOUT --> REDIS[("Redis 6")]
    CARTS --> DDB[("DynamoDB Local")]
    CATALOG --> MYSQL[("MySQL 8.0 + EBS 2Gi")]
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
            NAT["AWS Managed NAT Gateway + Elastic IP"]
        end

        ECR["Amazon ECR (10 Private Repos: IMMUTABLE, scan_on_push)"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24)"]
            subgraph EKS["Amazon EKS v1.35 (4 x t3.medium, IMDSv2 HopLimit=2)"]
                INGRESS["NGINX Ingress Controller + cert-manager (Let's Encrypt)"]
                EBS_CSI["AWS EBS CSI Driver (StorageClass ebs-gp3)"]
                RETAIL_PODS["Namespace retail: 5 App Microservices + 5 Datastores + HPA/PDB/11 NetPol"]
            end
        end
    end

    USER["Người dùng Internet"] -->|HTTPS sslip.io| NLB
    NLB --> INGRESS
    INGRESS -->|Path /| RETAIL_PODS
    ARGO -->|Deploy Kustomize| RETAIL_PODS
    RETAIL_PODS -.->|Outbound qua NAT GW| NAT
    ECR -.->|Pull Images| RETAIL_PODS
    EBS_CSI -->|Cấp 3 PVC 2Gi gp3| RETAIL_PODS
```

### 2.3. Sơ đồ luồng PLG Observability & AIOps Incident Pipeline

```mermaid
flowchart LR
    PODS["Retail Pods (/actuator/prometheus, /metrics) & Nodes"] -->|Scrape 15s| PROM["Prometheus Server"]
    PODS -->|Container stdout/stderr| PROMTAIL["Promtail DaemonSet (4 Nodes)"]
    PROMTAIL --> LOKI["Loki Log Store"]
    PROM & LOKI --> GRAFANA["Grafana Dashboard (retail-eks-overview)"]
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
| **Infrastructure as Code (IaC)** | Terraform `v1.16.4` | 3 modules AWS Managed (`network` kèm AWS NAT Gateway, `eks` `4` `t3.medium` IMDSv2 `HopLimit=2`, `ecr` 10 repos `retail-dev/*`); không dùng EC2 tự quản trị. | [main.tf](IAC/infra/envs/dev/main.tf) |
| **GitOps & K8s** | Kustomize, ArgoCD | Kustomize `base` + `overlays/aws-eks`; ArgoCD Sync-Wave `0` → `4`, `ServerSideApply=true`, `ignoreDifferences` trên `/spec/replicas`. | [application.yaml](k8s/99-argocd/application.yaml) |
| **Routing & TLS** | `ingress-nginx`, `cert-manager` | 1 AWS NLB cho `shop.<IP>.sslip.io` & `aiops.<IP>.sslip.io` với `ClusterIssuer/letsencrypt-prod` (HTTP-01), bật `ssl-redirect: "true"`. | [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml) |
| **Persistence** | `aws-ebs-csi-driver` | `StorageClass/ebs-gp3` mặc định, 3 PVC `2Gi` cho `catalog-mysql`, `orders-postgresql`, `orders-rabbitmq`. | [datastore-pvcs.yaml](k8s/overlays/aws-eks/datastore-pvcs.yaml) |
| **Resilience & Zero-Trust** | HPA v2, PDB, NetworkPolicy | 5 HPA (`ui` `2–5`, `catalog` `2–5`, `carts` `1–4`, `orders` `1–4`, `checkout` `1–4`), 2 PDB (`ui`, `catalog`), 11 `NetworkPolicy` cô lập từng Database-per-Service. | [hpa.yaml](k8s/base/04-resilience/hpa.yaml), [network-policies.yaml](k8s/base/04-resilience/network-policies.yaml) |
| **Observability** | `kube-prometheus-stack`, `loki-stack` | Prometheus + 2 `ServiceMonitor` thu thập `/actuator/prometheus` và `/metrics` của 5 apps, Grafana LoadBalancer, Loki (`isDefault: false`), Promtail, 4 Alert rules. | [retail-servicemonitors.yaml](k8s/addons/retail-servicemonitors.yaml), [retail-grafana-dashboard.yaml](k8s/addons/retail-grafana-dashboard.yaml) |
| **AIOps** | `aiops-guardian` (Python 3.12) | ClusterRole read-only; Gemini `gemini-3.5-flash-lite` (fallback + rule engine); Telegram Bot `@dacn_helper_bot`; `aiops-secrets` tạo ngoài Git. | [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml) |
| **CI/CD (IaC & GitOps CI)** | GitHub Actions | Kiểm chuẩn `IAC/` (`terraform fmt/validate`), quét cấu hình `Trivy`, dựng & kiểm chuẩn `k8s/` (`Kustomize + Kubeconform + YAML addons`), và sync/quét CVE 10 image sang ECR + bump tag `[skip ci]` khi bật `sync_ecr=true`. | [ci-cd.yml](.github/workflows/ci-cd.yml) |

---

## 3. Quy trình thực hiện & Kết quả

### 3.1. Quy trình triển khai từng phần

1. **Phần 1 — Khởi tạo hạ tầng AWS Managed bằng Terraform ([IAC/](IAC)):**
   - Thực thi `terraform init`, `terraform plan`, `terraform apply` để tạo VPC Multi-AZ (`us-east-1a`, `us-east-1b`) gồm 2 Public Subnets, 2 Private Subnets, **AWS Managed NAT Gateway** (kèm Elastic IP) và S3 Gateway Endpoint.
   - Khởi tạo cụm **Amazon EKS `retail-dev-eks`** (`v1.35`) với `4` worker nodes `t3.medium` đặt trong Private Subnets (cấu hình IMDSv2 `HopLimit = 2`) và **10 kho Amazon ECR riêng tư** (`retail-dev/*`, bật `IMMUTABLE` và `scan_on_push`).
2. **Phần 2 — Đồng bộ 10 Container Images lên Amazon ECR:**
   - Đăng nhập ECR từ CLI, kéo `5` microservice images chính chủ `v1.6.3` (`ui`, `catalog`, `carts`, `orders`, `checkout`) cùng `5` datastore/broker images (`mysql:8.0`, `amazon/dynamodb-local:2.0.0`, `postgres:16.1`, `rabbitmq:3-management`, `redis:6-alpine`), gắn tag và đẩy lên 10 kho Amazon ECR nội bộ.
3. **Phần 3 — Cài đặt thành phần nền EKS, HTTPS & ArgoCD GitOps:**
   - Cài đặt **AWS EBS CSI Driver** (tạo `StorageClass/ebs-gp3` mặc định), **Metrics Server**, **NGINX Ingress Controller** (tạo AWS NLB công khai), **cert-manager** (cấu hình `ClusterIssuer/letsencrypt-prod`) và **ArgoCD**.
   - Cập nhật địa chỉ IPv4 công khai của AWS NLB vào domain động `shop.<IP>.sslip.io` và `aiops.<IP>.sslip.io` trên Git, áp dụng ArgoCD Application ([application.yaml](k8s/99-argocd/application.yaml)) để triển khai namespace `retail` theo thứ tự **Sync-Wave `0 → 4`**.
4. **Phần 4 — Cài đặt PLG Observability, AIOps Guardian & Kiểm chứng vận hành:**
   - Cài đặt **Prometheus Stack + Grafana + Loki + Promtail**, áp dụng `2` `ServiceMonitor`, dashboard `retail-eks-overview`, `4` Prometheus alert rules và cấu hình `AlertmanagerConfig` trỏ về webhook của AIOps.
   - Tạo Kubernetes Secret `aiops-secrets` chứa API key ngoài Git, triển khai **AIOps Guardian** và Ingress HTTPS. Kiểm thử hoạt động co giãn `HPA` và khả năng tự phục hồi pod của Kubernetes.

### 3.2. Kết quả kiểm chuẩn & triển khai thực tế trên AWS EKS

- **Kiểm chuẩn tĩnh & CI Pipeline:** `terraform fmt -check` và `terraform validate` trên `IAC/infra/envs/dev` hợp lệ; `kubectl kustomize` biên dịch chuẩn xác cho `k8s/base` và `k8s/overlays/aws-eks`; GitHub Actions CI (`ci-cd.yml`) vượt qua đầy đủ các bước kiểm chuẩn hạ tầng & manifest.
- **Hạ tầng AWS Cloud (`terraform apply`):** Khởi tạo thành công `40` tài nguyên AWS Managed (`VPC`, `AWS Managed NAT Gateway` IP `34.234.125.145`, `Amazon EKS v1.35` với 4 nodes `Ready`, và `10` Amazon ECR repos đã đồng bộ đủ `10/10` images).
- **Ứng dụng Retail Store (`retail` namespace):** ArgoCD hiển thị `retail-store` trạng thái **`Synced | Healthy`**; toàn bộ **`12/12` Pods Running (`0` restarts)** (`ui x2`, `catalog x2`, `carts`, `orders`, `checkout` và `5` datastores `catalog-mysql-0`, `carts-dynamodb`, `orders-postgresql-0`, `orders-rabbitmq-0`, `checkout-redis`); `3/3` EBS `2Gi gp3` PVC trạng thái `Bound`; `5` HPA, `2` PDB và `11` Zero-Trust NetworkPolicy hoạt động đúng cấu hình.
- **Ingress & HTTPS Let's Encrypt:** `retail-tls-cert` và `aiops-tls-cert` đều đạt `READY = True`; truy cập thực tế qua `https://shop.34.198.4.145.sslip.io/home`, `/catalog`, `/cart`, `/actuator/health` và `https://aiops.34.198.4.145.sslip.io` đều trả về **`HTTP 200`** (HTTP tự động chuyển hướng HTTPS `308`).
- **Observability (PLG) & AIOps Guardian:** Prometheus thu thập thành công **`8/8` targets (`UP`)** cho toàn bộ 5 app microservices và AIOps; `Loki` trạng thái `ready`; `Grafana` (`HTTP 200`) kết nối đủ 3 datasources (`Prometheus`, `Loki`, `Alertmanager`) và hiển thị dashboard `retail-eks-overview`; gửi webhook cảnh báo thử nghiệm tới AIOps Guardian kích hoạt thành công **`Gemini AI (gemini-3.5-flash-lite)`** phân tích nguyên nhân gốc rễ và đẩy thông báo về **Telegram Bot** (`[aiops] Telegram alert sent`).
