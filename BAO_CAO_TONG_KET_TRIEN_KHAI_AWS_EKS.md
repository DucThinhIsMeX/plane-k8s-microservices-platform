# BÁO CÁO TỔNG KẾT QUÁ TRÌNH XÂY DỰNG VÀ TRIỂN KHAI NỀN TẢNG VẬN HÀNH MICROSERVICES TRÊN KUBERNETES & AWS CLOUD-NATIVE

> **Học phần:** NT114.R11 - Đồ án chuyên ngành (HK1, Năm học 2026 - 2027)  
> **Đề tài chính thức:** Nghiên cứu và xây dựng nền tảng vận hành ứng dụng microservices trên Kubernetes *(Building a Platform for Deploying and Operating Microservices on Kubernetes)*  
> **Giảng viên hướng dẫn:** ThS. Văn Thiên Luân  
> **Sinh viên thực hiện:**  
> 1. **Đào Đức Thịnh** - MSSV: `23521495` *(Chủ nhiệm đề tài)*  
> 2. **Nguyễn Bá Thiện** - MSSV: `23521480`  
> **Kho lưu trữ dự án:** [https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform](https://github.com/DucThinhIsMeX/plane-k8s-microservices-platform)  
> **Môi trường triển khai:** AWS Cloud (`us-east-1` - AWS Academy Learner Lab)

---

## 1. TỔNG QUAN TIẾN TRÌNH PHÁT TRIỂN DỰ ÁN (TỪ ĐẦU ĐẾN HIỆN TẠI)

Dự án được phát triển và hoàn thiện qua **4 cột mốc kiến trúc lớn**, liên tục cải tiến theo góp ý của Giảng viên hướng dẫn để tối đa hóa việc tận dụng các dịch vụ đám mây gốc (AWS Native Managed Services) và đầu tư chiều sâu vào **hướng triển khai – vận hành – tự động hóa**:

| Giai đoạn | Nội dung cốt lõi | Giá trị kỹ thuật đạt được |
| :--- | :--- | :--- |
| **Giai đoạn 1: Nền tảng thử nghiệm ban đầu** | Triển khai ứng dụng mẫu *Stan's Robot Shop* trên cụm Kubernetes tự dựng (K3s trên EC2) bằng Terraform + Ansible. | Nắm vững cơ chế Cluster nội bộ, Ansible automation, Rancher Local Path Provisioner và RollingUpdate cơ bản. |
| **Giai đoạn 2: Chuyển đổi sang ứng dụng thực tế Plane (`v1.5.0`)** | Thay thế ứng dụng mẫu bằng hệ thống quản trị dự án mã nguồn mở **Plane** (`makeplane/plane`) với kiến trúc microservices đa ngôn ngữ (Python Django ASGI, Node.js WebSocket, React Router/Caddy, Celery Worker & Beat). | Giải quyết bài toán triển khai ứng dụng doanh nghiệp thực tế có WebSocket realtime, background job queues và tách biệt dữ liệu. |
| **Giai đoạn 3: Chuẩn hóa 100% AWS Native Cloud Stack** | Tiếp thu góp ý của GVHD: loại bỏ mô hình tự cài đặt DB/Storage thủ công trên EC2, chuyển toàn bộ sang dịch vụ được quản lý bởi AWS (**Amazon EKS v1.31**, **RDS PostgreSQL 16.11**, **S3**, **ECR**, **Secrets Manager**). | Áp dụng triệt để kiến trúc **Decoupled (Tách biệt Stateless và Stateful)**, Multi-AZ High Availability và bảo mật không lộ mật khẩu. |
| **Giai đoạn 4: Đầu tư tối đa vào Triển khai, GitOps, Observability & Stress Testing** | Nâng cấp cấu trúc **Kustomize (`base` + `overlays`)**, **External Secrets Operator**, **CI/CD DevSecOps 5 giai đoạn**, **ArgoCD Sync-Wave**, **Prometheus + Grafana**, **Rancher UI**, và kiểm thử **k6 Stress Test + Chaos Self-Healing**. | Hệ thống vận hành tự động khép kín, tự co giãn (HPA `2 → 5` pods), tự phục hồi không gián đoạn (`0%` lỗi) và có số liệu đo kiểm định lượng rõ ràng. |

---

## 2. KIẾN TRÚC HẠ TẦNG ĐÁM MÂY (INFRASTRUCTURE AS CODE - TERRAFORM)

Toàn bộ hạ tầng được định nghĩa 100% dưới dạng mã trong [IAC/](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/IAC) với mô hình tách module (`network`, `security`, `edge`, `eks`, `rds`, `s3-plane`, `ecr`, `secrets`):

```text
AWS VPC (10.0.0.0/16) — Multi-AZ (us-east-1a & us-east-1b)
│
├── Public Subnets (Tag: kubernetes.io/role/elb = 1)
│   ├── AWS Network Load Balancers (Plane Web/API, ArgoCD UI, Grafana UI)
│   ├── Edge EC2 t3.small (Bastion SSH + NAT Instance với iptables MASQUERADE)
│   └── Rancher Server EC2 t3.medium (Quản trị trực quan cụm EKS)
│
└── Private Subnets (10.0.11.0/24 & 10.0.12.0/24 — Không có IP Public)
    ├── Amazon EKS v1.31 Managed Node Group (t3.medium, IMDSv2 hop_limit=2)
    └── Amazon RDS PostgreSQL 16.11 (gp3 20GB, Private DB Subnet Group, Auto-Backup)

Dịch vụ AWS dùng chung & Bảo mật:
• Amazon S3 Gateway Endpoint: Kéo image ECR & lưu tệp S3 qua mạng nội bộ AWS (miễn phí NAT)
• Amazon ECR: 7 Private Repositories (scan_on_push = true, IMMUTABLE tags, Lifecycle 15 images)
• AWS Secrets Manager: Lưu tập trung Secret 'plane-dev/plane-runtime' (password sinh ngẫu nhiên 24-50 ký tự)
```

### Các bài toán kỹ thuật khó đã giải quyết trong môi trường AWS Learner Lab:
1. **Xử lý giới hạn SCP S3 Object Lock:** Policy của AWS Learner Lab chặn API `s3:GetBucketObjectLockConfiguration`. Đã triển khai quản lý S3 qua `terraform_data` + AWS CLI trong [s3-plane/main.tf](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/IAC/infra/modules/s3-plane/main.tf) kèm cơ chế auto-cleanup khi `terraform destroy`.
2. **Định tuyến NAT Multi-AZ cho Worker Node:** Mở dải `10.0.0.0/16` trong [security/main.tf](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/IAC/infra/modules/security/main.tf) và kích hoạt `source_dest_check = false` trên Edge node giúp các EKS Node ở cả `us-east-1a` và `us-east-1b` đi Internet ổn định.
3. **Thông luồng EKS $\to$ RDS & IMDSv2 Hop-Limit:** Bổ sung rule Security Group từ `cluster_security_group_id` của EKS tới cổng `5432` của RDS và cấu hình `HttpPutResponseHopLimit = 2` trên các Worker Nodes trong [eks/main.tf](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/IAC/infra/modules/eks/main.tf), cho phép Pod bên trong container sử dụng trực tiếp IAM Role (`LabRole`) để kết nối **Secrets Manager** và **Amazon S3** mà **không cần lưu Access Key tĩnh**.

---

## 3. KIẾN TRÚC TRIỂN KHAI KUBERNETES & GITOPS (`k8s/`)

Thư mục [k8s/](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s) được tái cấu trúc theo chuẩn **Kustomize (`base` + `overlays/aws-eks`)** và vận hành hoàn toàn tự động qua **ArgoCD Sync-Waves**:

| Wave | Thành phần triển khai | Vai trò & Cơ chế nâng cao |
| :---: | :--- | :--- |
| **`-2`** | `Namespace/plane` | Tạo không gian làm việc với chuẩn bảo mật Pod Security `baseline`. |
| **`-1`** | `ConfigMap`, `SecretStore`, `ExternalSecret` | External Secrets Operator (v1) đọc `plane-dev/plane-runtime` từ AWS Secrets Manager tạo thành `Secret/plane-secret` (11 keys). Tuyệt đối không lộ mật khẩu trên Git. |
| **`0`** | `plane-redis`, `plane-rabbitmq`, `NetworkPolicy` | Triển khai Redis (Cache/WebSocket PubSub) và RabbitMQ (Celery Broker), bảo vệ bằng **NetworkPolicy** chặn truy cập trái phép. |
| **`1`** | `Job/plane-migrator` | Chạy `Hook Sync` + `BeforeHookCreation` để tự động khởi tạo & nâng cấp schema trên AWS RDS PostgreSQL trước khi API bật. |
| **`2`** | `plane-api`, `plane-frontend`, `plane-admin`, `plane-live` | Chạy các dịch vụ chính trên 2 AZs kèm `initContainers` đợi Redis, `startupProbe`/`readinessProbe`/`livenessProbe`, và `terminationGracePeriodSeconds: 30` để drain WebSocket an toàn. |
| **`3`** | `plane-worker`, `plane-beat` | Xử lý tác vụ bất đồng bộ & cron scheduler (`plane-beat` dùng chiến lược `Recreate`, `replicas: 1` tránh chạy trùng lịch). |
| **`4`** | `NGINX Ingress`, `HPA`, `PodDisruptionBudget` | Định tuyến Layer 7 (`/`, `/god-mode`, `/api`, `/auth`, `/static`, `/live` hỗ trợ WebSocket) sau AWS NLB; bảo vệ tối thiểu 1 Pod sống (`PDB`) và bật **HPA** co giãn tự động. |

### 5 lỗi thực chiến phát hiện từ mã nguồn Plane và xử lý thành công:
1. Bổ sung **RabbitMQ (`AMQP_URL`)** sau khi phân tích [common.py](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/apps/api/plane/settings/common.py#L384-L388) để Celery Worker/Beat hoạt động thật.
2. Triển khai **`plane-admin` (`/god-mode`)** sau khi phân tích [not-ready-view.tsx](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/apps/web/components/instance/not-ready-view.tsx#L53) để hoàn tất luồng Onboarding (`Get started`).
3. Ghi đè `PORT: "3000"` riêng trong [plane-live.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/base/03-services/plane-live.yaml) tránh xung đột với `PORT: "8000"` của ConfigMap chung.
4. Sửa cấu hình `CORS_ALLOWED_ORIGINS` theo hàm `_cookies_secure` của Django 5 để không ép cookie HTTPS khi chạy qua HTTP NLB.
5. Cập nhật `API_BASE_URL` & `LIVE_SERVER_SECRET_KEY` bắt buộc theo schema Zod của [env.ts](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/apps/live/src/env.ts#L13-L31).

---

## 4. QUY TRÌNH CI/CD DEVSECOPS & KẾT QUẢ KIỂM CHỨNG THỰC TẾ

### 4.1. Pipeline GitHub Actions ([ci-cd.yml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/.github/workflows/ci-cd.yml))
- **Stage 1 (`terraform-ci`):** Kiểm tra `terraform fmt -check` & `terraform validate` (Terraform `v1.16.4`).
- **Stage 2 (`devsecops-scan`):** Lint Python (`flake8`) & quét lỗi cấu hình bảo mật **Trivy (`scan-type: config`)** trên Terraform và K8s YAML.
- **Stage 3 (`k8s-gitops-validate`):** Render `kubectl kustomize` cho cả `base` & `aws-eks` và kiểm tra schema **Kubernetes v1.31.0 bằng `kubeconform`**.
- **Stage 4 & 5 (`ecr-sync-and-scan` $\to$ `gitops-bump`):** Đẩy & quét CVE image lên Amazon ECR và tự động cập nhật tag GitOps kèm `[skip ci]` kích hoạt ArgoCD.

### 4.2. Kết quả kiểm thử thực tế trên AWS Cloud (Đã đo kiểm định lượng)
1. **Hoạt động End-to-End của ứng dụng Plane:**
   - Đã tạo thành công Workspace **`uit`**, Project **`lamdah`**, Issue theo dõi và upload tệp ảnh `.jpg` (**`157,599 bytes`**) lưu trữ trực tiếp lên **Amazon S3 (`plane-dev-plane-assets-302913438297`)** thông qua EKS Node Role.
   - Celery `plane-worker` & `plane-beat` kết nối thông `plane-rabbitmq:5672` và xử lý thành công các tác vụ nền (`workspace_seed_task`, `recent_visited_task`).
   - Toàn bộ **7 Amazon ECR Repositories** (`plane-frontend`, `plane-admin`, `plane-api`, `plane-live`, `plane-worker`, `plane-beat`, `plane-migrator`) hoạt động đồng bộ, **ArgoCD** trạng thái `Healthy`, **Rancher UI** kết nối cụm `plane-dev-eks` ở trạng thái **`active`**.
2. **Giám sát (Observability):**
   - Bộ **Prometheus + Grafana + Alertmanager (`kube-prometheus-stack`)** chạy ổn định **8/8 Pods (`0 restarts`)**, thu thập đầy đủ metrics từ Node Exporter, Kube State Metrics, Metrics Server và NGINX Ingress.
3. **Kiểm thử Chịu tải (k6 Stress Test — HPA Auto-scaling):**
   - Với tải **80 Virtual Users**, CPU của `plane-api` tăng từ **`3%` lên `312%/75%`** $\to$ **HPA tự động nhân bản `plane-api` từ `2 → 4 → 5 Pods`** (`SuccessfulRescale`), phân bổ đều sang Worker Node thứ 3.
   - Benchmark 40 VUs trong 30 giây đạt thông lượng **4,012 requests (`~131.2 req/s`)**, độ trễ **`p(95) = 273.81ms`**, đồng thời kiểm chứng lớp bảo vệ **Rate Limiter (`HTTP 429`)** của Plane API và Caddy hoạt động đúng thiết kế.
4. **Kiểm thử Chịu lỗi (Chaos Self-Healing & Zero-downtime):**
   - Xóa nóng đột ngột một Pod `plane-api` đang phục vụ trong khi liên tục gửi request kiểm tra mỗi giây tới AWS NLB: kết quả **`17 / 17 requests thành công HTTP 200` (`0` lỗi — `100% Zero-downtime`)**, Kubernetes lập tức khởi tạo Pod thay thế duy trì đủ số lượng mong muốn.

---

## 5. CÁC NÂNG CẤP MỞ RỘNG CHUẨN ENTERPRISE & TÍCH HỢP AIOPS

Sau khi hoàn thiện nền tảng lõi, hệ thống tiếp tục được đầu tư nâng cấp toàn diện thêm **4 trụ cột triển khai cao cấp**:

1. **PLG Observability Stack & Cảnh báo Tự động (Prometheus + Loki + Grafana + Alertmanager):**
   - Triển khai **Loki + Promtail (`grafana/loki-stack`)** thu thập tập trung log từ toàn bộ 4 Worker Nodes đổ về Grafana datasource `Loki` ([loki-values.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/addons/loki-values.yaml), [loki-datasource.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/addons/loki-datasource.yaml)).
   - Xây dựng **Custom Grafana Dashboard** ([plane-grafana-dashboard.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/addons/plane-grafana-dashboard.yaml)) giám sát đồng thời Ready Pods, HPA Replicas, NGINX Ingress RPS, CPU/Memory và Live Logs.
   - Thiết lập **PrometheusRule** (`PlanePodCrashLooping`, `PlanePodNotReady`, `PlaneHighCPUUsage`, `PlaneHPAMaxedOut`) nối thẳng tới Alertmanager Webhook.
2. **Bảo mật HTTPS/TLS Tự động & Đủ bộ 8 Microservices:**
   - Cài đặt **`cert-manager` (`v1.21.3`)** với `ClusterIssuer/letsencrypt-prod` (ACME HTTP-01 solver qua `sslip.io`), cấp chứng chỉ HTTPS hợp lệ (`READY=True`) cho `https://plane.98.95.15.140.sslip.io` và `https://aiops.98.95.15.140.sslip.io`.
   - Bổ sung microservice thứ 8 **`plane-space`** (`/spaces/`) cùng ECR repository riêng (`plane-dev/plane-space`), hoàn thiện 100% bộ dịch vụ của Plane Community Edition.
   - Khắc phục xung đột GitOps/HPA bằng cấu hình `ignoreDifferences` trên `/spec/replicas` trong [application.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/99-argocd/application.yaml).
3. **Lưu trữ Bền vững AWS EBS CSI (`ebs-gp3`):**
   - Kích hoạt EKS Managed Add-on **`aws-ebs-csi-driver` (`v1.68.1-eksbuild.1`)** và `StorageClass/ebs-gp3` (GP3 mã hóa), cấp `PersistentVolumeClaim` **`2Gi`** (`Bound`) cho `plane-rabbitmq` với chiến lược `Recreate` tránh lỗi Multi-Attach.
4. **Tích hợp AIOps trong Vận hành (`aiops-guardian`):**
   - Triển khai dịch vụ **AIOps Guardian** ([aiops-guardian.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/addons/aiops-guardian.yaml)) sử dụng ServiceAccount RBAC đọc trạng thái Pods, Events, HPA theo thời gian thực.
   - Tiếp nhận webhook từ Alertmanager ([alertmanager-aiops-config.yaml](file:///c:/Users/Duc%20Thinh/Documents/Học%20tập/Đồ%20án%20chuyên%20ngành/robot-shop-devops-lab/k8s/addons/alertmanager-aiops-config.yaml)), hỗ trợ **Gemini LLM (`GEMINI_API_KEY`)** kết hợp bộ phân tích Kubernetes chẩn đoán nguyên nhân gốc rễ, xuất Prometheus metrics và sẵn sàng đẩy cảnh báo sang **Discord / Telegram**.

