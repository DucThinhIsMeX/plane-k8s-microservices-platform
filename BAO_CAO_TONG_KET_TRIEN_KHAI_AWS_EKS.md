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

### 2.1. Sơ đồ Microservices, Database-per-Service & Zero-Trust NetworkPolicy

```mermaid
flowchart TB
    USER["Người dùng (HTTPS)"] --> INGRESS["NGINX Ingress + HTTPS Let's Encrypt"]
    INGRESS -->|"HTTP Service :80 -> :8080"| UI["UI (Java Spring Boot)
HPA: 2-5 Pods · PDB min 1"]

    UI -->|"HTTP :80 -> :8080"| ORDERS["Orders (Java Spring Boot)
HPA: 1-4 Pods"]
    UI -->|"HTTP :80 -> :8080"| CHECKOUT["Checkout (Node.js)
HPA: 1-4 Pods"]
    UI -->|"HTTP :80 -> :8080"| CARTS["Carts (Java Spring Boot)
HPA: 1-4 Pods"]
    UI -->|"HTTP :80 -> :8080"| CATALOG["Catalog (Go)
HPA: 2-5 Pods · PDB min 1"]

    CHECKOUT -->|"HTTP /orders :80"| ORDERS

    ORDERS -->|"TCP :5432 (NetPol)"| PG[("PostgreSQL 16.1
PVC 2Gi ebs-gp3")]
    ORDERS -.->|"AMQP :5672 (NetPol)"| RMQ(("RabbitMQ 3
PVC 2Gi ebs-gp3"))
    CHECKOUT -->|"TCP :6379 (NetPol)"| REDIS[("Redis 6.0
Stateful Cache")]
    CARTS -->|"HTTP :8000 (NetPol)"| DDB[("DynamoDB Local 1.25.1
NoSQL")]
    CATALOG -->|"TCP :3306 (NetPol)"| MYSQL[("MySQL 8.0
PVC 2Gi ebs-gp3")]
```

### 2.2. Sơ đồ kiến trúc tổng thể AWS Cloud-Native & GitOps (Thực tế đã triển khai)

```mermaid
flowchart TB
    subgraph GITOPS["1. Quy trình CI/CD DevSecOps & GitOps (GitHub Actions -> ArgoCD)"]
        direction TB
        DEV["Kỹ sư DevOps"] -->|"git push (main)"| REPO["GitHub Repo (IAC/, k8s/)"]
        REPO --> CI1["Stage 1: Terraform
fmt + validate"]
        CI1 --> CI2["Stage 2: Trivy
Misconfig Scan"]
        CI2 --> CI3["Stage 3: Kustomize
+ Kubeconform v1.35"]
        CI3 -->|"sync_ecr=true"| CI4["Stage 4: Sync 10 Images
-> ECR + Trivy CVE"]
        CI4 --> CI5["Stage 5: GitOps Bump
image-patch.yaml skip ci"]
        REPO -.->|"Auto-Sync main"| ARGO["ArgoCD Controller
(Sync-Wave 0 -> 4, Self-Heal)"]
    end

    subgraph AWS_VPC["2. Hạ tầng Thuần AWS Managed (VPC 10.0.0.0/16 — us-east-1a & us-east-1b)"]
        direction TB
        subgraph PUB["Public Subnets (10.0.1.0/24 & 10.0.2.0/24)"]
            NLB["AWS Network Load Balancer
Public IP: 34.198.4.145 (80/443)"]
            NAT["AWS Managed NAT Gateway
EIP: 34.234.125.145"]
        end

        ECR["Amazon ECR (10 Private Repos: retail-dev/*)
IMMUTABLE + scan_on_push"]
        VPCE["AWS S3 VPC Gateway Endpoint
(Pull ECR Image Layers nội bộ)"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24)"]
            EKS_CP["AWS Managed EKS v1.35 Control Plane
(API Server, etcd, Scheduler 24/7)"]
            subgraph EKS_NODES["EKS Managed Node Group (4 x t3.medium, min 2 - max 5, IMDSv2 HopLimit=2)"]
                SYS_ADDONS["Add-ons: EBS CSI (ebs-gp3), Metrics Server
ingress-nginx, cert-manager (letsencrypt-prod)"]
                NS_ARGO["Namespace argocd
ArgoCD Server & Controllers"]
                NS_RETAIL["Namespace retail
12/12 Pods + 3 PVC + 5 HPA + 2 PDB + 11 NetPol"]
                NS_MON["Namespace monitoring
Prometheus, Alertmanager, Grafana, Loki, AIOps Guardian"]
            end
        end
    end

    USER["Người dùng Internet"] -->|"HTTPS shop/aiops.34.198.4.145.sslip.io"| NLB
    NLB --> SYS_ADDONS
    SYS_ADDONS -->|"/ (TLS)"| NS_RETAIL
    SYS_ADDONS -->|"/ (TLS)"| NS_MON
    ARGO -->|"Sync Kustomize overlay"| NS_RETAIL
    EKS_NODES -.->|"Outbound Internet"| NAT
    EKS_NODES -.->|"Pull Images"| ECR
    ECR -.->|"Image Layers"| VPCE
```

### 2.3. Sơ đồ luồng GitOps Sync-Wave (`0 → 4`) trên ArgoCD

```mermaid
flowchart LR
    W0["Wave 0: Hạ tầng Dữ liệu & Bảo mật
Namespace retail, 11 NetworkPolicy
3 PVC (ebs-gp3 2Gi), 5 Datastores"] --> W1["Wave 1: Core Services
catalog (Go), carts (Java)
orders (Java)"]
    W1 --> W2["Wave 2: Xử lý Thanh toán
checkout (Node.js)"]
    W2 --> W3["Wave 3: Giao diện Web
ui (Java Spring Boot)"]
    W3 --> W4["Wave 4: Cổng vào & Chịu tải
Ingress + TLS Cert, 5 HPA
2 PDB (ui, catalog)"]
```

### 2.4. Sơ đồ luồng PLG Observability & AIOps Incident Pipeline

```mermaid
flowchart LR
    PODS["5 Retail Apps (:8080/actuator/prometheus, /metrics)
& 4 EKS Nodes"] -->|"Scrape 15s (8/8 UP)"| PROM["Prometheus Server
(3 ServiceMonitors)"]
    PODS -->|"Container Logs"| PROMTAIL["Promtail DaemonSet
(4 Nodes)"]
    PROMTAIL --> LOKI["Loki Log Store
(ready)"]
    PROM & LOKI --> GRAFANA["Grafana LoadBalancer
(Dashboard retail-eks-overview)"]
    PROM -->|"Đánh giá 4 PrometheusRules"| AM["Alertmanager
(retail-aiops-routing)"]
    AM -->|"POST /webhook/alertmanager"| AIOPS["AIOps Guardian
(Python 3.12 + ClusterRole)"]
    AIOPS -->|"Đọc Pods/Events/HPA"| K8S_API["Kubernetes API Server"]
    AIOPS -->|"Prompt chẩn đoán SRE"| GEMINI["Gemini API
(gemini-3.5-flash-lite + fallback)"]
    AIOPS -->|"Push cảnh báo sự cố"| TG["Telegram Bot
(@dacn_helper_bot)"]
    AIOPS -->|"HTTPS Dashboard & Metrics"| AI_WEB["https://aiops.34.198.4.145.sslip.io"]
```

### 2.5. Bảng tổng hợp thành phần & thông số cấu hình

| Lớp | Công cụ / Dịch vụ | Thông số cấu hình thực tế | File tham chiếu |
| :--- | :--- | :--- | :--- |
| **Infrastructure as Code (IaC)** | Terraform `v1.16.4` | 3 modules AWS Managed (`network` VPC `vpc-0da59e3802599ed6e` kèm AWS NAT Gateway `34.234.125.145`, `eks` `4` `t3.medium` IMDSv2 `HopLimit=2`, `ecr` 10 repos `retail-dev/*`); không dùng EC2 tự quản trị. | [main.tf](IAC/infra/envs/dev/main.tf) |
| **GitOps & K8s** | Kustomize, ArgoCD | Kustomize `base` + `overlays/aws-eks`; ArgoCD Sync-Wave `0` → `4`, `ServerSideApply=true`, `ignoreDifferences` trên `/spec/replicas`; trạng thái `retail-store`: `Synced \| Healthy`. | [application.yaml](k8s/99-argocd/application.yaml) |
| **Routing & TLS** | `ingress-nginx`, `cert-manager` | 1 AWS NLB (`34.198.4.145`) cho `shop.34.198.4.145.sslip.io` & `aiops.34.198.4.145.sslip.io` với `ClusterIssuer/letsencrypt-prod` (HTTP-01), `retail-tls-cert` & `aiops-tls-cert` đều `READY = True`, `ssl-redirect: "true"`. | [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml) |
| **Persistence** | `aws-ebs-csi-driver` | `StorageClass/ebs-gp3` mặc định, 3 PVC `2Gi` (`Bound`) cho `catalog-mysql`, `orders-postgresql`, `orders-rabbitmq`. | [datastore-pvcs.yaml](k8s/overlays/aws-eks/datastore-pvcs.yaml) |
| **Resilience & Zero-Trust** | HPA v2, PDB, NetworkPolicy | 5 HPA (`ui` `2–5`, `catalog` `2–5`, `carts` `1–4`, `orders` `1–4`, `checkout` `1–4`), 2 PDB (`ui`, `catalog`), 11 `NetworkPolicy` cô lập từng Database-per-Service. | [hpa.yaml](k8s/base/04-resilience/hpa.yaml), [network-policies.yaml](k8s/base/04-resilience/network-policies.yaml) |
| **Observability** | `kube-prometheus-stack`, `loki-stack` | Prometheus + 3 `ServiceMonitor` (`8/8` targets `UP`), Grafana LoadBalancer (`retail-eks-overview`), Loki (`ready`), Promtail (`4` nodes), 4 Alert rules. | [retail-servicemonitors.yaml](k8s/addons/retail-servicemonitors.yaml), [retail-grafana-dashboard.yaml](k8s/addons/retail-grafana-dashboard.yaml) |
| **AIOps** | `aiops-guardian` (Python 3.12) | ClusterRole read-only; Gemini `gemini-3.5-flash-lite` (fallback + rule engine); Telegram Bot `@dacn_helper_bot`; `aiops-secrets` tạo ngoài Git. | [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml) |
| **CI/CD (DevSecOps & GitOps)** | GitHub Actions | 5 Stages: (1) `Terraform fmt/validate`, (2) `Trivy` quét misconfig `IAC/` & `k8s/`, (3) `Kustomize + Kubeconform v1.35.0 + YAML addons`, (4) `Sync & Trivy CVE` 10 image sang ECR (khi `sync_ecr=true`), (5) `GitOps tag bump [skip ci]`. | [ci-cd.yml](.github/workflows/ci-cd.yml) |

---

## 3. Quy trình thực hiện & Kết quả

### 3.1. Quy trình triển khai từng phần

1. **Phần 1 — Khởi tạo hạ tầng AWS Managed bằng Terraform ([IAC/](IAC)):**
   - Thực thi `terraform init`, `terraform plan`, `terraform apply` để tạo VPC Multi-AZ (`us-east-1a`, `us-east-1b`) gồm 2 Public Subnets, 2 Private Subnets, **AWS Managed NAT Gateway** (kèm Elastic IP) và S3 Gateway Endpoint.
   - Khởi tạo cụm **Amazon EKS `retail-dev-eks`** (`v1.35`) với `4` worker nodes `t3.medium` đặt trong Private Subnets (cấu hình IMDSv2 `HopLimit = 2`) và **10 kho Amazon ECR riêng tư** (`retail-dev/*`, bật `IMMUTABLE` và `scan_on_push`).
2. **Phần 2 — Đồng bộ 10 Container Images lên Amazon ECR:**
   - Đăng nhập ECR từ CLI, kéo `5` microservice images chính chủ `v1.6.3` (`ui`, `catalog`, `carts`, `orders`, `checkout`) cùng `5` datastore/broker images (`mysql:8.0`, `aws-dynamodb-local:1.25.1`, `postgres:16.1`, `rabbitmq:3-management`, `redis:6.0-alpine`), gắn tag và đẩy lên 10 kho Amazon ECR nội bộ.
3. **Phần 3 — Cài đặt thành phần nền EKS, HTTPS & ArgoCD GitOps (qua Helm & `kubectl`):**
   - Cài đặt **AWS EBS CSI Driver** (tạo `StorageClass/ebs-gp3` mặc định), **Metrics Server**, **NGINX Ingress Controller** (tạo AWS NLB công khai `34.198.4.145`), **cert-manager** (cấu hình `ClusterIssuer/letsencrypt-prod`) và **ArgoCD**.
   - Cập nhật địa chỉ IPv4 công khai của AWS NLB vào domain động `shop.<IP>.sslip.io` và `aiops.<IP>.sslip.io` trên Git, áp dụng ArgoCD Application ([application.yaml](k8s/99-argocd/application.yaml)) để triển khai namespace `retail` theo thứ tự **Sync-Wave `0 → 4`**.
4. **Phần 4 — Cài đặt PLG Observability, AIOps Guardian & Kiểm chứng vận hành:**
   - Cài đặt **Prometheus Stack + Grafana + Loki + Promtail** (qua Helm/manifest), áp dụng `3` `ServiceMonitor` (thu thập metrics cho 5 Retail apps và AIOps), dashboard `retail-eks-overview`, `4` Prometheus alert rules và cấu hình `AlertmanagerConfig` trỏ về webhook của AIOps.
   - Tạo Kubernetes Secret `aiops-secrets` chứa API key ngoài Git, triển khai **AIOps Guardian** và Ingress HTTPS; kiểm chứng trực tiếp các endpoint HTTPS, trạng thái ArgoCD, Prometheus targets, Grafana và luồng cảnh báo Gemini AI + Telegram.

### 3.2. Kết quả kiểm chuẩn & triển khai thực tế trên AWS EKS

- **Kiểm chuẩn tĩnh & CI Pipeline:** `terraform fmt -check` và `terraform validate` trên `IAC/infra/envs/dev` hợp lệ; `kubectl kustomize` biên dịch chuẩn xác cho `k8s/base` và `k8s/overlays/aws-eks`; GitHub Actions CI (`ci-cd.yml`) vượt qua đầy đủ các bước kiểm chuẩn hạ tầng & manifest.
- **Hạ tầng AWS Cloud (`terraform apply`):** Khởi tạo thành công `40` tài nguyên AWS Managed (`VPC`, `AWS Managed NAT Gateway` IP `34.234.125.145`, `Amazon EKS v1.35` với 4 nodes `Ready`, và `10` Amazon ECR repos đã đồng bộ đủ `10/10` images).
- **Ứng dụng Retail Store (`retail` namespace):** ArgoCD hiển thị `retail-store` trạng thái **`Synced | Healthy`**; toàn bộ **`12/12` Pods Running (`0` restarts)** (`ui x2`, `catalog x2`, `carts`, `orders`, `checkout` và `5` datastores `catalog-mysql-0`, `carts-dynamodb`, `orders-postgresql-0`, `orders-rabbitmq-0`, `checkout-redis`); `3/3` EBS `2Gi gp3` PVC trạng thái `Bound`; `5` HPA, `2` PDB và `11` Zero-Trust NetworkPolicy hoạt động đúng cấu hình.
- **Ingress & HTTPS Let's Encrypt:** `retail-tls-cert` và `aiops-tls-cert` đều đạt `READY = True`; truy cập thực tế qua `https://shop.34.198.4.145.sslip.io/home`, `/catalog`, `/cart`, `/actuator/health` và `https://aiops.34.198.4.145.sslip.io` đều trả về **`HTTP 200`** (HTTP tự động chuyển hướng HTTPS `308`).
- **Observability (PLG) & AIOps Guardian:** Prometheus thu thập thành công **`8/8` targets (`UP`)** cho toàn bộ 5 app microservices và AIOps; `Loki` trạng thái `ready`; `Grafana` (`HTTP 200`) kết nối đủ 3 datasources (`Prometheus`, `Loki`, `Alertmanager`) và hiển thị dashboard `retail-eks-overview`; gửi webhook cảnh báo thử nghiệm tới AIOps Guardian kích hoạt thành công **`Gemini AI (gemini-3.5-flash-lite)`** phân tích nguyên nhân gốc rễ và đẩy thông báo về **Telegram Bot** (`[aiops] Telegram alert sent`).
