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
- **Phạm vi công việc:** Thiết kế mạng Multi-AZ VPC với **2 AWS Managed NAT Gateway** (loại bỏ hoàn toàn máy chủ EC2 tự quản trị như Bastion/NAT/Rancher), cụm **Amazon EKS (`v1.35`)**, **Cluster Autoscaler**, **10 kho Amazon ECR**, **AWS EBS CSI (`ebs-gp3`)**, **AWS Secrets Manager + External Secrets Operator**, cân bằng tải 2 tầng **AWS NLB + NGINX Ingress**, **cert-manager (HTTPS Let's Encrypt)**, **ArgoCD GitOps (`retail-store` & `retail-addons`)**, **11 eBPF NetworkPolicy (`vpc-cni`)**, **5 HPA / 5 PDB**, giám sát **PLG** và **AIOps Guardian (Gemini AI + Telegram)**.
- **Kết quả đạt được:** Đã triển khai và kiểm chứng trực tiếp toàn bộ hệ thống trên AWS EKS (`us-east-1`): hạ tầng Terraform (lưu state trên **Amazon S3**) tạo **VPC Multi-AZ với 2 AWS Managed NAT Gateway**, `10` images trên **Amazon ECR**, **AWS Secrets Manager** đồng bộ qua **External Secrets Operator**, **VPC CNI eBPF NetworkPolicy** thực thi chặn traffic trái phép, **Cluster Autoscaler** (`2–5` nodes), ArgoCD (`retail-store` & `retail-addons`) trạng thái `Synced | Healthy`, `15/15` Pods `Running` (`0` restarts) với `5` HPA & `5` PDB, chứng chỉ HTTPS Let's Encrypt hợp lệ, Prometheus `8/8` targets `UP` và AIOps Guardian (`Gemini AI` + Telegram).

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
            NAT["2 x AWS Managed NAT Gateway (Multi-AZ)
EIP: 34.234.125.145 & 54.197.61.65"]
        end

        ECR["Amazon ECR (10 Private Repos: retail-dev/*)
IMMUTABLE + scan_on_push"]
        VPCE["S3 VPC Gateway Endpoint + S3 State
Pull Image Layers & Terraform Remote State"]
        ASM["AWS Secrets Manager
retail/dev/catalog-db & orders-db"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24) — Amazon EKS v1.35"]
            EKS_CP["AWS Managed EKS Control Plane
(API Server, etcd, Scheduler 24/7)"]

            subgraph NODES["EKS Managed Node Group (4 x t3.medium · min 2 - max 5 · IMDSv2 HopLimit=2)"]
                ING["Namespace ingress-nginx & cert-manager
2 NGINX Pods (2 AZ) + Let's Encrypt Issuer"]
                ARGO["Namespace argocd
ArgoCD (retail-store & retail-addons)"]
                CSI["EBS CSI, VPC CNI (eBPF NetPol) & CA
Cluster Autoscaler + Metrics Server + ESO"]
                RETAIL["Namespace retail
15 Pods (5x2 Apps + 5 DB) + 3 PVC + 5 HPA + 5 PDB + 11 NetPol"]
                MON["Namespace monitoring (PLG + AIOps)
Prometheus · Alertmanager · Grafana · Loki · Promtail · AIOps Guardian"]
            end
        end
    end

    USER -->|"HTTPS (:443)"| NLB
    NLB -->|"Cross-Zone TCP -> NodePort"| ING
    ING -->|"L7 TLS Termination -> :80"| RETAIL
    ING -->|"L7 TLS Termination -> :8080"| MON
    GH -.->|"Auto-Sync main"| ARGO
    ARGO -->|"Triển khai & Self-Heal"| RETAIL
    GHA -.->|"Sync 10 Images (sync_ecr=true)"| ECR
    NODES -.->|"Pull Images"| ECR
    ECR -.->|"Layers qua Backbone AWS"| VPCE
    CSI -->|"Cấp 3 PVC 2Gi gp3 & Metrics"| RETAIL
    CSI <-->|"Đồng bộ Secret (ESO)"| ASM
    NODES -.->|"Outbound Multi-AZ"| NAT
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
AWS NLB + NAT Gateway A (34.234.125.145)"]
            PRIV1["Private Subnet A (10.0.11.0/24)
2 x EKS Nodes t3.medium (rt-private-a)"]
        end

        subgraph AZ2["Availability Zone us-east-1b"]
            PUB2["Public Subnet B (10.0.2.0/24)
AWS NLB + NAT Gateway B (54.197.61.65)"]
            PRIV2["Private Subnet B (10.0.12.0/24)
2 x EKS Nodes t3.medium (rt-private-b)"]
        end

        VPCE["S3 VPC Gateway Endpoint
Gắn cả 2 Private Route Tables"]
    end

    ECR["Amazon ECR (10 Private Repos)
retail-dev/ui, catalog, carts, orders, checkout
+ 5 datastore images (:1.6.3)"]

    IGW <--> PUB1
    IGW <--> PUB2
    PRIV1 -->|"0.0.0.0/0 Outbound"| PUB1
    PRIV2 -->|"0.0.0.0/0 Outbound"| PUB2
    PRIV1 & PRIV2 -->|"S3 Prefix List"| VPCE
    VPCE --> S3
    PRIV1 & PRIV2 -.->|"Pull Images qua IAM Node Role"| ECR
```

#### Cấu hình chi tiết Hạ tầng (`IAC/`)

| Thành phần | Tài nguyên AWS / Module | Thông số cấu hình | Mục đích thiết kế | Tham chiếu |
| :--- | :--- | :--- | :--- | :--- |
| **Mạng Multi-AZ** | Module `network` (`vpc-0da59e3802599ed6e`) | VPC `10.0.0.0/16`, `2` Public Subnets (`10.0.1.0/24`, `10.0.2.0/24`), `2` Private Subnets (`10.0.11.0/24`, `10.0.12.0/24`). | Phân tách vùng biên công khai và vùng tính toán nội bộ trên `us-east-1a` & `us-east-1b`. | [main.tf](IAC/infra/modules/network/main.tf) |
| **NAT & Định tuyến nội bộ** | `aws_nat_gateway` (x2), `aws_vpc_endpoint` | **2 AWS Managed NAT Gateways** (`34.234.125.145` tại `us-east-1a` & `54.197.61.65` tại `us-east-1b`, mỗi AZ có Private Route Table riêng) + **S3 VPC Gateway Endpoint**. | Loại bỏ SPOF tầng mạng khi 1 AZ gặp sự cố; pull image layer từ S3 nội bộ không qua NAT. | [main.tf](IAC/infra/modules/network/main.tf) |
| **Cụm Kubernetes & Auto-Scaler** | Module `eks` (`retail-dev-eks`), `cluster-autoscaler` | **Amazon EKS `v1.35`**, Node Group `4 x t3.medium` (`min = 2`, `max = 5`), bật EKS add-on **`vpc-cni` (`enableNetworkPolicy: "true"`)** và **Cluster Autoscaler (`v1.32.0`)**. | AWS quản lý Control Plane 24/7; thực thi eBPF NetworkPolicy ở kernel và tự scale số Node theo Pod Pending. | [main.tf](IAC/infra/modules/eks/main.tf), [cluster-autoscaler.yaml](k8s/addons/cluster-autoscaler.yaml) |
| **Quản lý State & Secret AWS** | S3 Backend, **AWS Secrets Manager**, **ESO** | `terraform.tfstate` lưu tập trung trên S3 (`robot-shop-tfstate-302913438297`, `use_lockfile = true`); DB credentials lưu trong **AWS Secrets Manager** và đồng bộ qua **External Secrets Operator**. | Đảm bảo tái lập IaC an toàn; loại bỏ hoàn toàn mật khẩu DB dạng Base64 khỏi Git. | [backend.tf](IAC/infra/envs/dev/backend.tf), [external-secrets.yaml](k8s/overlays/aws-eks/external-secrets.yaml) |
| **Bảo mật Node IAM** | `terraform_data.eks_nodes_imdsv2` | Bật EC2 IMDSv2 với `http_put_response_hop_limit = 2`, gắn IAM Node Role. | Cho phép Pod bên trong container sử dụng quyền IAM của Node (pull ECR, tạo EBS) không cần Access Key tĩnh. | [main.tf](IAC/infra/modules/eks/main.tf) |
| **Container Registry** | Module `ecr` (`retail-dev/*`) | `10` Private Repositories (`image_tag_mutability = IMMUTABLE`, `scan_on_push = true`, mã hóa AES256, Lifecycle giữ `15` images mới nhất). | Cô lập toàn bộ image ứng dụng và datastore khỏi phụ thuộc mạng ngoài; chống ghi đè tag. | [main.tf](IAC/infra/modules/ecr/main.tf) |

**Giải thích các lựa chọn thiết kế hạ tầng:**

- **Vì sao tách Public Subnet và Private Subnet?** Chỉ những thành phần bắt buộc phải giao tiếp trực tiếp với Internet (AWS NLB, NAT Gateway) mới nằm ở Public Subnet. Toàn bộ Worker Node và Pod nằm trong Private Subnet, không có Public IP, nên không thể bị truy cập trực tiếp từ Internet — giảm tối đa bề mặt tấn công.
- **Vì sao gắn tag `kubernetes.io/role/elb = 1` (Public) và `kubernetes.io/role/internal-elb = 1` (Private)?** Đây là cơ chế để AWS tự chọn đúng subnet khi Kubernetes tạo Load Balancer: Service `type: LoadBalancer` dạng `internet-facing` sẽ được đặt vào subnet có tag `elb` (Public), còn Load Balancer nội bộ đặt vào subnet có tag `internal-elb` (Private). Thiếu tag này, NLB không xác định được subnet để khởi tạo.
- **Vì sao dùng AWS Managed NAT Gateway thay vì máy EC2 NAT/Bastion?** Node trong Private Subnet vẫn cần kết nối ra ngoài (gọi Let's Encrypt, Gemini API, Telegram API, tải image public). NAT Gateway do AWS vận hành, tự mở rộng băng thông, không cần vá hệ điều hành hay quản trị SSH như một máy EC2 tự dựng. Private Route Table định tuyến `0.0.0.0/0` về NAT Gateway.
- **Vì sao thêm S3 VPC Gateway Endpoint?** Amazon ECR lưu các layer của image trên Amazon S3. Gateway Endpoint giúp lưu lượng pull image từ Node tới S3 đi hoàn toàn trong mạng nội bộ AWS, không đi qua NAT Gateway, nên nhanh hơn và không phát sinh phí xử lý dữ liệu qua NAT.
- **Vì sao chọn `4 x t3.medium` (`min 2`, `max 5`)?** Mỗi node có `2` vCPU / `4` GiB RAM, tổng cộng `8` vCPU / `16` GiB — đủ chứa `15` Pod của `retail` cùng các add-on (ingress-nginx, cert-manager, ArgoCD, PLG, EBS CSI, ESO, Cluster Autoscaler) và còn dư để HPA tăng Pod. Node Group trải trên 2 Private Subnet ở 2 AZ để một AZ gặp sự cố vẫn còn node phục vụ; kết hợp **Cluster Autoscaler** tự mở rộng lên tối đa `5` node khi thiếu tài nguyên.
- **Vì sao bật IMDSv2 với `HopLimit = 2`?** Mặc định IMDSv2 chỉ cho phép `1` bước mạng (hop), nên tiến trình chạy trong container (cách Node thêm 1 hop) không đọc được thông tin IAM của Node. Nâng lên `2` cho phép các Pod hệ thống như EBS CSI Driver sử dụng quyền IAM của Node để tạo ổ EBS mà không phải lưu Access Key tĩnh trong cluster.
- **Vì sao ECR bật `IMMUTABLE`, `scan_on_push` và Lifecycle `15` images?** `IMMUTABLE` cấm ghi đè một tag đã tồn tại (ví dụ `:1.6.3`), đảm bảo phiên bản đang chạy không thể bị thay thế âm thầm; `scan_on_push` tự quét lỗ hổng CVE mỗi khi đẩy image; Lifecycle Policy chỉ giữ `15` image mới nhất mỗi repository để kiểm soát dung lượng lưu trữ.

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
    ROUTES -->|"aiops.34.198.4.145.sslip.io"| SVC_AI["Service aiops-guardian :8080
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
  - **cert-manager** dùng `ClusterIssuer/letsencrypt-prod` (ACME HTTP-01) ([cert-manager-issuers.yaml](k8s/addons/cert-manager-issuers.yaml)) cấp và gia hạn tự động 2 chứng chỉ `retail-tls-cert` ([ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml)) và `aiops-tls-cert` ([aiops-ingress.yaml](k8s/addons/aiops-ingress.yaml)). Ingress chỉ cần khai báo annotation `cert-manager.io/cluster-issuer: "letsencrypt-prod"` và khối `tls` là cert-manager tự xin chứng chỉ.

**Giải thích các lựa chọn thiết kế:**

- **Vì sao vẫn cần AWS NLB khi phía sau đã có NGINX?** Worker Node nằm trong Private Subnet, không có IP công khai. NLB là điểm vào duy nhất từ Internet, đồng thời health-check và chia kết nối đều cho các Node ở cả 2 AZ (`cross-zone`). NGINX đảm nhiệm phần Layer 7 (giải mã TLS, đọc tên miền, chọn Service đích). Hai tầng làm hai việc khác nhau, không trùng lặp.
- **Vì sao chọn NLB (Layer 4) thay vì ALB (Layer 7)?** NLB chuyển tiếp nguyên gói TCP, để NGINX giữ toàn quyền xử lý TLS và định tuyến bằng tài nguyên `Ingress` chuẩn của Kubernetes (manifest không phụ thuộc vào nhà cung cấp cloud). NLB cũng có độ trễ thấp và địa chỉ IP ổn định, thuận tiện gắn với domain `sslip.io`.
- **Vì sao NGINX chạy `2` replica?** Nếu chỉ có 1 Pod NGINX, sự cố của Pod đó hoặc Node chứa nó sẽ làm sập toàn bộ lối vào hệ thống. `2` replica nằm ở 2 AZ loại bỏ điểm lỗi đơn (Single Point of Failure).
- **Vì sao dùng `sslip.io`?** Đây là dịch vụ DNS wildcard tự phân giải tên miền có chứa IP (ví dụ `shop.34.198.4.145.sslip.io` → `34.198.4.145`), nên không cần mua và cấu hình domain riêng nhưng vẫn là tên miền hợp lệ để Let's Encrypt cấp chứng chỉ.
- **Vì sao dùng ACME HTTP-01 và `ssl-redirect: "true"`?** Với HTTP-01, Let's Encrypt xác minh quyền sở hữu domain bằng cách gọi `http://<domain>/.well-known/acme-challenge/...`; cert-manager tự tạo Pod và Ingress tạm để trả lời, không cần quyền chỉnh sửa DNS. Annotation `nginx.ingress.kubernetes.io/ssl-redirect: "true"` buộc mọi truy cập HTTP chuyển sang HTTPS (mã `308`) để dữ liệu người dùng luôn được mã hóa. Chứng chỉ Let's Encrypt có hạn `90` ngày và được cert-manager tự gia hạn trước khi hết hạn.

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
2-4 Pods (HPA 75%) · PDB min 1"]
        UI -->|"HTTP :80 -> :8080"| ORDERS["orders (Java Spring Boot)
2-4 Pods (HPA 75%) · PDB min 1"]
        UI -->|"HTTP :80 -> :8080"| CHECKOUT["checkout (Node.js)
2-4 Pods (HPA 75%) · PDB min 1"]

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
| **`ui`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | Stateless (BFF / Gateway nội bộ) | HPA `2–5` Pods · `70%` (`105m`/Pod)<br>PDB `minAvailable: 1` | `ui-policy` chỉ nhận `:8080` từ namespace `ingress-nginx` & `monitoring`. |
| **`catalog`** | Go (`:1.6.3`) | `:80 -> :8080` | Req `100m` · `128Mi`<br>Lim `400m` · `256Mi` | **MySQL 8.0** (PVC `2Gi`, `subPath: mysql`; DB Req `100m`/`256Mi`) | HPA `2–5` Pods · `75%` (`75m`/Pod)<br>PDB `minAvailable: 1` | `catalog` chỉ nhận `:8080` từ `ui` & namespace `monitoring`; `catalog-mysql` chỉ nhận `:3306` từ `catalog`. |
| **`carts`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | **DynamoDB Local `1.25.1`** (DB Req `100m`/`256Mi`) | HPA `2–4` Pods · `75%` (`112.5m`/Pod)<br>PDB `minAvailable: 1` | `carts` chỉ nhận `:8080` từ `ui` & namespace `monitoring`; `carts-dynamodb` chỉ nhận `:8000` từ `carts`. |
| **`orders`** | Java Spring Boot (`:1.6.3`) | `:80 -> :8080` | Req `150m` · `384Mi`<br>Lim `500m` · `512Mi` | **PostgreSQL 16.1** (`2Gi`, `100m`/`192Mi`) + **RabbitMQ 3** (`2Gi`, `100m`/`256Mi`) | HPA `2–4` Pods · `75%` (`112.5m`/Pod)<br>PDB `minAvailable: 1` | `orders` chỉ nhận `:8080` từ `ui`, `checkout` & namespace `monitoring`; `orders-postgresql` chỉ nhận `:5432`, `orders-rabbitmq` chỉ nhận `:5672`/`:15672` từ `orders`. |
| **`checkout`** | Node.js (`:1.6.3`) | `:80 -> :8080` | Req `100m` · `128Mi`<br>Lim `300m` · `256Mi` | **Redis `6.0-alpine`** (DB Req `50m`/`64Mi`) | HPA `2–4` Pods · `75%` (`75m`/Pod)<br>PDB `minAvailable: 1` | `checkout` chỉ nhận `:8080` từ `ui` & namespace `monitoring`; `checkout-redis` chỉ nhận `:6379` từ `checkout`. |

- **Giải thích cơ chế tính và lý do chọn ngưỡng HPA (`70%` / `75%`) & Tài nguyên Pod:**
  - **Cơ sở tính toán của Kubernetes HPA (`averageUtilization`):** Tỷ lệ `%` của HPA **không tính trên tổng CPU của Worker Node hay `limits`**, mà tính trên **`resources.requests.cpu`** của mỗi Pod. Ví dụ: `ui` có `requests.cpu = 150m` với ngưỡng `70%` nghĩa là HPA kích hoạt scale-out khi mức tiêu thụ trung bình vượt **`105m` (`0.105` vCPU)/Pod**; `catalog` và `checkout` có `requests.cpu = 100m` với ngưỡng `75%` tương ứng **`75m`/Pod**; `carts` và `orders` (`150m`) tương ứng **`112.5m`/Pod**.
  - **Phân bổ tài nguyên theo runtime:** Nhóm dịch vụ **Java Spring Boot** (`ui`, `carts`, `orders`) cần bộ nhớ heap JVM lớn khi khởi động và xử lý nên cấu hình `150m` CPU / `384Mi` RAM (`limit 500m / 512Mi`); trong khi **Go** (`catalog`) và **Node.js** (`checkout`) gọn nhẹ hơn nên chỉ cần `100m` CPU / `128Mi` RAM (`limit 300–400m / 256Mi`).
  - **Vì sao chọn ngưỡng `70%` cho `ui` và `75%` cho các service backend:**
    1. **Ưu tiên tuyến đầu (`ui`):** `ui` nhận toàn bộ traffic từ Ingress và đóng vai trò BFF điều phối 4 backend, nên đặt `minReplicas = 2`, `PDB minAvailable = 1` và ngưỡng scale sớm hơn (`70%` = `105m`) để tránh thắt cổ chai ở tầng tiếp nhận.
    2. **Dự phòng khoảng đệm khởi động (`25%–30%`):** Khi tải vượt `75%` của `requests` (`75m–112.5m`), Pod vẫn còn dư dải CPU kéo dài lên tới `limits` (`300m–500m`) để phục vụ request trong lúc Pod mới đang boot/warm-up JVM, không bị nghẽn đột ngột.
    3. **Chống scale nhiễu (Flapping) & vừa quỹ node `4 x t3.medium`:** Mức CPU nền lúc nhàn rỗi đo thực tế đạt `1%–8%`; ngưỡng `70%–75%` giúp không scale nhầm khi có dao động nhỏ, đồng thời tổng tài nguyên khi scale lên trần (`maxReplicas = 4–5`) vẫn nằm gọn trong năng lực của cụm `4` node `t3.medium` (`8` vCPU, `16` GiB RAM).
- **Thực thi NetworkPolicy ở tầng eBPF & siết `ui-policy` ([network-policies.yaml](k8s/base/04-resilience/network-policies.yaml)):**
  - EKS add-on `vpc-cni` bật `enableNetworkPolicy: "true"` (`--enable-network-policy=true` trên `aws-eks-nodeagent`) để thực thi toàn bộ `11` policy trực tiếp tại kernel Linux bằng eBPF.
  - `ui-policy` chỉ cho phép traffic cổng `:8080` từ namespace `ingress-nginx` và `monitoring`; **`deny-all`** chặn mặc định mọi kết nối khác; 5 cặp policy ứng dụng/datastore cô lập đúng chuẩn Database-per-Service.
- **High Availability (`minReplicas: 2` + `5` PDB):** Cả `5` microservice (`ui`, `catalog`, `carts`, `orders`, `checkout`) đều chạy tối thiểu `2` Pod (`minReplicas: 2`) kèm `PodDisruptionBudget` (`minAvailable: 1`) — khi nâng cấp hoặc thay thế Node, Kubernetes chỉ được phép di dời Pod nếu vẫn còn ít nhất `1` Pod đang chạy, đảm bảo zero-downtime.
- **Quản lý bí mật an toàn với AWS Secrets Manager:** Mật khẩu MySQL (`catalog-db`) và PostgreSQL (`orders-db`) được lưu trên **AWS Secrets Manager** và đồng bộ vào Kubernetes Secret qua **External Secrets Operator** (`ClusterSecretStore/aws-secrets-manager`, [external-secrets.yaml](k8s/overlays/aws-eks/external-secrets.yaml)), loại bỏ hoàn toàn mật khẩu dạng Base64 khỏi Git.
- **Health Check (Probe) để Kubernetes tự phục hồi:** Nhóm Java dùng `readinessProbe` `/actuator/health/readiness` (`initialDelaySeconds: 15`) và `livenessProbe` `/actuator/health/liveness` (`initialDelaySeconds: 30`); `catalog` và `checkout` dùng `/health` (`10s` / `20s`). Readiness quyết định Pod có được nhận traffic hay không (Pod chưa sẵn sàng bị loại khỏi Service), Liveness quyết định Pod có bị khởi động lại hay không. Nhóm Java có thời gian chờ dài hơn vì JVM khởi động chậm hơn Go/Node.js — đặt quá ngắn sẽ khiến Pod bị kill khi chưa kịp khởi động xong.
- **Lưu trữ bền vững (`StorageClass/ebs-gp3`):** Thay thế `emptyDir` trong `base` bằng **AWS EBS `gp3`** qua Kustomize Strategic Merge Patch (`emptyDir: null` + `persistentVolumeClaim`) tại [storage-pvc-patch.yaml](k8s/overlays/aws-eks/storage-pvc-patch.yaml) và [datastore-pvcs.yaml](k8s/overlays/aws-eks/datastore-pvcs.yaml).
  - **Vì sao cần?** `emptyDir` bị xóa khi Pod bị xóa/di chuyển sang node khác → mất toàn bộ dữ liệu sản phẩm, đơn hàng, hàng đợi. EBS là ổ đĩa mạng tồn tại độc lập với Pod, gắn lại vào Pod mới khi Pod được tạo lại.
  - **Chỉ 3 datastore dùng EBS** (`catalog-mysql`, `orders-postgresql`, `orders-rabbitmq`) vì đây là dữ liệu cần giữ lâu dài (danh mục, đơn hàng, message chưa xử lý). `checkout-redis` là cache phiên thanh toán ngắn hạn và `carts-dynamodb` là DynamoDB Local phục vụ giỏ hàng nên không gắn ổ bền vững.
  - **Vì sao dùng `subPath`?** Ổ EBS định dạng `ext4` luôn có sẵn thư mục `lost+found` ở gốc; MySQL từ chối khởi tạo vào thư mục dữ liệu không rỗng. `subPath: mysql` / `subPath: mnesia` cho database ghi vào thư mục con sạch.
  - **Vì sao chọn `gp3`?** `gp3` cho hiệu năng nền `3000` IOPS bất kể dung lượng và có giá thấp hơn `gp2`; dung lượng `2Gi` đủ cho dữ liệu mẫu của ứng dụng.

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

    subgraph CD["ArgoCD GitOps Delivery (retail-store & retail-addons · Sync-Wave -1 -> 4)"]
        direction LR
        W0["Wave -1 / 0: Nền tảng & Dữ liệu
ClusterSecretStore + ExternalSecret
11 NetPol, 3 PVC, 5 Datastores"] --> W1["Wave 1: Core Services
catalog (Go), carts (Java)
orders (Java)"]
        W1 --> W2["Wave 2: Thanh toán
checkout (Node.js)"]
        W2 --> W3["Wave 3: Giao diện
ui (Java Spring Boot)"]
        W3 --> W4["Wave 4: Edge & Chịu tải
retail-ingress + TLS Cert
5 HPA + 5 PDB"]
    end

    S5 -->|"Push commit lên nhánh main"| W0
```

#### Cấu hình chi tiết CI/CD & GitOps

- **CI DevSecOps ([ci-cd.yml](.github/workflows/ci-cd.yml)):** Chạy trên sự kiện `push` / `pull_request` vào `main` (`IAC/**`, `k8s/**`) và `workflow_dispatch`:
  - Kiểm chuẩn Terraform (`terraform fmt -check`, `terraform validate`), quét misconfiguration bằng **Trivy**, dựng manifest Kustomize và kiểm tra tương thích Kubernetes API **v1.35.0** bằng **Kubeconform** cùng kiểm tra cú pháp YAML của ArgoCD/addons.
  - Khi kích hoạt `sync_ecr=true`, pipeline tự động đồng bộ 10 images lên Amazon ECR, quét CVE image `ui` và commit tag mới vào [image-patch.yaml](k8s/overlays/aws-eks/image-patch.yaml) với cờ `[skip ci]` để tránh lặp vô hạn.
- **Kustomize Overlay ([kustomization.yaml](k8s/overlays/aws-eks/kustomization.yaml)):** Kế thừa toàn bộ `k8s/base`, áp dụng 3 bản vá riêng cho môi trường AWS EKS: đổi toàn bộ 10 image sang Amazon ECR (`image-patch.yaml`), gắn 3 ổ EBS `gp3` (`datastore-pvcs.yaml` + `storage-pvc-patch.yaml`), và gắn TLS + domain `sslip.io` (`ingress-tls-patch.yaml`).
- **ArgoCD Application ([application.yaml](k8s/99-argocd/application.yaml), [addons-application.yaml](k8s/99-argocd/addons-application.yaml)):** ArgoCD quản lý đồng thời **`retail-store`** (`k8s/overlays/aws-eks`, `Sync-Wave -1 → 4`, `prune: true`, `selfHeal: true`, `ServerSideApply=true`, `ignoreDifferences` trên `/spec/replicas` cho HPA) và **`retail-addons`** (`k8s/addons/` với `directory.exclude: "*-values.yaml"`).
- **Trivy Security Gate:** Pipeline CI bật `severity: 'CRITICAL'` với `exit-code: '1'` để chặn build ngay khi phát hiện lỗi cấu hình hoặc lỗ hổng `CRITICAL`.

**Giải thích các lựa chọn thiết kế CI/CD & GitOps:**

- **Vì sao CI không build image mà tập trung kiểm chuẩn hạ tầng & manifest?** Ứng dụng sử dụng image chính thức `v1.6.3` do AWS phát hành, nên phần do nhóm tự viết là mã hạ tầng (`IAC/`) và manifest (`k8s/`). CI kiểm tra sớm (Shift-left) hai phần này: lỗi cú pháp Terraform, YAML sai schema Kubernetes `v1.35` hay cấu hình bảo mật kém bị phát hiện ngay trên GitHub, trước khi ArgoCD đồng bộ xuống cluster.
- **Trivy đặt `severity: 'CRITICAL'` với `exit-code: '1'`:** Chặn build ngay lập tức nếu phát hiện lỗi cấu hình hoặc lỗ hổng mức `CRITICAL`, đồng thời không làm gãy pipeline bởi các cảnh báo `HIGH`/`MEDIUM` từ manifest chuẩn của nhà phát hành.
- **Vì sao commit bump tag có `[skip ci]`?** Stage 5 do bot tự commit lên `main`; nếu không có `[skip ci]`, commit này lại kích hoạt pipeline, tạo vòng lặp vô hạn.
- **Vì sao Sync-Wave sắp xếp theo thứ tự `0 → 4`?** Thứ tự bám theo quan hệ phụ thuộc giữa các thành phần:
  - **Wave 0** — Datastore, PVC và NetworkPolicy tạo trước: microservice vừa khởi động sẽ kết nối database ngay, nếu database chưa có sẽ lỗi và restart liên tục; NetworkPolicy có trước giúp Pod sinh ra đã nằm trong vùng bảo vệ.
  - **Wave 1** — `catalog`, `carts`, `orders` chỉ phụ thuộc database của riêng chúng.
  - **Wave 2** — `checkout` gọi `orders` khi tạo đơn, nên chạy sau `orders`.
  - **Wave 3** — `ui` gọi cả 4 backend, nên chạy sau cùng trong nhóm ứng dụng.
  - **Wave 4** — Ingress, HPA, PDB: chỉ mở cửa nhận traffic từ Internet khi toàn bộ backend đã sẵn sàng.
- **Vì sao bật `prune: true` và `selfHeal: true`?** `prune` tự xóa tài nguyên trên cluster khi nó bị xóa khỏi Git; `selfHeal` tự khôi phục mọi thay đổi thủ công bằng `kubectl` về đúng trạng thái trong Git. Nhờ đó Git là nguồn sự thật duy nhất (Single Source of Truth), cluster không bị "trôi cấu hình" (configuration drift).
- **Vì sao `ignoreDifferences` trên `/spec/replicas`?** Git khai báo `replicas: 2` cho `ui`, nhưng khi tải tăng HPA sẽ nâng lên `3–5` Pod. Nếu ArgoCD so sánh cả trường này, `selfHeal` sẽ kéo số Pod về `2`, HPA lại nâng lên — hai bên giằng co liên tục. Bỏ qua trường này giao toàn quyền số lượng Pod cho HPA.
- **Vì sao `ServerSideApply=true`?** Cơ chế apply phía server do API Server tính toán và ghi nhận chủ sở hữu từng trường (field manager), tránh lỗi annotation `last-applied-configuration` vượt giới hạn kích thước với manifest lớn và hạn chế xung đột khi nhiều controller cùng cập nhật một tài nguyên.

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
Retention 24h · Scrape 15s (UP)"]
        PROMTAIL["Promtail DaemonSet (4 Nodes)"]
        LOKI["Loki Log Store (ready)"]
        GRAFANA["Grafana LoadBalancer
Dashboard retail-eks-overview"]
        AM["Alertmanager
4 Rules (retail-platform-alerts)"]
    end

    subgraph AIOPS_FLOW["AIOps Incident Pipeline"]
        AIOPS["AIOps Guardian (Python 3.12)
ClusterRole Read-Only · :8080"]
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

**a) Thu thập Metrics — Prometheus & ServiceMonitor** ([monitoring-values.yaml](k8s/addons/monitoring-values.yaml), [retail-servicemonitors.yaml](k8s/addons/retail-servicemonitors.yaml))

| ServiceMonitor | Đối tượng thu thập | Endpoint | Chu kỳ |
| :--- | :--- | :--- | :--- |
| `retail-java-services` | `ui`, `carts`, `orders` (Spring Boot) | `/actuator/prometheus` qua port `http` | `15s` |
| `retail-go-node-services` | `catalog` (Go), `checkout` (Node.js) | `/metrics` qua port `http` | `15s` |
| `aiops-guardian-monitor` | `aiops-guardian` | `/metrics` qua port `http` | `15s` |

- **Vì sao tách 2 ServiceMonitor cho ứng dụng?** Spring Boot xuất metrics tại `/actuator/prometheus`, còn Go/Node.js xuất tại `/metrics` — mỗi nhóm cần một đường dẫn khác nhau.
- **Vì sao `serviceMonitorSelectorNilUsesHelmValues: false`?** Mặc định Prometheus chỉ đọc các ServiceMonitor do chính Helm chart tạo ra. Tắt tùy chọn này để Prometheus tự phát hiện mọi ServiceMonitor trong cluster (bao gồm 3 ServiceMonitor do nhóm tự viết).
- **Vì sao thu thập mỗi `15s` và lưu `24h`?** `15s` đủ mịn để luật cảnh báo (cửa sổ `2m`–`5m`) phản ứng trong vòng 1–2 phút; lưu `24h` đủ để điều tra các sự cố gần nhất trong khi giữ Prometheus trong mức tài nguyên `requests 100m / 384Mi`, `limits 500m / 768Mi`.

**b) Thu thập Log & Trực quan hóa — Loki, Promtail, Grafana** ([loki-values.yaml](k8s/addons/loki-values.yaml), [retail-grafana-dashboard.yaml](k8s/addons/retail-grafana-dashboard.yaml))

- **Promtail** chạy dạng DaemonSet (mỗi node 1 Pod) để đọc log `stdout/stderr` của mọi container trên node đó và đẩy về **Loki** (giữ log `48h`). Dùng DaemonSet vì log nằm trên đĩa của từng node — node nào cũng phải có agent thu gom.
- **Grafana** dùng chung từ `kube-prometheus-stack` (tắt Grafana riêng của `loki-stack` để tránh chạy 2 bản), nạp sẵn 3 datasource `Prometheus`, `Loki`, `Alertmanager`.
- **Dashboard `retail-eks-overview` gồm 7 panel:** `Retail Store Ready Pods`, `UI HPA Replicas`, `Ingress Request Rate (req/s)`, `Retail Container Restarts (1h)`, `CPU Usage by Retail Pod (Apps & DBs)`, `Memory Usage by Retail Pod (Apps & DBs)`, `Retail Store Microservices Live Logs (Loki + Promtail)` — cho phép xem sức khỏe Pod, trạng thái co giãn, lưu lượng, tài nguyên và log trên cùng một màn hình.

**c) 4 luật cảnh báo — `PrometheusRule/retail-platform-alerts`** ([retail-alerts.yaml](k8s/addons/retail-alerts.yaml))

| Luật | Biểu thức PromQL | `for` | Mức độ | Ý nghĩa | Vì sao cần luật này & vì sao chọn ngưỡng |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`RetailPodCrashLooping`** | `rate(kube_pod_container_status_restarts_total{namespace="retail"}[5m]) > 0` | `1m` | `critical` | Có container trong `retail` bị restart trong 5 phút gần nhất. | Restart liên tục thường do lỗi khởi động, thiếu bộ nhớ (OOMKilled) hoặc mất kết nối database — ảnh hưởng trực tiếp người dùng nên xếp `critical`. Ngưỡng `> 0` vì trong vận hành bình thường số restart phải bằng `0`. |
| **`RetailPodNotReady`** | `sum by (pod) (kube_pod_status_ready{namespace="retail", condition="true"}) == 0` | `2m` | `warning` | Pod vẫn chạy nhưng không vượt qua `readinessProbe` kéo dài quá 2 phút. | Pod NotReady bị loại khỏi Service, làm giảm năng lực phục vụ mà không gây restart nên luật 1 không phát hiện được. Chờ `2m` để bỏ qua khoảng khởi động bình thường (readiness của Java bắt đầu kiểm tra sau `15s` và JVM cần thêm thời gian làm nóng). |
| **`RetailHighCPUUsage`** | `sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="retail", container!=""}[2m])) > 0.35` | `2m` | `warning` | Một Pod dùng trên `0.35` vCPU (`350m`) liên tục 2 phút. | `350m` = `70%` của `limits.cpu = 500m` (nhóm Java và MySQL): cảnh báo trước khi Pod chạm trần và bị Kubernetes bóp CPU (throttling) làm tăng độ trễ. Ngưỡng này có hiệu lực với các Pod có `limits.cpu` từ `400m` trở lên (`ui`, `carts`, `orders`, `catalog`, `catalog-mysql`); với Pod có `limits` ≤ `300m`, tình trạng quá tải được phản ánh qua HPA và luật 4. |
| **`RetailHPAMaxedOut`** | `kube_horizontalpodautoscaler_status_current_replicas{namespace="retail"} >= kube_horizontalpodautoscaler_spec_max_replicas{namespace="retail"}` | `2m` | `warning` | HPA đã tăng số Pod lên bằng `maxReplicas` và giữ nguyên 2 phút. | Khi đã chạm trần, HPA không thể mở rộng thêm — nếu tải tiếp tục tăng, hệ thống sẽ quá tải. Luật này báo sớm để người vận hành tăng `maxReplicas` hoặc tăng node. |

- **Vì sao chọn đúng 4 luật này?** Bốn luật bao phủ 4 trạng thái lỗi phổ biến nhất của một microservice trên Kubernetes theo thứ tự nghiêm trọng: **chết/khởi động lại** (luật 1) → **sống nhưng không phục vụ được** (luật 2) → **phục vụ nhưng sắp quá tải** (luật 3) → **cơ chế tự co giãn đã cạn** (luật 4).
- **Vì sao mọi luật đều có `for`?** Chỉ gửi cảnh báo khi điều kiện kéo dài, tránh báo động giả do dao động tức thời (ví dụ CPU tăng vọt vài giây lúc khởi động).
- **Vì sao gắn nhãn `service: retail` và `release: monitoring`?** `release: monitoring` để Prometheus Operator nhận diện và nạp bộ luật; `service: retail` để Alertmanager tách riêng cảnh báo của ứng dụng và chuyển cho AIOps Guardian.

**d) Định tuyến cảnh báo — `AlertmanagerConfig/retail-aiops-routing`** ([alertmanager-aiops-config.yaml](k8s/addons/alertmanager-aiops-config.yaml))

| Tham số | Giá trị | Ý nghĩa & lý do |
| :--- | :--- | :--- |
| `matchers` | `service = retail` | Chỉ chuyển cảnh báo của ứng dụng Retail Store sang AIOps, không chuyển các cảnh báo hệ thống mặc định của `kube-prometheus-stack` → tránh nhiễu và tiết kiệm lượt gọi Gemini API. |
| `groupBy` | `alertname`, `service` | Gộp nhiều Pod cùng gặp một loại lỗi thành **một** thông báo thay vì gửi hàng loạt tin nhắn rời rạc. |
| `groupWait` | `10s` | Chờ 10 giây để gom các cảnh báo cùng nhóm trước khi gửi lần đầu — vừa nhanh vừa không gửi lẻ tẻ. |
| `groupInterval` | `1m` | Cảnh báo mới phát sinh trong một nhóm đã gửi sẽ được gửi bổ sung sau tối thiểu 1 phút. |
| `repeatInterval` | `1h` | Sự cố chưa được xử lý chỉ nhắc lại mỗi 1 giờ — tránh làm phiền người vận hành và tránh gọi Gemini lặp lại cho cùng một sự cố. |
| `sendResolved` | `true` | Gửi thông báo khi sự cố đã hết để người vận hành biết hệ thống đã trở lại bình thường. |
| `webhookConfigs.url` | `http://aiops-guardian.monitoring.svc.cluster.local:8080/webhook/alertmanager` | Địa chỉ nội bộ của AIOps Guardian — cảnh báo không đi ra Internet trước khi được xử lý. |

**e) AIOps Guardian — chẩn đoán sự cố bằng AI** ([aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml))

- **Luồng xử lý:** Nhận webhook từ Alertmanager → truy vấn Kubernetes API lấy trạng thái Pod, Event gần nhất và HPA của namespace `retail` → gửi cảnh báo kèm ngữ cảnh thực tế tới Gemini → nhận phân tích gồm **nguyên nhân gốc rễ, mức độ ảnh hưởng, lệnh `kubectl` đề xuất** → gửi về Telegram và hiển thị trên Web Dashboard.
- **Vì sao gửi kèm ngữ cảnh cluster cho AI?** Một cảnh báo chỉ cho biết "cái gì" đang lỗi; Event và trạng thái Pod/HPA cho biết "vì sao" (ví dụ probe timeout, OOMKilled, không thu được metrics). Có ngữ cảnh, AI đưa ra chẩn đoán sát thực tế thay vì câu trả lời chung chung.
- **Vì sao `ClusterRole` chỉ có quyền `get`, `list`?** AIOps chỉ được **đọc** `pods`, `pods/log`, `events`, `nodes`, `services`, `deployments`, `replicasets`, `horizontalpodautoscalers` — không có quyền sửa/xóa. Theo nguyên tắc quyền tối thiểu (Least Privilege): AI chỉ **đề xuất** lệnh xử lý, con người quyết định có thực thi hay không, tránh rủi ro AI tự thay đổi hệ thống sai.
- **Vì sao có cơ chế dự phòng nhiều tầng?** AIOps thử lần lượt các model `gemini-3.5-flash-lite` → `gemini-flash-lite-latest` → `gemini-2.5-flash-lite`; nếu tất cả đều lỗi (mất mạng, hết hạn mức), hệ thống chuyển sang **bộ luật chẩn đoán nội bộ** (rule-based, phản hồi tức thì). Nhờ đó người vận hành luôn nhận được cảnh báo và gợi ý xử lý.
- **Bảo mật thông tin xác thực:** `GEMINI_API_KEY`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` lưu trong Kubernetes Secret `aiops-secrets` được tạo trực tiếp trên cluster, không commit vào Git.
- **Tài nguyên:** `requests 25m / 48Mi`, `limits 150m / 128Mi` — AIOps chỉ xử lý khi có cảnh báo nên cấu hình nhẹ để không chiếm tài nguyên của ứng dụng.


---

## 3. Quy trình thực hiện & Kết quả

### 3.1. Quy trình triển khai từng phần

1. **Phần 1 — Khởi tạo hạ tầng AWS Managed bằng Terraform ([IAC/](IAC)):**
   - Cấu hình Remote State trên Amazon S3 (`backend.tf` + `backend.hcl`), thực thi `terraform init`, `terraform plan`, `terraform apply` trên `IAC/infra/envs/dev` để dựng VPC Multi-AZ (`us-east-1a`, `us-east-1b`), **2 AWS Managed NAT Gateways**, S3 VPC Gateway Endpoint, cụm **Amazon EKS `retail-dev-eks` (`v1.35`)** (`4` nodes `t3.medium`, IMDSv2 `HopLimit = 2`), add-on `vpc-cni` (`enableNetworkPolicy: "true"`) và `10` private Amazon ECR repos (`retail-dev/*`).
2. **Phần 2 — Đồng bộ 10 Container Images lên Amazon ECR & Tạo Secret AWS:**
   - Đăng nhập ECR từ AWS CLI, kéo `5` microservice images chính chủ `v1.6.3` (`ui`, `catalog`, `carts`, `orders`, `checkout`) cùng `5` datastore/broker images (`mysql:8.0`, `aws-dynamodb-local:1.25.1`, `postgres:16.1`, `rabbitmq:3-management`, `redis:6.0-alpine`), gắn tag `:1.6.3` và đẩy lên 10 kho Amazon ECR nội bộ.
   - Tạo 2 secret `retail/dev/catalog-db` và `retail/dev/orders-db` trên **AWS Secrets Manager**.
3. **Phần 3 — Cài đặt thành phần nền EKS, HTTPS & ArgoCD GitOps (qua Helm & `kubectl`):**
   - Cài đặt **AWS EBS CSI Driver** (`StorageClass/ebs-gp3`), **Metrics Server**, **Cluster Autoscaler**, **External Secrets Operator**, **NGINX Ingress Controller** (tạo AWS NLB công khai IP `34.198.4.145`), **cert-manager** (`ClusterIssuer/letsencrypt-prod`) và **ArgoCD**.
   - Cập nhật địa chỉ IPv4 công khai của AWS NLB vào domain động `shop.<IP>.sslip.io` và `aiops.<IP>.sslip.io` trên Git, áp dụng ArgoCD Applications ([application.yaml](k8s/99-argocd/application.yaml), [addons-application.yaml](k8s/99-argocd/addons-application.yaml)) để triển khai theo thứ tự **Sync-Wave `-1 → 4`**.
4. **Phần 4 — Cài đặt PLG Observability, AIOps Guardian & Kiểm chứng vận hành:**
   - Cài đặt **Prometheus Stack + Grafana + Loki + Promtail** (qua Helm/manifest), áp dụng `3` `ServiceMonitor`, dashboard `retail-eks-overview`, `4` Prometheus alert rules và `AlertmanagerConfig` trỏ về webhook của AIOps.
   - Tạo Kubernetes Secret `aiops-secrets` chứa API key ngoài Git, triển khai **AIOps Guardian** và Ingress HTTPS; kiểm chứng trực tiếp eBPF NetworkPolicy, HTTPS endpoints, trạng thái ArgoCD, Prometheus targets, Grafana và luồng cảnh báo Gemini AI + Telegram.
5. **Phần 5 — Thu hồi & Dọn dẹp hạ tầng (`terraform destroy`):**
   - Xóa ArgoCD Application, namespace `retail` (cùng 3 ổ EBS PVC), các Service `LoadBalancer` và secret trên AWS Secrets Manager trước khi chạy `terraform destroy`, đảm bảo không còn tài nguyên AWS bị bỏ sót.

### 3.2. Kết quả kiểm chuẩn & triển khai thực tế trên AWS EKS

- **Kiểm chuẩn tĩnh & CI Pipeline:** `terraform fmt -check` và `terraform validate` trên `IAC/infra/envs/dev` hợp lệ; `kubectl kustomize` biên dịch chuẩn xác cho `k8s/base` và `k8s/overlays/aws-eks`; GitHub Actions CI (`ci-cd.yml`) vượt qua đầy đủ các bước kiểm chuẩn hạ tầng, manifest và bật Trivy `exit-code: '1'` cho mức `CRITICAL`.
- **Hạ tầng AWS Cloud & Remote State:** Terraform state lưu tập trung trên Amazon S3 (`robot-shop-tfstate-302913438297`, `use_lockfile = true`); khởi tạo thành công `VPC vpc-0da59e3802599ed6e`, **2 AWS Managed NAT Gateways** (`34.234.125.145` tại `us-east-1a` và `54.197.61.65` tại `us-east-1b`), `Amazon EKS v1.35` (`4` nodes `Ready`), add-on `vpc-cni` bật `enableNetworkPolicy: "true"`, **Cluster Autoscaler** (`v1.32.0`, `Running`) và `10` Amazon ECR repos (`10/10` images).
- **Ứng dụng Retail Store (`retail` namespace) & GitOps:** ArgoCD hiển thị cả **`retail-store`** và **`retail-addons`** trạng thái **`Synced | Healthy`**; toàn bộ **`15/15` Pods Running (`0` restarts)** (`5` microservices x `2` replicas + `5` datastores); `3/3` EBS `2Gi gp3` PVC `Bound`; `5/5` HPA (`minReplicas: 2`) và `5/5` PDB (`minAvailable: 1`) hoạt động đúng; **External Secrets Operator** đồng bộ `catalog-db` & `orders-db` từ **AWS Secrets Manager** (`SecretSynced | Ready: True`).
- **Kiểm thử thực tế cô lập eBPF NetworkPolicy:** Kiểm tra kết nối trực tiếp từ Pod trong cluster: `orders -> catalog-mysql:3306` bị chặn (`BLOCKED`), trong khi các luồng hợp lệ `orders -> orders-postgresql:5432` và `ui -> catalog:80` thông suốt (`ALLOWED_OK`).
- **Ingress & HTTPS Let's Encrypt:** `ingress-nginx-controller` chạy `2/2` Pod trên 2 AZ phía sau AWS NLB (`34.198.4.145`); `retail-tls-cert` và `aiops-tls-cert` đều đạt `READY = True`; truy cập `https://shop.34.198.4.145.sslip.io/home`, `/catalog`, `/cart`, `/actuator/health` và `https://aiops.34.198.4.145.sslip.io` đều trả về **`HTTP 200`** (HTTP chuyển hướng `308`).
- **Observability (PLG) & AIOps Guardian:** Prometheus thu thập metrics từ cả 5 microservices và AIOps (đo thực tế `8/8` targets `UP` ở cấu hình ban đầu trước khi nâng `minReplicas` lên `2`); `Loki` `ready`; `Grafana` (`HTTP 200`) hiển thị dashboard `retail-eks-overview`; webhook thử nghiệm tới AIOps Guardian kích hoạt thành công **`Gemini AI (gemini-3.5-flash-lite)`** và gửi cảnh báo về **Telegram Bot** (`[aiops] Telegram alert sent`).
- **Dọn dẹp hạ tầng (`terraform destroy`):** Đã thực hiện quy trình thu hồi sạch sẽ `45` tài nguyên AWS (EKS, Node Group, 10 ECR repos, 2 NAT Gateways, VPC, LoadBalancers, EBS PVCs, Secrets Manager), xác nhận `0` tài nguyên phát sinh chi phí còn sót lại.

---

## 4. Hạn chế hiện tại & Hướng phát triển

- **Hạn chế hiện tại:**
  - Ba datastore có trạng thái (`catalog-mysql`, `orders-postgresql`, `orders-rabbitmq`) hiện chạy đơn bản (`1` replica) trên EBS gắn theo AZ; `carts-dynamodb` (DynamoDB Local) và `checkout-redis` cùng `Prometheus`/`Loki` chưa gắn lưu trữ bền vững dài hạn.
  - Các Pod sử dụng chung IAM Node Role thông qua IMDSv2 thay vì phân tách quyền chi tiết từng ServiceAccount bằng IRSA / EKS Pod Identity.
- **Hướng phát triển:**
  - Chuyển đổi các cơ sở dữ liệu lõi sang dịch vụ quản trị hoàn toàn của AWS (**Amazon RDS Multi-AZ** cho PostgreSQL/MySQL, **Amazon DynamoDB**, **Amazon ElastiCache Redis**, **Amazon MQ**) để đạt High Availability và sao lưu tự động đa vùng.
  - Áp dụng **IRSA / EKS Pod Identity** theo nguyên tắc Least Privilege cho từng microservice và tích hợp thêm bài kiểm thử tải (`k6`) tự động trong pipeline trước khi phát hành.
