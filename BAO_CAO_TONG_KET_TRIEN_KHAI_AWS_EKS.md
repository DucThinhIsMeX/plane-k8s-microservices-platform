# BÁO CÁO KIẾN TRÚC & TRIỂN KHAI NỀN TẢNG MICROSERVICES TRÊN KUBERNETES & AWS CLOUD

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Link ứng dụng gốc (AWS Retail Store Sample App):** https://github.com/aws-containers/retail-store-sample-app *(v1.6.3)*  
> **Link kho lưu trữ đồ án (GitOps & IaC):** https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform *(nhánh lưu cũ: `archive/plane`, `archive/online-boutique`)*  
> **Môi trường Cloud:** Amazon Web Services

---

## 1. Tóm tắt tổng quan (Executive Summary)

- **Mục tiêu:** Xây dựng nền tảng triển khai và vận hành kiến trúc microservices tách bạch chuẩn **Database-per-Service** trên **Amazon EKS**, sử dụng ứng dụng thực nghiệm chính chủ AWS Containers **Retail Store Sample App (`v1.6.3`)** gồm **5 microservices đa ngôn ngữ** (**Java, Go, Node.js**) gắn **5 datastore/broker độc lập** (**MySQL, DynamoDB, PostgreSQL, Redis, RabbitMQ**).
- **Phạm vi công việc:** Thiết kế mạng Multi-AZ VPC kết hợp **AWS Managed NAT Gateway** (loại bỏ hoàn toàn các máy chủ EC2 tự quản trị như Bastion/NAT/Rancher), cụm **Amazon EKS (`v1.35`)**, **10 kho Amazon ECR**, **AWS EBS CSI (`ebs-gp3`)**, cân bằng tải 2 tầng **AWS NLB + NGINX Ingress**, **cert-manager (HTTPS Let's Encrypt)**, **ArgoCD GitOps**, **11 Zero-Trust NetworkPolicy**, **HPA/PDB**, giám sát **PLG (Prometheus + ServiceMonitors + Loki + Grafana)** và **AIOps Guardian (Gemini AI + Telegram)**.
- **Kết quả đạt được:** Đã triển khai và kiểm chứng trực tiếp toàn bộ hệ thống trên AWS EKS (`us-east-1`): `40` tài nguyên AWS Managed hoạt động ổn định, `10` images đồng bộ trên Amazon ECR, ArgoCD trạng thái `Synced | Healthy`, `12/12` Pods ứng dụng & datastore `Running` (`0` restarts), chứng chỉ HTTPS Let's Encrypt hợp lệ cho `shop` và `aiops`, Prometheus thu thập đủ `8/8` targets `UP`, cùng AIOps Guardian tích hợp Gemini AI & Telegram Bot.

---

## 2. Kiến trúc tổng quan & Chi tiết từng phần

### 2.1. Sơ đồ kiến trúc tổng quan toàn hệ thống (Master Architecture)

Sơ đồ dưới đây mô tả toàn cảnh bức tranh kiến trúc từ quy trình **CI/CD & GitOps**, **Hạ tầng AWS Managed Multi-AZ**, các phân hệ bên trong **Amazon EKS (`v1.35`)**, đến luồng truy cập của **Người dùng Internet** và các **Dịch vụ bên ngoài**:

```mermaid
flowchart TB
    USER["Người dùng Internet
HTTPS shop/aiops.34.198.4.145.sslip.io"]

    subgraph EXT["Dịch vụ bên ngoài & Giám sát thông minh"]
        LE["Let's Encrypt ACME CA
Cấp chứng chỉ TLS HTTP-01"]
        GEMINI["Google Gemini API
gemini-3.5-flash-lite"]
        TG["Telegram Bot API
@dacn_helper_bot"]
    end

    subgraph DEVOPS["1. DevSecOps CI & GitOps Control"]
        DEV["Kỹ sư DevOps"] -->|"git push (main)"| GH["GitHub Repository
IAC/, k8s/, .github/"]
        GH --> GHA["GitHub Actions CI (5 Stages)
Terraform · Trivy · Kustomize · Kubeconform · ECR Sync"]
    end

    subgraph AWS_CLOUD["2. Hạ tầng Thuần AWS Managed (VPC vpc-0da59e3802599ed6e · 10.0.0.0/16 · us-east-1a & 1b)"]
        direction TB

        subgraph PUB["Public Subnets (10.0.1.0/24 & 10.0.2.0/24)"]
            NLB["AWS Network Load Balancer (L4)
Public IP: 34.198.4.145 (Ports 80, 443)"]
            NAT["AWS Managed NAT Gateway
EIP: 34.234.125.145"]
        end

        ECR["Amazon ECR (10 Private Repos: retail-dev/*)
IMMUTABLE + scan_on_push"]
        VPCE["S3 VPC Gateway Endpoint
Pull Image Layers nội bộ"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24) — Amazon EKS v1.35"]
            EKS_CP["AWS Managed EKS Control Plane
(API Server, etcd, Scheduler 24/7)"]

            subgraph NODES["EKS Managed Node Group (4 x t3.medium · min 2 - max 5 · IMDSv2 HopLimit=2)"]
                ING["Namespace ingress-nginx & cert-manager
2 NGINX Pods (2 AZ) + Let's Encrypt Issuer"]
                ARGO["Namespace argocd
ArgoCD Controller (Sync-Wave 0 -> 4)"]
                CSI["EBS CSI Driver & Metrics Server
StorageClass ebs-gp3 + HPA Metrics"]
                RETAIL["Namespace retail
5 Microservices + 5 Datastores + 3 PVC + 5 HPA + 2 PDB + 11 NetPol"]
                MON["Namespace monitoring (PLG + AIOps)
Prometheus · Alertmanager · Grafana · Loki · Promtail · AIOps Guardian"]
            end
        end
    end

    USER -->|"HTTPS (:443)"| NLB
    NLB -->|"Cross-Zone TCP -> NodePort"| ING
    ING -->|"L7 TLS Termination -> :80"| RETAIL
    ING -->|"L7 TLS Termination -> :8000"| MON
    GH -.->|"Auto-Sync main"| ARGO
    ARGO -->|"Triển khai & Self-Heal"| RETAIL
    GHA -.->|"Sync 10 Images (sync_ecr=true)"| ECR
    NODES -.->|"Pull Images"| ECR
    ECR -.->|"Layers qua Backbone AWS"| VPCE
    CSI -->|"Cấp 3 PVC 2Gi gp3 & Metrics"| RETAIL
    NODES -.->|"Outbound Internet"| NAT
    ING <-->|"ACME HTTP-01"| LE
    MON -->|"Phân tích sự cố SRE"| GEMINI
    MON -->|"Gửi cảnh báo sự cố"| TG
```

---

### 2.2. Phần 1 — Hạ tầng Mạng & AWS Managed Cloud (`VPC, NAT Gateway, EKS, ECR`)

#### Sơ đồ chi tiết hạ tầng AWS Managed

```mermaid
flowchart TB
    IGW["Internet Gateway (IGW)"]
    S3["Amazon S3 (ECR Image Layers)"]

    subgraph VPC["VPC 10.0.0.0/16 (us-east-1)"]
        subgraph AZ1["Availability Zone us-east-1a"]
            PUB1["Public Subnet A (10.0.1.0/24)
AWS NLB + NAT Gateway (34.234.125.145)"]
            PRIV1["Private Subnet A (10.0.11.0/24)
2 x EKS Nodes t3.medium (EKS v1.35)"]
        end

        subgraph AZ2["Availability Zone us-east-1b"]
            PUB2["Public Subnet B (10.0.2.0/24)
AWS NLB Cross-Zone Endpoint"]
            PRIV2["Private Subnet B (10.0.12.0/24)
2 x EKS Nodes t3.medium (EKS v1.35)"]
        end

        VPCE["S3 VPC Gateway Endpoint
Route thẳng từ Private Route Table"]
    end

    ECR["Amazon ECR (10 Private Repos)
retail-dev/ui, catalog, carts, orders, checkout
+ 5 datastore images (:1.6.3)"]

    IGW <--> PUB1
    IGW <--> PUB2
    PRIV1 & PRIV2 -->|"0.0.0.0/0 Outbound"| PUB1
    PRIV1 & PRIV2 -->|"S3 Prefix List"| VPCE
    VPCE --> S3
    PRIV1 & PRIV2 -.->|"Pull Images qua IAM Node Role"| ECR
```

#### Cấu hình chi tiết Hạ tầng (`IAC/`)

| Thành phần | Tài nguyên AWS / Module | Thông số cấu hình | Mục đích thiết kế | Tham chiếu |
| :--- | :--- | :--- | :--- | :--- |
| **Mạng Multi-AZ** | Module `network` (`vpc-0da59e3802599ed6e`) | VPC `10.0.0.0/16`, `2` Public Subnets (`10.0.1.0/24`, `10.0.2.0/24`), `2` Private Subnets (`10.0.11.0/24`, `10.0.12.0/24`). | Phân tách vùng biên công khai và vùng tính toán nội bộ trên `us-east-1a` & `us-east-1b`. | [main.tf](IAC/infra/modules/network/main.tf) |
| **NAT & Định tuyến nội bộ** | `aws_nat_gateway`, `aws_vpc_endpoint` | **AWS Managed NAT Gateway** (`EIP: 34.234.125.145`) + **S3 VPC Gateway Endpoint**. | Thay thế hoàn toàn EC2 NAT/Bastion tự quản trị; pull image layer từ S3 nội bộ không qua NAT. | [main.tf](IAC/infra/modules/network/main.tf) |
| **Cụm Kubernetes** | Module `eks` (`retail-dev-eks`) | **Amazon EKS `v1.35`**, Managed Node Group `4 x t3.medium` (`min = 2`, `max = 5`, `ON_DEMAND`), đặt hoàn toàn trong Private Subnets. | AWS quản lý 24/7 Control Plane (`kube-apiserver`, `etcd`); loại bỏ hoàn toàn EC2 Rancher Server. | [main.tf](IAC/infra/modules/eks/main.tf) |
| **Bảo mật Node IAM** | `terraform_data.eks_nodes_imdsv2` | Bật EC2 IMDSv2 với `http_put_response_hop_limit = 2`, gắn IAM Node Role. | Cho phép Pod bên trong container sử dụng quyền IAM của Node (pull ECR, tạo EBS) không cần Access Key tĩnh. | [main.tf](IAC/infra/modules/eks/main.tf) |
| **Container Registry** | Module `ecr` (`retail-dev/*`) | `10` Private Repositories (`image_tag_mutability = IMMUTABLE`, `scan_on_push = true`, AES256, giữ `10` images gần nhất). | Cô lập toàn bộ image ứng dụng và datastore khỏi phụ thuộc mạng ngoài; chống ghi đè tag. | [main.tf](IAC/infra/envs/dev/main.tf) |

---

### 2.3. Phần 2 — Cân bằng tải 2 tầng, Routing & Bảo mật HTTPS

#### Sơ đồ chi tiết luồng Cân bằng tải & Cấp chứng chỉ TLS

```mermaid
flowchart LR
    CLIENT["Trình duyệt / Client
HTTPS :443 (HTTP :80 -> 308)"] -->|"DNS *.sslip.io -> 34.198.4.145"| NLB["Tầng 1: AWS NLB (Layer 4)
Public Subnets · Cross-Zone LB"]

    NLB -->|"TCP NodePort 31755/32576
Health Check 4 Worker Nodes"| KP["kube-proxy trên Worker Nodes
(Private Subnets us-east-1a & 1b)"]

    KP -->|"Phân phối tới 2 Pod NGINX"| NGINX1["ingress-nginx Pod #1
(10.0.11.150 · us-east-1a)"]
    KP -->|"Phân phối tới 2 Pod NGINX"| NGINX2["ingress-nginx Pod #2
(10.0.12.72 · us-east-1b)"]

    NGINX1 & NGINX2 -->|"Tầng 2 (L7): TLS Termination
ssl-redirect: true"| ROUTES{"Host-based Routing"}

    ROUTES -->|"shop.34.198.4.145.sslip.io"| SVC_UI["Service ui :80
(Namespace retail)"]
    ROUTES -->|"aiops.34.198.4.145.sslip.io"| SVC_AI["Service aiops-guardian :8000
(Namespace monitoring)"]
    ROUTES -->|"/.well-known/acme-challenge/*"| CM["cert-manager (HTTP-01)
ClusterIssuer letsencrypt-prod"]
```

#### Cấu hình chi tiết Cân bằng tải & TLS (`k8s/addons/`, `k8s/overlays/aws-eks/`)

- **Mô hình cân bằng tải 2 tầng (Two-Tier L4 + L7):**
  - **Tầng 1 — AWS NLB (Layer 4):** Cấu hình qua annotation `aws-load-balancer-type: "nlb"`, `aws-load-balancer-scheme: "internet-facing"`, `aws-load-balancer-cross-zone-load-balancing-enabled: "true"` ([ingress-nginx-values.yaml](k8s/addons/ingress-nginx-values.yaml)). Chịu tải và failover ở cấp Node/Availability Zone, cung cấp IP Public cố định (`34.198.4.145`) vì Worker Nodes nằm trong Private Subnets.
  - **Tầng 2 — NGINX Ingress Controller (Layer 7):** Triển khai `replicaCount: 2` nằm ở `2` AZ (`us-east-1a` & `us-east-1b`), giữ nhiệm vụ TLS Termination, ép chuyển hướng `HTTP -> HTTPS` (`ssl-redirect: "true"`) và định tuyến theo tên miền (`Host`).
- **Domain động & Chứng chỉ số tự động:**
  - Sử dụng dịch vụ DNS `sslip.io` phân giải trực tiếp `shop.34.198.4.145.sslip.io` và `aiops.34.198.4.145.sslip.io` về IP công khai của NLB.
  - **cert-manager** dùng `ClusterIssuer/letsencrypt-prod` (ACME HTTP-01) ([cert-manager-issuers.yaml](k8s/addons/cert-manager-issuers.yaml)) cấp và gia hạn tự động 2 chứng chỉ `retail-tls-cert` ([ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml)) và `aiops-tls-cert` ([aiops-ingress.yaml](k8s/addons/aiops-ingress.yaml)).

---

### 2.4. Phần 3 — Kiến trúc Ứng dụng Microservices, Database-per-Service, Lưu trữ & Chịu tải

#### Sơ đồ chi tiết Ứng dụng Retail Store (`namespace: retail`)

```mermaid
flowchart TB
    ING["NGINX Ingress (retail-ingress)"] -->|"HTTP :80 -> :8080"| UI["ui (Java Spring Boot)
2-5 Pods (HPA 70%) · PDB min 1"]

    subgraph NETPOL["Zero-Trust NetworkPolicy: default deny-all + whitelist theo cổng & label"]
        UI -->|"HTTP :80 -> :8080"| CATALOG["catalog (Go)
2-5 Pods (HPA 75%) · PDB min 1"]
        UI -->|"HTTP :80 -> :8080"| CARTS["carts (Java Spring Boot)
1-4 Pods (HPA 75%)"]
        UI -->|"HTTP :80 -> :8080"| ORDERS["orders (Java Spring Boot)
1-4 Pods (HPA 75%)"]
        UI -->|"HTTP :80 -> :8080"| CHECKOUT["checkout (Node.js)
1-4 Pods (HPA 75%)"]

        CHECKOUT -->|"HTTP /orders :80"| ORDERS

        CATALOG -->|"TCP :3306"| MYSQL[("catalog-mysql-0 (MySQL 8.0)
PVC 2Gi ebs-gp3 (subPath: mysql)")]
        CARTS -->|"HTTP :8000"| DDB[("carts-dynamodb
DynamoDB Local 1.25.1")]
        ORDERS -->|"TCP :5432"| PG[("orders-postgresql-0 (PostgreSQL 16.1)
PVC 2Gi ebs-gp3")]
        ORDERS -.->|"AMQP :5672"| RMQ(("orders-rabbitmq-0 (RabbitMQ 3)
PVC 2Gi ebs-gp3 (subPath: mnesia)"))
        CHECKOUT -->|"TCP :6379"| REDIS[("checkout-redis
Redis 6.0-alpine")]
    end
```

#### Bảng cấu hình chi tiết Microservices, Tài nguyên Pod & Resilience (`k8s/base/`, `k8s/overlays/aws-eks/`)

| Service | Ngôn ngữ / Công nghệ | Cổng | `Requests` → `Limits` (CPU · RAM) | Datastore độc lập & Lưu trữ | HPA (`autoscaling/v2`) & PDB | NetworkPolicy cô lập |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`ui`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | Stateless (BFF / Gateway nội bộ) | HPA `2–5` Pods · `70%` (`105m`/Pod)<br>PDB `minAvailable: 1` | Chỉ nhận từ `ingress-nginx` & `monitoring`; chỉ gọi `4` backend services + DNS. |
| **`catalog`** | Go (`:1.6.3`) | `:80 -> :8080` | Req `100m` · `128Mi`<br>Lim `400m` · `256Mi` | **MySQL 8.0** (PVC `2Gi`, `subPath: mysql`; DB Req `100m`/`256Mi`) | HPA `2–5` Pods · `75%` (`75m`/Pod)<br>PDB `minAvailable: 1` | `catalog` chỉ nhận từ `ui` & `monitoring`; `catalog-mysql` chỉ nhận `:3306` từ `catalog`. |
| **`carts`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | **DynamoDB Local `1.25.1`** (DB Req `100m`/`256Mi`) | HPA `1–4` Pods · `75%` (`112.5m`/Pod) | `carts` chỉ nhận từ `ui` & `monitoring`; `carts-dynamodb` chỉ nhận `:8000` từ `carts`. |
| **`orders`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | **PostgreSQL 16.1** (`2Gi`, `100m`/`192Mi`) + **RabbitMQ 3** (`2Gi`, `100m`/`256Mi`) | HPA `1–4` Pods · `75%` (`112.5m`/Pod) | `orders` chỉ nhận từ `ui`, `checkout`, `monitoring`; DB/Broker chỉ nhận từ `orders`. |
| **`checkout`** | Node.js (`:1.6.3`) | `:80 -> :8080` | Req `100m` · `128Mi`<br>Lim `300m` · `256Mi` | **Redis `6.0-alpine`** (DB Req `50m`/`64Mi`) | HPA `1–4` Pods · `75%` (`75m`/Pod) | `checkout` chỉ nhận từ `ui` & `monitoring`; chỉ gọi `checkout-redis:6379` và `orders:80`. |

- **Giải thích cơ chế tính và lý do chọn ngưỡng HPA (`70%` / `75%`) & Tài nguyên Pod:**
  - **Cơ sở tính toán của Kubernetes HPA (`averageUtilization`):** Tỷ lệ `%` của HPA **không tính trên tổng CPU của Worker Node hay `limits`**, mà tính trên **`resources.requests.cpu`** của mỗi Pod. Ví dụ: `ui` có `requests.cpu = 150m` với ngưỡng `70%` nghĩa là HPA kích hoạt scale-out khi mức tiêu thụ trung bình vượt **`105m` (`0.105` vCPU)/Pod**; `catalog` và `checkout` có `requests.cpu = 100m` với ngưỡng `75%` tương ứng **`75m`/Pod**; `carts` và `orders` (`150m`) tương ứng **`112.5m`/Pod**.
  - **Phân bổ tài nguyên theo runtime:** Nhóm dịch vụ **Java Spring Boot** (`ui`, `carts`, `orders`) cần bộ nhớ heap JVM lớn khi khởi động và xử lý nên cấu hình `150m` CPU / `384Mi` RAM (`limit 500m / 512Mi`); trong khi **Go** (`catalog`) và **Node.js** (`checkout`) gọn nhẹ hơn nên chỉ cần `100m` CPU / `128Mi` RAM (`limit 300–400m / 256Mi`).
  - **Vì sao chọn ngưỡng `70%` cho `ui` và `75%` cho các service backend:**
    1. **Ưu tiên tuyến đầu (`ui`):** `ui` nhận toàn bộ traffic từ Ingress và đóng vai trò BFF điều phối 4 backend, nên đặt `minReplicas = 2`, `PDB minAvailable = 1` và ngưỡng scale sớm hơn (`70%` = `105m`) để tránh thắt cổ chai ở tầng tiếp nhận.
    2. **Dự phòng khoảng đệm khởi động (`25%–30%`):** Khi tải vượt `75%` của `requests` (`75m–112.5m`), Pod vẫn còn dư dải CPU kéo dài lên tới `limits` (`300m–500m`) để phục vụ request trong lúc Pod mới đang boot/warm-up JVM, không bị nghẽn đột ngột.
    3. **Chống scale nhiễu (Flapping) & vừa quỹ node `4 x t3.medium`:** Mức CPU nền lúc nhàn rỗi đo thực tế đạt `1%–8%`; ngưỡng `70%–75%` giúp không scale nhầm khi có dao động nhỏ, đồng thời tổng tài nguyên khi scale lên trần (`maxReplicas = 4–5`) vẫn nằm gọn trong năng lực của cụm `4` node `t3.medium` (`8` vCPU, `16` GiB RAM).
- **Lưu trữ bền vững (`StorageClass/ebs-gp3`):** Thay thế `emptyDir` trong `base` bằng **AWS EBS `gp3`** qua Kustomize Strategic Merge Patch (`emptyDir: null` + `persistentVolumeClaim`) tại [storage-pvc-patch.yaml](k8s/overlays/aws-eks/storage-pvc-patch.yaml) và [datastore-pvcs.yaml](k8s/overlays/aws-eks/datastore-pvcs.yaml), gắn `subPath` để tránh xung đột thư mục `lost+found` trên phân vùng `ext4`.

---

### 2.5. Phần 4 — Quy trình CI/CD DevSecOps & GitOps (`GitHub Actions -> ArgoCD`)

#### Sơ đồ chi tiết Pipeline CI/CD & Thứ tự ArgoCD Sync-Wave (`0 → 4`)

```mermaid
flowchart TB
    subgraph CI["GitHub Actions DevSecOps CI (.github/workflows/ci-cd.yml)"]
        direction LR
        S1["Stage 1: Terraform CI
fmt -check & validate (v1.16.4)"] --> S2["Stage 2: DevSecOps Scan
Trivy Config (IAC/ & k8s/)"]
        S2 --> S3["Stage 3: GitOps Validate
Kustomize + Kubeconform v1.35.0
+ Python YAML addons"]
        S3 -->|"sync_ecr=true"| S4["Stage 4: ECR Sync & CVE Scan
Pull 10 images -> ECR + Trivy UI"]
        S4 --> S5["Stage 5: GitOps Tag Bump
Cập nhật image-patch.yaml [skip ci]"]
    end

    subgraph CD["ArgoCD GitOps Delivery (Auto-Sync & Self-Heal · Sync-Wave 0 -> 4)"]
        direction LR
        W0["Wave 0: Hạ tầng Dữ liệu & Bảo mật
Namespace retail, 11 NetworkPolicy
3 PVC (ebs-gp3 2Gi), 5 Datastores"] --> W1["Wave 1: Core Services
catalog (Go), carts (Java)
orders (Java)"]
        W1 --> W2["Wave 2: Thanh toán
checkout (Node.js)"]
        W2 --> W3["Wave 3: Giao diện
ui (Java Spring Boot)"]
        W3 --> W4["Wave 4: Edge & Chịu tải
retail-ingress + TLS Cert
5 HPA + 2 PDB"]
    end

    S5 -->|"Push commit lên nhánh main"| W0
```

#### Cấu hình chi tiết CI/CD & GitOps

- **CI DevSecOps ([ci-cd.yml](.github/workflows/ci-cd.yml)):** Chạy trên sự kiện `push` / `pull_request` vào `main` (`IAC/**`, `k8s/**`) và `workflow_dispatch`:
  - Kiểm chuẩn Terraform (`terraform fmt -check`, `terraform validate`), quét misconfiguration bằng **Trivy**, dựng manifest Kustomize và kiểm tra tương thích Kubernetes API **v1.35.0** bằng **Kubeconform** cùng kiểm tra cú pháp YAML của ArgoCD/addons.
  - Khi kích hoạt `sync_ecr=true`, pipeline tự động đồng bộ 10 images lên Amazon ECR, quét CVE image `ui` và commit tag mới vào [image-patch.yaml](k8s/overlays/aws-eks/image-patch.yaml) với cờ `[skip ci]` để tránh lặp vô hạn.
- **Kustomize Overlay ([kustomization.yaml](k8s/overlays/aws-eks/kustomization.yaml)):** Kế thừa toàn bộ `k8s/base`, áp dụng 3 bản vá riêng cho môi trường AWS EKS: đổi toàn bộ 10 image sang Amazon ECR (`image-patch.yaml`), gắn 3 ổ EBS `gp3` (`datastore-pvcs.yaml` + `storage-pvc-patch.yaml`), và gắn TLS + domain `sslip.io` (`ingress-tls-patch.yaml`).
- **ArgoCD Application ([application.yaml](k8s/99-argocd/application.yaml)):** Theo dõi `k8s/overlays/aws-eks` trên nhánh `main`, bật `automated` (`prune: true`, `selfHeal: true`), `ServerSideApply=true`, và cấu hình `ignoreDifferences` trên `/spec/replicas` của `Deployment` để không xung đột với `HPA` khi tự động co giãn số Pod.

---

### 2.6. Phần 5 — Hệ thống Giám sát PLG Observability & AIOps Guardian

#### Sơ đồ chi tiết luồng Metrics, Logs & Chẩn đoán sự cố AI

```mermaid
flowchart LR
    subgraph RETAIL_TARGETS["Nguồn dữ liệu Namespace retail & Nodes"]
        JAVA["ui, carts, orders
/actuator/prometheus (:8080)"]
        GONODE["catalog, checkout
/metrics (:8080)"]
        NODES["4 EKS Nodes & Pod Logs
stdout / stderr"]
    end

    subgraph PLG["PLG Stack (Namespace monitoring)"]
        PROM["Prometheus Server
Retention 24h · Scrape 15s (8/8 UP)"]
        PROMTAIL["Promtail DaemonSet (4 Nodes)"]
        LOKI["Loki Log Store (ready)"]
        GRAFANA["Grafana LoadBalancer
Dashboard retail-eks-overview"]
        AM["Alertmanager
4 Rules (retail-platform-alerts)"]
    end

    subgraph AIOPS_FLOW["AIOps Incident Pipeline"]
        AIOPS["AIOps Guardian (Python 3.12)
ClusterRole Read-Only · :8000"]
        K8S["Kubernetes API Server
Đọc Pods / Events / HPA"]
        GEMINI["Gemini AI API
gemini-3.5-flash-lite (+ fallback)"]
        TG["Telegram Bot (@dacn_helper_bot)"]
        WEB["Web Dashboard
https://aiops.34.198.4.145.sslip.io"]
    end

    JAVA -->|"ServiceMonitor retail-java-services"| PROM
    GONODE -->|"ServiceMonitor retail-go-node-services"| PROM
    AIOPS -->|"ServiceMonitor aiops-guardian-monitor"| PROM
    NODES --> PROMTAIL --> LOKI
    PROM & LOKI --> GRAFANA
    PROM -->|"Đánh giá 4 Rules"| AM
    AM -->|"Webhook AlertmanagerConfig"| AIOPS
    AIOPS -->|"Truy vấn ngữ cảnh thực tế"| K8S
    AIOPS -->|"Gửi sự cố + ngữ cảnh"| GEMINI
    AIOPS -->|"Đẩy phân tích & lệnh xử lý"| TG
    AIOPS --- WEB
```

#### Cấu hình chi tiết PLG & AIOps ([k8s/addons/](k8s/addons/))

- **Prometheus & ServiceMonitors ([monitoring-values.yaml](k8s/addons/monitoring-values.yaml), [retail-servicemonitors.yaml](k8s/addons/retail-servicemonitors.yaml)):** `kube-prometheus-stack` cấu hình `serviceMonitorSelectorNilUsesHelmValues: false` để tự phát hiện mọi `ServiceMonitor`; gồm `3` `ServiceMonitor` (`retail-java-services`, `retail-go-node-services`, `aiops-guardian-monitor`) thu thập metric mỗi `15s`, lưu trữ `24h`.
- **Log & Trực quan hóa ([loki-values.yaml](k8s/addons/loki-values.yaml), [retail-grafana-dashboard.yaml](k8s/addons/retail-grafana-dashboard.yaml)):** `Promtail` chạy dạng DaemonSet trên cả 4 node đẩy log tập trung về `Loki`; `Grafana` tự động nạp 3 datasources (`Prometheus`, `Loki`, `Alertmanager`) và dashboard chuyên biệt `retail-eks-overview` (theo dõi 5 microservices, request rate, latency, CPU/RAM và logs).
- **Cảnh báo & AIOps Guardian ([retail-alerts.yaml](k8s/addons/retail-alerts.yaml), [alertmanager-aiops-config.yaml](k8s/addons/alertmanager-aiops-config.yaml), [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml)):**
  - `PrometheusRule/retail-platform-alerts` định nghĩa `4` luật cảnh báo (`RetailPodCrashLooping`, `RetailPodNotReady`, `RetailHighCPUUsage`, `RetailHPAMaxedOut`).
  - `AlertmanagerConfig/retail-aiops-routing` lọc `service: retail` và đẩy webhook về `http://aiops-guardian.monitoring.svc.cluster.local:8000/webhook/alertmanager`.
  - **AIOps Guardian** (Python 3.12) dùng `ClusterRole/aiops-guardian-reader` thu thập Pod/Event/HPA trực tiếp từ K8s API, gửi ngữ cảnh tới `Gemini API` (`gemini-3.5-flash-lite`, có cơ chế fallback sang rule engine nội bộ) và thông báo ngay về Telegram (`@dacn_helper_bot`). API key và Telegram Token được lưu trong Secret `aiops-secrets` tạo ngoài Git.

---

## 3. Quy trình thực hiện & Kết quả

### 3.1. Quy trình triển khai từng phần

1. **Phần 1 — Khởi tạo hạ tầng AWS Managed bằng Terraform ([IAC/](IAC)):**
   - Khởi tạo workspace và kiểm tra kế hoạch triển khai bằng `terraform init`, `terraform plan`, `terraform apply` trên `IAC/infra/envs/dev` để dựng VPC Multi-AZ (`us-east-1a`, `us-east-1b`), **AWS Managed NAT Gateway**, S3 VPC Gateway Endpoint, cụm **Amazon EKS `retail-dev-eks` (`v1.35`)** với `4` nodes `t3.medium` (bật IMDSv2 `HopLimit = 2`) và `10` private Amazon ECR repos (`retail-dev/*`).
2. **Phần 2 — Đồng bộ 10 Container Images lên Amazon ECR:**
   - Đăng nhập ECR từ AWS CLI, kéo `5` microservice images chính chủ `v1.6.3` (`ui`, `catalog`, `carts`, `orders`, `checkout`) cùng `5` datastore/broker images (`mysql:8.0`, `aws-dynamodb-local:1.25.1`, `postgres:16.1`, `rabbitmq:3-management`, `redis:6.0-alpine`), gắn tag `:1.6.3` và đẩy lên 10 kho Amazon ECR nội bộ.
3. **Phần 3 — Cài đặt thành phần nền EKS, HTTPS & ArgoCD GitOps (qua Helm & `kubectl`):**
   - Cài đặt **AWS EBS CSI Driver** (tạo `StorageClass/ebs-gp3` mặc định), **Metrics Server**, **NGINX Ingress Controller** (tạo AWS NLB công khai IP `34.198.4.145`), **cert-manager** (cấu hình `ClusterIssuer/letsencrypt-prod`) và **ArgoCD**.
   - Cập nhật địa chỉ IPv4 công khai của AWS NLB vào domain động `shop.<IP>.sslip.io` và `aiops.<IP>.sslip.io` trên Git, áp dụng ArgoCD Application ([application.yaml](k8s/99-argocd/application.yaml)) để triển khai namespace `retail` theo thứ tự **Sync-Wave `0 → 4`**.
4. **Phần 4 — Cài đặt PLG Observability, AIOps Guardian & Kiểm chứng vận hành:**
   - Cài đặt **Prometheus Stack + Grafana + Loki + Promtail** (qua Helm/manifest), áp dụng `3` `ServiceMonitor` (thu thập metrics cho 5 Retail apps và AIOps), dashboard `retail-eks-overview`, `4` Prometheus alert rules và cấu hình `AlertmanagerConfig` trỏ về webhook của AIOps.
   - Tạo Kubernetes Secret `aiops-secrets` chứa API key ngoài Git, triển khai **AIOps Guardian** và Ingress HTTPS; kiểm chứng trực tiếp các endpoint HTTPS, trạng thái ArgoCD, Prometheus targets, Grafana và luồng cảnh báo Gemini AI + Telegram.

### 3.2. Kết quả kiểm chuẩn & triển khai thực tế trên AWS EKS

- **Kiểm chuẩn tĩnh & CI Pipeline:** `terraform fmt -check` và `terraform validate` trên `IAC/infra/envs/dev` hợp lệ; `kubectl kustomize` biên dịch chuẩn xác cho `k8s/base` và `k8s/overlays/aws-eks`; GitHub Actions CI (`ci-cd.yml`) vượt qua đầy đủ các bước kiểm chuẩn hạ tầng & manifest.
- **Hạ tầng AWS Cloud (`terraform apply`):** Khởi tạo thành công `40` tài nguyên AWS Managed (`VPC vpc-0da59e3802599ed6e`, `AWS Managed NAT Gateway` IP `34.234.125.145`, `Amazon EKS v1.35` với 4 nodes `Ready`, và `10` Amazon ECR repos đã đồng bộ đủ `10/10` images).
- **Ứng dụng Retail Store (`retail` namespace):** ArgoCD hiển thị `retail-store` trạng thái **`Synced | Healthy`**; toàn bộ **`12/12` Pods Running (`0` restarts)** (`ui x2`, `catalog x2`, `carts`, `orders`, `checkout` và `5` datastores `catalog-mysql-0`, `carts-dynamodb`, `orders-postgresql-0`, `orders-rabbitmq-0`, `checkout-redis`); `3/3` EBS `2Gi gp3` PVC trạng thái `Bound`; `5` HPA, `2` PDB và `11` Zero-Trust NetworkPolicy hoạt động đúng cấu hình.
- **Ingress & HTTPS Let's Encrypt:** `ingress-nginx-controller` chạy `2/2` Pod trên 2 AZ phía sau AWS NLB (`34.198.4.145`); `retail-tls-cert` và `aiops-tls-cert` đều đạt `READY = True`; truy cập thực tế qua `https://shop.34.198.4.145.sslip.io/home`, `/catalog`, `/cart`, `/actuator/health` và `https://aiops.34.198.4.145.sslip.io` đều trả về **`HTTP 200`** (HTTP tự động chuyển hướng HTTPS `308`).
- **Observability (PLG) & AIOps Guardian:** Prometheus thu thập thành công **`8/8` targets (`UP`)** cho toàn bộ 5 app microservices và AIOps; `Loki` trạng thái `ready`; `Grafana` (`HTTP 200`) kết nối đủ 3 datasources (`Prometheus`, `Loki`, `Alertmanager`) và hiển thị dashboard `retail-eks-overview`; gửi webhook cảnh báo thử nghiệm tới AIOps Guardian kích hoạt thành công **`Gemini AI (gemini-3.5-flash-lite)`** phân tích nguyên nhân gốc rễ và đẩy thông báo về **Telegram Bot** (`[aiops] Telegram alert sent`).
