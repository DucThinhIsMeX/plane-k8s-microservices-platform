# BÁO CÁO TỔNG KẾT TRIỂN KHAI NỀN TẢNG VẬN HÀNH MICROSERVICES TRÊN KUBERNETES & AWS CLOUD

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026–2027)  
> **Đề tài:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:** Đào Đức Thịnh (`23521495` — Chủ nhiệm đề tài), Nguyễn Bá Thiện (`23521480`)  
> **Link project gốc (Upstream Plane HQ):** https://github.com/makeplane/plane *(Plane v1.5.0 Community Edition)*  
> **Link kho lưu trữ triển khai đồ án (GitOps & IaC):** https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform  
> **Môi trường Cloud:** Amazon Web Services — Region `us-east-1` (AWS Academy Learner Lab)

---

## 1. Tóm tắt tổng quan (Executive Summary)

- **Mục tiêu:** Tự chủ xây dựng và vận hành nền tảng triển khai ứng dụng microservices thực tế (**Plane v1.5.0**, phát triển từ project gốc `makeplane/plane`) trên **Amazon EKS** theo chuẩn Cloud-Native, DevSecOps và GitOps.
- **Phạm vi công việc:** Thực hiện từ bước thiết kế mạng Multi-AZ VPC, khởi tạo cụm **Amazon EKS (`v1.35`)**, dịch vụ dữ liệu quản lý (**RDS PostgreSQL 16**, **Amazon S3**, **Amazon ECR**, **AWS Secrets Manager**), cài đặt **EBS CSI**, **NGINX Ingress (NLB)**, **cert-manager (HTTPS Let's Encrypt)**, **External Secrets Operator**, **ArgoCD**, bộ giám sát **PLG (Prometheus–Loki–Grafana)** đến tích hợp **AIOps (Gemini AI + Telegram)**.
- **Kết quả đạt được:** Vận hành đồng bộ đủ **8 microservices** của Plane và **15 pods** thuộc hệ thống PLG/AIOps trên cụm EKS 4 nodes; chứng chỉ HTTPS hợp lệ; cảnh báo sự cố phân tích qua Gemini AI gửi về Telegram hoạt động End-to-End; kiểm chứng `HPA` tự co giãn `2 → 5` pods và chịu lỗi không gián đoạn (`17/17 HTTP 200`), đồng thời chuẩn hóa toàn bộ quy trình thành mã Terraform/PowerShell và dọn sạch `84` tài nguyên AWS sau kiểm thử.

---

## 2. Kiến trúc & Môi trường triển khai

### 2.1. Sơ đồ mô hình chức năng & luồng nghiệp vụ ứng dụng Plane


```mermaid
flowchart TB
    subgraph USERS["Nhóm Người dùng"]
        direction LR
        PM["Quản lý Dự án (PM / PO)"]
        DEV["Kỹ sư Phát triển (Dev / DevOps)"]
        QA["Kỹ sư Kiểm thử (QA / Tester)"]
    end

    subgraph APP_FEATURES["Phân hệ Nghiệp vụ Plane v1.5.0"]
        direction LR
        FEAT_WEB["Kanban Boards, Issues, Cycles, Modules"]
        FEAT_DOCS["Pages & Public Spaces (/spaces)"]
        FEAT_ADMIN["Instance Setup & God Mode (/god-mode)"]
        FEAT_RT["Cộng tác thời gian thực (WebSocket)"]
    end

    subgraph MICROSERVICES["Tầng Thực thi Microservices (Amazon EKS Pods)"]
        direction TB
        SVC_WEB["plane-frontend (Next.js / React Router)"]
        SVC_ADMIN["plane-admin (Admin Portal /god-mode)"]
        SVC_SPACE["plane-space (Public Spaces /spaces)"]
        SVC_LIVE["plane-live (Node.js WebSocket /live)"]
        SVC_API["plane-api (Django ASGI Core /api, /auth)"]
        SVC_WORKER["plane-worker (Celery Async Worker)"]
        SVC_BEAT["plane-beat (Celery Cron Scheduler)"]
        SVC_MIGRATOR["plane-migrator (K8s Job DB Migration)"]
        SVC_REDIS[("plane-redis (Cache & WebSocket Pub/Sub)")]
        SVC_RMQ[("plane-rabbitmq (AMQP Broker + EBS PVC 2Gi)")]
    end

    subgraph DATA_STORAGE["Tầng Lưu trữ Bền vững (AWS Managed Services)"]
        direction LR
        DB[("Amazon RDS PostgreSQL 16 (Private Subnet)")]
        STORAGE["Amazon S3 Bucket (Attachments, Avatars)"]
    end

    USERS -->|HTTPS| SVC_WEB & SVC_ADMIN & SVC_SPACE
    SVC_WEB & SVC_ADMIN & SVC_SPACE --> APP_FEATURES
    FEAT_WEB & FEAT_ADMIN & FEAT_DOCS -->|REST API| SVC_API
    FEAT_RT <-->|WebSocket| SVC_LIVE

    SVC_LIVE <-->|Pub/Sub| SVC_REDIS
    SVC_API <-->|Cache & Session| SVC_REDIS
    SVC_API -->|Enqueue Task| SVC_RMQ
    SVC_BEAT -.->|Schedule Cron| SVC_RMQ
    SVC_RMQ -->|Consume Task| SVC_WORKER

    SVC_MIGRATOR -->|Schema Migrate| DB
    SVC_API -->|Query/Write| DB
    SVC_WORKER -->|Update Async Job| DB
    SVC_API & SVC_WORKER -->|Pre-signed URL & Upload| STORAGE
```

### 2.2. Sơ đồ kiến trúc tổng thể hạ tầng AWS Cloud-Native & GitOps

*(Cập nhật phản ánh chính xác cụm EKS `v1.35`, AWS NLB + NGINX Ingress, `cert-manager`, `External Secrets Operator`, `8` ECR repositories, `EBS CSI Driver` và `Rancher Server`)*

```mermaid
flowchart TB
    subgraph GITOPS["1. Quy trình CI/CD DevSecOps & GitOps"]
        direction TB
        DEV["Kỹ sư DevOps"]
        REPO["GitHub Repo (apps/, k8s/, IAC/)"]
        GHA["GitHub Actions CI (5 Stages: Terraform, Flake8, Trivy, Kustomize, Kubeconform)"]
        ARGO["ArgoCD Controller (Sync-Wave -2 -> 4, Self-Heal)"]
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

        ECR["Amazon ECR (8 Private Repos: IMMUTABLE, scan_on_push)"]

        subgraph PRIV["Private Subnets (10.0.11.0/24 & 10.0.12.0/24)"]
            subgraph EKS["Amazon EKS v1.35 (4 x t3.medium, IMDSv2 HopLimit=2)"]
                INGRESS["NGINX Ingress Controller + cert-manager (Let's Encrypt)"]
                ESO["External Secrets Operator (v1)"]
                EBS_CSI["AWS EBS CSI Driver (StorageClass ebs-gp3)"]
                PLANE_PODS["Namespace plane: 8 Microservices + Redis + RabbitMQ + HPA/PDB/NetPol"]
            end
            RDS[("Amazon RDS PostgreSQL 16 (Private DB Subnet Group, Port 5432)")]
        end

        subgraph MANAGED["AWS Managed Storage & Secrets"]
            S3["Amazon S3 (plane-dev-plane-assets-302913438297)"]
            SECRETS["AWS Secrets Manager (plane-dev/plane-runtime)"]
        end
    end

    USER["Người dùng Internet"] -->|HTTPS sslip.io| NLB
    NLB --> INGRESS
    INGRESS -->|Path Routing| PLANE_PODS
    ARGO -->|Deploy Kustomize| PLANE_PODS
    ECR -.->|Pull Images| PLANE_PODS
    SECRETS -.->|LabRole qua IMDSv2| ESO
    ESO -->|Sync Secret| PLANE_PODS
    EBS_CSI -->|Cấp PVC 2Gi gp3| PLANE_PODS
    PLANE_PODS -->|SQL 5432| RDS
    PLANE_PODS -->|S3 API qua LabRole| S3
    RANCHER -.->|Cattle Agent| EKS
```

### 2.3. Sơ đồ luồng PLG Observability & AIOps Incident Pipeline

```mermaid
flowchart LR
    PODS["Plane Pods & EKS Nodes"] -->|Metrics :9100/:8080/:10254| PROM["Prometheus Server"]
    PODS -->|Container stdout/stderr| PROMTAIL["Promtail DaemonSet (4 Nodes)"]
    PROMTAIL --> LOKI["Loki Log Store"]
    PROM & LOKI --> GRAFANA["Grafana 13.3.2 (Dashboard plane-eks-overview)"]
    PROM -->|Đánh giá 4 PrometheusRules| AM["Alertmanager"]
    AM -->|AlertmanagerConfig Webhook| AIOPS["AIOps Guardian (Python 3.12 + RBAC)"]
    AIOPS -->|Đọc Pods/Events/HPA| K8S_API["Kubernetes API Server"]
    AIOPS -->|Prompt chẩn đoán SRE| GEMINI["Gemini API (gemini-3.5-flash-lite + fallback)"]
    AIOPS -->|Push thông báo| TG["Telegram Bot (@dacn_helper_bot)"]
    AIOPS -->|Web Dashboard & Metrics| AI_WEB["https://aiops.<NLB_IP>.sslip.io"]
```

### 2.4. Bảng tổng hợp thành phần & thông số cấu hình

| Lớp | Công cụ / Dịch vụ | Thông số cấu hình thực tế | File tham chiếu |
| :--- | :--- | :--- | :--- |
| **IaC & Scripts** | Terraform `v1.16.4`, PowerShell | 8 Terraform modules (`network`, `security`, `edge`, `eks`, `rds`, `s3-plane`, `ecr`, `secrets`); node group `4` `t3.medium` (`min=2`, `max=5`), IMDSv2 `HopLimit=2`. | [main.tf](IAC/infra/envs/dev/main.tf) |
| **GitOps & K8s** | Kustomize, ArgoCD, `kubectl v1.36.1` | Kustomize `base` + `overlays/aws-eks`; ArgoCD Sync-Wave `-2` → `4`, `ServerSideApply=true`, `ignoreDifferences` trên `/spec/replicas`. | [application.yaml](k8s/99-argocd/application.yaml) |
| **Routing & TLS** | `ingress-nginx`, `cert-manager v1.21.3` | 1 AWS NLB cho Plane & AIOps; domain `sslip.io` với `ClusterIssuer/letsencrypt-prod` (HTTP-01), bật `ssl-redirect: "true"`. | [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml) |
| **Persistence & Secrets** | `aws-ebs-csi-driver`, ESO `v2.15.0` | `StorageClass/ebs-gp3` mặc định, PVC `2Gi` cho RabbitMQ (`Recreate`); ESO v1 sync 11 keys từ `plane-dev/plane-runtime` vào `plane-secret`. | [external-secret.yaml](k8s/overlays/aws-eks/external-secret.yaml) |
| **Resilience** | HPA v2, PDB, NetworkPolicy | `plane-api` (`2–5` @ 75% CPU), `plane-frontend` (`2–5` @ 70% CPU), `plane-live` (`2–4` @ 75% CPU); `PDB minAvailable=1`; khóa ingress Redis/RabbitMQ. | [hpa.yaml](k8s/base/05-resilience/hpa.yaml), [network-policy.yaml](k8s/base/05-resilience/network-policy.yaml) |
| **Observability** | `kube-prometheus-stack`, `loki-stack` | Prometheus (`retention: 24h`, `15s`), Grafana (`13.3.2`, LoadBalancer), Loki (`48h`, `isDefault: false`), Promtail DaemonSet, 7-panel Dashboard, 4 Alert rules. | [monitoring-values.yaml](k8s/addons/monitoring-values.yaml), [loki-values.yaml](k8s/addons/loki-values.yaml) |
| **AIOps** | `aiops-guardian` (Python 3.12) | ClusterRole read-only; Gemini `gemini-3.5-flash-lite` (fallback `gemini-flash-lite-latest`, `gemini-2.5-flash-lite` + rule engine); Telegram Bot `@dacn_helper_bot`; `aiops-secrets` tạo ngoài Git. | [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml) |
| **CI/CD (IaC & GitOps CI)** | GitHub Actions | Không build image từ `apps/`; kiểm chuẩn `IAC/` (`terraform fmt/validate`), `k8s/` (`Kustomize + Kubeconform + YAML addons`), quét cấu hình `Trivy` (`skip-dirs: apps`), lint cú pháp `apps/api` (`flake8`), và chỉ sync/quét CVE 8 image `makeplane/*` sang ECR + bump tag `[skip ci]` khi bật `sync_ecr=true`. | [ci-cd.yml](.github/workflows/ci-cd.yml) |

---

## 3. Quy trình thực hiện & Kết quả

Quá trình triển khai được tôi thực hiện tuần tự từng phần từ hạ tầng mạng AWS, cụm Kubernetes, cơ sở dữ liệu, phần mềm Plane cho tới giám sát và cảnh báo AIOps, rồi chuẩn hóa lại thành mã nguồn IaC/GitOps để dễ dàng tái lập.

### 3.1. Các bước tự tay thực hiện từng phần

1. **Phần 1 — Chuẩn bị tài khoản AWS và mạng riêng (VPC):**
   - Kết nối AWS CLI bằng phiên làm việc tạm thời của AWS Learner Lab và xác nhận đúng tài khoản (`302913438297`, region `us-east-1`).
   - Tự tạo mạng VPC (`10.0.0.0/16`) trải trên 2 vùng sẵn sàng (`us-east-1a`, `us-east-1b`) gồm **2 Public Subnets** (đặt bộ cân bằng tải hướng ra Internet và NAT Gateway) và **2 Private Subnets** (chứa các máy chủ EKS Worker Node và cơ sở dữ liệu để cách ly khỏi Internet).
   - Gắn nhãn (`tag`) phân loại Public/Private Subnet để AWS biết nơi đặt Load Balancer khi Kubernetes yêu cầu cấp phát địa chỉ công khai.

2. **Phần 2 — Tạo cụm Kubernetes (Amazon EKS `1.35`) và dàn máy chủ Worker Nodes:**
   - Tạo cụm **EKS `plane-dev-eks`** phiên bản Kubernetes `1.35` dùng vai trò quyền **`LabRole`**, cho phép quản trị từ xa và gắn vào cả 4 subnets đã tạo.
   - Khởi tạo nhóm máy chủ **4 nodes `t3.medium`** chạy Amazon Linux 2023 nằm hoàn toàn trong Private Subnets để đảm bảo đủ tài nguyên chạy đồng thời Plane, hệ thống giám sát và các thành phần bổ trợ.
   - Tăng giới hạn chuyển tiếp Metadata (`HopLimit = 2`) trên các Worker Nodes để những Pod chạy bên trong có thể mượn quyền `LabRole` giao tiếp với dịch vụ AWS (như đọc Secret hay tạo ổ đĩa).
   - Kết nối công cụ `kubectl` từ máy cá nhân vào cụm và kiểm tra cả 4 nodes đều ở trạng thái `Ready`.

3. **Phần 3 — Tạo dịch vụ lưu trữ, Secrets và đưa 8 Docker Images lên AWS ECR:**
   - Khởi tạo cơ sở dữ liệu **RDS PostgreSQL 16** đặt trong mạng nội bộ (chỉ mở cổng `5432` cho cụm EKS truy cập), một **Amazon S3 bucket** chặn truy cập công khai để lưu tệp đính kèm, và cấu hình **AWS Secrets Manager** (`plane-dev/plane-runtime`) chứa chuỗi kết nối DB, RabbitMQ và khóa bảo mật.
   - Tạo thêm một máy chủ EC2 riêng cài **Rancher Server** để quản lý tập trung cụm EKS qua giao diện web.
   - Tạo **8 kho lưu trữ ECR riêng tư**, kéo 5 image gốc `v1.5.0` từ project Plane gốc (`makeplane/*`), rồi gắn thẻ và đẩy lên đủ 8 image trên ECR (trong đó 4 dịch vụ backend gồm API, Worker, Beat và Migrator dùng chung mã nguồn `plane-backend` với câu lệnh khởi chạy riêng).

4. **Phần 4 — Cài đặt thành phần nền, chứng chỉ HTTPS và triển khai Plane bằng ArgoCD:**
   - Cài đặt các thành phần thiết yếu cho cụm: **AWS EBS CSI Driver** (tạo ổ cứng lưu dữ liệu cho RabbitMQ), **Metrics Server**, **NGINX Ingress Controller** (tạo AWS Load Balancer lấy IP công khai), **cert-manager** (tự động cấp chứng chỉ HTTPS Let's Encrypt qua tên miền `sslip.io`) và **External Secrets Operator** (đồng bộ mật khẩu từ AWS vào Kubernetes).
   - Cập nhật địa chỉ IP công khai mới nhận được vào các file cấu hình Ingress trong repo và đẩy lên nhánh `main` của GitHub.
   - Cài đặt **ArgoCD** và đăng ký `Application` trỏ về thư mục cấu hình trên GitHub ([application.yaml](k8s/99-argocd/application.yaml)) để ArgoCD tự kéo toàn bộ 8 microservices của Plane lên cụm theo đúng thứ tự phụ thuộc (tạo Config/Secret và RabbitMQ trước, chạy Migration DB xong mới mở API và giao diện).

5. **Phần 5 — Cài đặt giám sát PLG, cảnh báo AI (AIOps) và kết nối Rancher:**
   - Cài đặt bộ giám sát **Prometheus + Grafana** ([monitoring-values.yaml](k8s/addons/monitoring-values.yaml)) và bộ thu thập nhật ký **Loki** ([loki-values.yaml](k8s/addons/loki-values.yaml)), sau đó nạp sẵn bảng theo dõi trực quan (Dashboard) và bộ quy tắc cảnh báo ([plane-alerts.yaml](k8s/addons/plane-alerts.yaml)).
   - Nạp trực tiếp API Key của **Gemini** và Token **Telegram Bot** từ máy cá nhân lên cụm (không đưa khóa bí mật lên Git), rồi triển khai dịch vụ **AIOps Guardian** để nhận cảnh báo từ Prometheus, nhờ AI phân tích nguyên nhân bằng tiếng Việt và gửi về Telegram.
   - Truy cập giao diện **Rancher Server** để kết nối quản lý cụm `plane-dev-eks`.
   - Cuối cùng, tổng hợp toàn bộ thao tác thủ công trên thành bộ mã Terraform ([IAC/](IAC)) và các script PowerShell ([setup-eks-addons.ps1](scripts/setup-eks-addons.ps1), [cleanup-eks.ps1](scripts/cleanup-eks.ps1)) để có thể dựng lại hoặc dọn sạch môi trường nhanh chóng.

### 3.2. Các lỗi thực tế gặp phải & Cách khắc phục khi tự triển khai

| Tình huống lỗi gặp phải | Nguyên nhân | Cách khắc phục |
| :--- | :--- | :--- |
| **Load Balancer không tạo được đủ 2 vùng mạng** | Khi gắn nhãn cho Public Subnet trên AWS Console bị dư dấu cách ở cuối tên nhãn (`"kubernetes.io/role/elb "`). | Xóa nhãn bị sai và nhập lại chính xác để NLB hoạt động trên cả 2 vùng `us-east-1a` và `us-east-1b`. |
| **Pod quản lý ổ cứng (`ebs-csi-controller`) bị lỗi quyền** | Gắn nhầm cấu hình IRSA yêu cầu OIDC, trong khi tài khoản AWS Learner Lab không cho tạo OIDC Provider. | Cài lại add-on không dùng IRSA để Pod dùng trực tiếp quyền của Node (`LabRole`) thông qua `HopLimit = 2`. |
| **Job nâng cấp DB (`plane-migrator`) hết RAM và bị kẹt khi xóa** | RAM giới hạn `512Mi` không đủ lúc tạo bảng dữ liệu; khi xóa thủ công lại bị kẹt móc chờ (`finalizer`) của ArgoCD. | Tăng RAM lên `1024Mi`, dọn bảng dữ liệu bị tạo dở trên RDS và gỡ `finalizer` để ArgoCD chạy lại Job thành công. |
| **Grafana khởi động lỗi vì xung đột nguồn dữ liệu mặc định** | Cả Prometheus và Loki đều tự nhận làm nguồn dữ liệu mặc định (`isDefault: true`). | Chỉnh `isDefault: false` cho Loki trong [loki-values.yaml](k8s/addons/loki-values.yaml), nâng cấp lại Helm chart và đặt lại mật khẩu Grafana. |
| **Lỗi font tiếng Việt khi cập nhật cấu hình qua PowerShell** | Script đọc/ghi file theo bảng mã mặc định của Windows làm hỏng comment tiếng Việt trong file YAML. | Chuẩn hóa script [setup-eks-addons.ps1](scripts/setup-eks-addons.ps1) đọc/ghi đúng chuẩn `UTF-8` không BOM. |

### 3.3. Kết quả đạt được

- **Hệ thống Plane hoạt động hoàn chỉnh với HTTPS:**
  - ArgoCD đồng bộ thành công ở trạng thái **`Synced | Healthy`**: `12/12` Pods trong namespace `plane` chạy ổn định, Job cập nhật cơ sở dữ liệu hoàn tất, ổ đĩa RabbitMQ (`2Gi`) gắn thành công.
  - Chứng chỉ HTTPS Let's Encrypt hợp lệ (`READY = True`); mọi truy cập HTTP tự động chuyển hướng sang HTTPS; các đường dẫn chính (`/`, `/god-mode/`, `/spaces/`, `/api/instances/`, `/live/health`) đều phản hồi **`HTTP 200`**.
  - Tính năng tải tệp lên **Amazon S3** qua `LabRole` hoạt động thông suốt (kiểm tra thực tế bằng cách tải lên ảnh `.jpg` `157,599 bytes` trong workspace `uit`, project `lamdah`).
- **Giám sát PLG, Rancher & Cảnh báo AIOps End-to-End:**
  - `15/15` Pods trong namespace `monitoring` hoạt động ổn định; Grafana hiển thị đầy đủ thông số CPU/RAM từ Prometheus và log hệ thống từ Loki; Rancher kết nối quản lý cụm ở trạng thái `active`.
  - Gửi thử cảnh báo giả lập tới `AIOps Guardian` trả về `{"status":"analyzed"}`, **Gemini AI (`gemini-3.5-flash-lite`)** phân tích nguyên nhân bằng tiếng Việt và gửi thông báo thành công về Telegram Bot.
- **Tự động co giãn & Tự phục hồi (HPA & Chaos Self-Healing):**
  - **Tự động co giãn (`HPA`):** Khi mô phỏng `80` người dùng truy cập đồng thời ([load-test-k6.js](scripts/load-test-k6.js)), `HPA` tự động tăng số Pod `plane-api` từ **`2 → 4 → 5` Pods** để chia tải.
  - **Tự phục hồi (`Zero-downtime`):** Khi xóa đột ngột Pod `plane-api` đang phục vụ ([run-resilience-tests.ps1](scripts/run-resilience-tests.ps1)), Kubernetes tự khởi tạo Pod thay thế và toàn bộ **`17/17` truy vấn liên tục đều trả về `HTTP 200`** (không gián đoạn dịch vụ).
- **Dọn dẹp sạch tài nguyên AWS sau kiểm thử:**
  - Chạy [cleanup-eks.ps1](scripts/cleanup-eks.ps1) kết hợp `terraform destroy` để gỡ bỏ hoàn toàn **`84` tài nguyên AWS** (EKS, RDS, EC2, Load Balancer, ổ đĩa, EIP, VPC, ECR, Secrets Manager), không để phát sinh chi phí dư thừa.
