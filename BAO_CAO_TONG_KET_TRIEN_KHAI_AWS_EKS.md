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
- **Kết quả đạt được:** Vận hành đồng bộ đủ **8 microservices** của Plane và **15 pods** thuộc hệ thống PLG/AIOps trên cụm EKS 4 nodes; chứng chỉ HTTPS hợp lệ; cảnh báo sự cố phân tích qua Gemini AI gửi về Telegram hoạt động End-to-End; kiểm chứng `HPA` co giãn `2 → 5` pods, chịu lỗi `Zero-downtime` (`17/17 HTTP 200`), đồng thời chuẩn hóa toàn bộ quy trình thành mã Terraform/PowerShell và dọn sạch `84` tài nguyên AWS sau kiểm thử.

---

## 2. Kiến trúc & Môi trường triển khai

### 2.1. Sơ đồ mô hình chức năng & luồng nghiệp vụ ứng dụng Plane

*(Kế thừa và cập nhật từ bản thuyết minh kiến trúc theo thực tế triển khai đủ 8 microservices, RabbitMQ Broker và Amazon RDS PostgreSQL 16)*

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
| **CI/CD** | GitHub Actions | 5 stages: `terraform-ci` → `devsecops-scan` (Flake8 + Trivy) → `k8s-gitops-validate` (Kustomize + Kubeconform) → `ecr-sync-and-scan` → `gitops-bump`. | [ci-cd.yml](.github/workflows/ci-cd.yml) |

---

## 3. Quy trình thực hiện & Kết quả

Quá trình triển khai được tôi thực hiện tuần tự từng lớp từ hạ tầng AWS, đóng gói image, cấu hình Kubernetes đến giám sát AIOps, đồng thời chuẩn hóa lại thành mã nguồn IaC/GitOps để đảm bảo khả năng tái lập nhất quán.

### 3.1. Các bước tự tay thực hiện từng phần

1. **Phần 1 — Khởi tạo mạng VPC Multi-AZ & Xác thực AWS Learner Lab:**
   - Nạp thông tin phiên STS (`aws_access_key_id`, `aws_secret_access_key`, `aws_session_token`) vào `$HOME\.aws\credentials` và kiểm tra danh tính qua `aws sts get-caller-identity` (`Account: 302913438297`, region `us-east-1`).
   - Khởi tạo VPC `10.0.0.0/16` qua 2 Availability Zones (`us-east-1a`, `us-east-1b`), bật `Enable DNS hostnames` & `Enable DNS resolution`, tách 2 Public Subnets (chứa NLB/NAT) và 2 Private Subnets (chứa Worker Nodes và RDS).
   - Gắn thủ công các tag điều phối load balancer của EKS lên subnets: `kubernetes.io/role/elb = 1` cho 2 Public Subnets, `kubernetes.io/role/internal-elb = 1` cho 2 Private Subnets và `kubernetes.io/cluster/plane-dev-eks = shared`.

2. **Phần 2 — Khởi tạo cụm Amazon EKS (`1.35`), Managed Node Group & Cấu hình IMDSv2:**
   - Tạo EKS Cluster `plane-dev-eks` phiên bản **Kubernetes `1.35`** (thuộc nhóm *Standard Support* để tối ưu chi phí Lab), chọn `Cluster IAM role` là **`LabRole`**, chế độ xác thực `EKS API and ConfigMap`, mở đồng thời `Public and private` endpoint và chọn đủ 4 subnets.
   - Tạo Managed Node Group `plane-dev-ng-v2` sử dụng AMI `Amazon Linux 2023`, **`4` node `t3.medium`** đặt hoàn toàn trong **2 Private Subnets** (đảm bảo tổng `4 × 17 = 68` pod slots cho toàn bộ Plane + PLG + Add-ons).
   - Điều chỉnh thông số EC2 Instance Metadata trên cả 4 Worker Nodes từ mặc định `HopLimit = 1` lên **`HttpPutResponseHopLimit = 2`**, giúp container bên trong Pod có thể gọi IMDSv2 sử dụng quyền `LabRole` cho External Secrets Operator, EBS CSI và S3 SDK.
   - Chạy `aws eks update-kubeconfig --region us-east-1 --name plane-dev-eks` để kết nối `kubectl` và xác nhận `4/4` nodes đạt trạng thái `Ready`.

3. **Phần 3 — Triển khai Stateful Services, Registry & Đồng bộ 8 Docker Images:**
   - Tạo Security Group `plane-dev-sg-rds` chỉ cho phép cổng **`5432`** từ Cluster Security Group của EKS; tạo Private DB Subnet Group và khởi tạo **RDS PostgreSQL 16** (`db.t3.micro`, `20GiB gp3`, `Public access: No`, DB khởi tạo tên `plane`).
   - Tạo **Amazon S3 bucket** `plane-dev-plane-assets-302913438297` (chặn truy cập public) và **8 Amazon ECR Private Repositories** (`plane-dev/plane-*`, bật `IMMUTABLE` và `scan_on_push`).
   - Khai báo Secret JSON `plane-dev/plane-runtime` (11 keys gồm `DATABASE_URL`, `AMQP_URL`, `SECRET_KEY`, `LIVE_SERVER_SECRET_KEY`, thông tin RDS và RabbitMQ) trên **AWS Secrets Manager**; khởi chạy thêm EC2 `plane-dev-rancher` cài Docker `rancher/rancher:latest`.
   - Đăng nhập Docker vào ECR bằng `aws ecr get-login-password | docker login`, thực hiện `docker pull` 5 image gốc `makeplane/*:v1.5.0` từ project gốc (`plane-backend`, `plane-frontend`, `plane-admin`, `plane-space`, `plane-live`), sau đó `docker tag` và `docker push` lên đủ 8 repo ECR (trong đó `plane-api`, `plane-worker`, `plane-beat`, `plane-migrator` dùng chung mã nguồn `plane-backend` với 4 entrypoint riêng biệt).

4. **Phần 4 — Cài đặt EKS Add-ons, HTTPS TLS & Triển khai GitOps ArgoCD:**
   - Cài đặt **AWS EBS CSI Driver** (`aws eks create-addon --addon-name aws-ebs-csi-driver`, không gắn IRSA để sử dụng Node `LabRole`) và apply `StorageClass/ebs-gp3` mặc định.
   - Cài đặt **Metrics Server**, **NGINX Ingress Controller** (cấu hình tạo AWS NLB Internet-facing, nhận địa chỉ DNS/IP Public mới) và **cert-manager** (`--set crds.enabled=true`) kèm `ClusterIssuer/letsencrypt-prod`.
   - Cập nhật IP NLB vào tên miền `sslip.io` trong [config-patch.yaml](k8s/overlays/aws-eks/config-patch.yaml), [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml) và [aiops-ingress.yaml](k8s/addons/aiops-ingress.yaml), commit lên nhánh `main`.
   - Cài đặt **External Secrets Operator** và **ArgoCD**, sau đó apply [application.yaml](k8s/99-argocd/application.yaml) để ArgoCD tự động triển khai toàn bộ hệ thống Plane theo đúng thứ tự Sync-Wave `-2 → 4`.

5. **Phần 5 — Cài đặt PLG Observability, AIOps Guardian & Kết nối Rancher:**
   - Cài đặt `kube-prometheus-stack` ([monitoring-values.yaml](k8s/addons/monitoring-values.yaml)) và `loki-stack` ([loki-values.yaml](k8s/addons/loki-values.yaml)); nạp ConfigMap datasource Loki, Dashboard 7 panels ([plane-grafana-dashboard.yaml](k8s/addons/plane-grafana-dashboard.yaml)) và 4 `PrometheusRule` ([plane-alerts.yaml](k8s/addons/plane-alerts.yaml)).
   - Nạp secret nhạy cảm `aiops-secrets` (`GEMINI_API_KEY`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`) trực tiếp qua CLI bằng `--dry-run=client -o yaml | kubectl apply -f -` (tuyệt đối không lưu key vào Git), rồi apply `AlertmanagerConfig`, `aiops-guardian` và `aiops-ingress`.
   - Truy cập Rancher Web Dashboard, đặt mật khẩu quản trị và thực hiện Import cụm `plane-dev-eks` thông qua `cattle-cluster-agent`.
   - Đóng gói và kiểm chuẩn toàn bộ quy trình thủ công trên vào thư mục [IAC/](IAC) cùng 2 script [setup-eks-addons.ps1](scripts/setup-eks-addons.ps1) và [cleanup-eks.ps1](scripts/cleanup-eks.ps1).

### 3.2. Các lỗi thực tế gặp phải & Cách khắc phục khi tự triển khai

| Tình huống lỗi gặp phải | Phân tích nguyên nhân | Biện pháp xử lý |
| :--- | :--- | :--- |
| **Tag subnet Public bị dư dấu cách (`"kubernetes.io/role/elb "`)** | Nhập tay trên AWS Console bị dư khoảng trắng ở cuối key tag làm NLB không nhận đủ 2 AZ. | Xóa tag sai và tạo lại đúng `"kubernetes.io/role/elb"` = `"1"`, xác nhận NLB chạy đủ trên `us-east-1a` & `us-east-1b`. |
| **`ebs-csi-controller` `CrashLoopBackOff` (`InvalidIdentityToken`)** | Truyền `--service-account-role-arn LabRole` khiến EKS gắn annotation IRSA yêu cầu OIDC, nhưng AWS Learner Lab chặn OIDC Provider. | Cài lại add-on không truyền `--service-account-role-arn` để pod dùng Node IAM Role qua IMDSv2 (`HopLimit=2`), `plane-rabbitmq-pvc` chuyển `Bound`. |
| **`plane-migrator` lỗi `relation "asset_entity_type_idx" already exists` & kẹt `Terminating`** | Migration `0103` (`atomic = False`) hết RAM ở mức `512Mi` tạo dở index trên RDS; xóa Job thủ công lúc ArgoCD sync gây deadlock với `argocd.argoproj.io/hook-finalizer`. | Nâng RAM limit `plane-migrator` lên `1024Mi`; chạy Pod tạm `postgres:16-alpine` dọn index dở trên RDS; patch gỡ `finalizers` (`null`) để ArgoCD tạo Job mới chạy `1/1 Completed`. |
| **Grafana `CrashLoopBackOff` (`Only one datasource... default`)** | Chart `loki-stack` mặc định đặt `loki.isDefault: true`, đụng với Prometheus datasource cũng đặt `isDefault: true`. | Bổ sung `isDefault: false` vào [loki-values.yaml](k8s/addons/loki-values.yaml), `helm upgrade loki` và reset mật khẩu admin Grafana bằng `grafana cli`. |
| **Lệch bảng mã UTF-8 trong patch Kustomize** | PowerShell `Get-Content -Raw` đọc theo Windows-1252 làm hỏng comment tiếng Việt trong `ingress-tls-patch.yaml`, khiến `kustomize build` lỗi ở ArgoCD. | Chuẩn hóa đọc/ghi UTF-8 no-BOM trong [setup-eks-addons.ps1](scripts/setup-eks-addons.ps1) và khôi phục encoding cho [ingress-tls-patch.yaml](k8s/overlays/aws-eks/ingress-tls-patch.yaml). |
| **Màn hình `/god-mode` xoay khi mở bằng `http://` & API Gemini `404`/`503`** | Truy cập `http://` không chuyển hướng sang `https://` gây lệch cookie bảo mật; API key Gemini mới không hỗ trợ `gemini-2.5-flash`. | Bật `ssl-redirect: "true"` trên Ingress (`HTTP 308 → HTTPS`); nâng cấp [aiops-guardian.yaml](k8s/addons/aiops-guardian.yaml) dùng `gemini-3.5-flash-lite` kèm danh sách model fallback. |

### 3.3. Kết quả kiểm chứng & Đánh giá định lượng

- **Vận hành GitOps, Microservices & HTTPS (Kiểm chứng trên EKS `v1.35.9`):**
  - ArgoCD Application `plane-platform` đạt **`Synced | Healthy`**: `12/12` Pods trong namespace `plane` trạng thái `Running`, `plane-migrator` `Completed`, `plane-rabbitmq-pvc` (`2Gi ebs-gp3`) **`Bound`**.
  - `plane-tls-cert` và `aiops-tls-cert` đạt **`READY = True`**; truy cập HTTP chuyển hướng **`308`** sang HTTPS; cả 5 route `/`, `/god-mode/`, `/spaces/`, `/api/instances/`, `/live/health` phản hồi **`HTTP 200`**.
  - Lưu trữ S3 hoạt động thông suốt qua `LabRole` (kiểm chứng upload file ảnh `.jpg` kích thước `157,599 bytes` trong workspace `uit`, project `lamdah`).
- **PLG Observability, Rancher & AIOps End-to-End:**
  - `15/15` Pods trong namespace `monitoring` chạy ổn định (`0` restarts), Grafana (`13.3.2`) đăng nhập `200 OK` hiển thị đầy đủ metrics Prometheus & logs Loki từ 4 nodes; Rancher Server kết nối cụm `plane-dev-eks` trạng thái `active` (và test login `200 OK` sau reset password).
  - Bắn thử alert `PlaneHighCPUUsage` qua `POST /webhook/alertmanager` tới AIOps Guardian trả về `{"status":"analyzed"}`, sinh chẩn đoán tiếng Việt từ `[Gemini AI (gemini-3.5-flash-lite)]` và gửi thành công tới Telegram Bot (`[aiops] Telegram alert sent`).
- **Hiệu năng chịu tải & Tự phục hồi (theo chiến dịch kiểm thử [load-test-k6.js](scripts/load-test-k6.js) & [run-resilience-tests.ps1](scripts/run-resilience-tests.ps1)):**
  - **HPA Stress Test (`80 VUs`):** CPU `plane-api` tăng từ `3%` lên `312%/75%`, HPA tự động nhân bản `plane-api` từ **`2 → 4 → 5` Pods**.
  - **Benchmark (`40 VUs / 30s`):** Đạt thông lượng **`4,012 requests` (`~131.2 req/s`)**, độ trễ **`p(95) = 273.81ms`**.
  - **Chaos Self-Healing Test:** Xóa đột ngột Pod `plane-api` đang phục vụ trong khi gửi request liên tục tới NLB, ghi nhận **`17/17` requests trả `HTTP 200` (`0%` lỗi — Zero-downtime)**.
- **Dọn dẹp & Bảo toàn ngân sách Lab:**
  - Chạy [cleanup-eks.ps1](scripts/cleanup-eks.ps1) gỡ sạch ArgoCD App, PVCs, Helm releases và AWS LoadBalancers trước khi thực thi `terraform destroy`: hủy trọn vẹn **`84` tài nguyên AWS**, xác nhận hậu kiểm `EKS`, `RDS`, `EC2`, `ELBv2/ELBv1`, `Volumes`, `EIPs`, `VPCs`, `ECR`, `Secrets` đều trống hoàn toàn.
