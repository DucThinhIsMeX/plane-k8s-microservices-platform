# =========================================================================
# TẦNG DỮ LIỆU & MESSAGING AWS MANAGED (Cloud-Native 100%)
# - Amazon RDS MySQL 8.0 (Multi-AZ) cho catalog
# - Amazon RDS PostgreSQL 16 (Multi-AZ) cho orders
# - Amazon DynamoDB (Serverless) cho carts
# - Amazon ElastiCache Redis cho checkout
# - Amazon SQS (Serverless) cho orders messaging
# - AWS Secrets Manager tự động lưu credentials RDS
# =========================================================================

resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-db-subnet-group"
  subnet_ids = var.private_subnet_ids
  tags       = { Name = "${var.name}-db-subnet-group" }
}

resource "aws_elasticache_subnet_group" "this" {
  name       = "${var.name}-redis-subnet-group"
  subnet_ids = var.private_subnet_ids
}

# ---------- Security Groups (chỉ mở từ VPC nội bộ chứa EKS Private Subnets) ----------
resource "aws_security_group" "rds_mysql" {
  name        = "${var.name}-rds-mysql-sg"
  description = "Allow MySQL 3306 from EKS VPC"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name}-rds-mysql-sg" }
}

resource "aws_security_group" "rds_postgres" {
  name        = "${var.name}-rds-postgres-sg"
  description = "Allow PostgreSQL 5432 from EKS VPC"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name}-rds-postgres-sg" }
}

resource "aws_security_group" "elasticache" {
  name        = "${var.name}-redis-sg"
  description = "Allow Redis 6379 from EKS VPC"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name}-redis-sg" }
}

# ---------- Secrets Manager (tạo mật khẩu ngẫu nhiên & lưu an toàn ngoài Git) ----------
resource "random_password" "mysql" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "random_password" "postgres" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "aws_secretsmanager_secret" "catalog_db" {
  name                    = "retail/dev/catalog-db"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "catalog_db" {
  secret_id = aws_secretsmanager_secret.catalog_db.id
  secret_string = jsonencode({
    username = "catalog"
    password = random_password.mysql.result
  })
}

resource "aws_secretsmanager_secret" "orders_db" {
  name                    = "retail/dev/orders-db"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "orders_db" {
  secret_id = aws_secretsmanager_secret.orders_db.id
  secret_string = jsonencode({
    username = "orders"
    password = random_password.postgres.result
  })
}

# ---------- 1. Amazon RDS for MySQL 8.0 (Multi-AZ) ----------
resource "aws_db_instance" "mysql" {
  identifier              = "${var.name}-catalog-mysql"
  engine                  = "mysql"
  engine_version          = "8.0"
  instance_class          = "db.t3.micro"
  allocated_storage       = 20
  storage_type            = "gp3"
  storage_encrypted       = true
  db_name                 = "catalog"
  username                = "catalog"
  password                = random_password.mysql.result
  db_subnet_group_name    = aws_db_subnet_group.this.name
  vpc_security_group_ids  = [aws_security_group.rds_mysql.id]
  multi_az                = var.multi_az
  publicly_accessible     = false
  skip_final_snapshot     = true
  backup_retention_period = 1

  tags = { Name = "${var.name}-catalog-mysql" }
}

# ---------- 2. Amazon RDS for PostgreSQL 16 (Multi-AZ) ----------
resource "aws_db_instance" "postgresql" {
  identifier              = "${var.name}-orders-postgres"
  engine                  = "postgres"
  engine_version          = "16"
  instance_class          = "db.t3.micro"
  allocated_storage       = 20
  storage_type            = "gp3"
  storage_encrypted       = true
  db_name                 = "orders"
  username                = "orders"
  password                = random_password.postgres.result
  db_subnet_group_name    = aws_db_subnet_group.this.name
  vpc_security_group_ids  = [aws_security_group.rds_postgres.id]
  multi_az                = var.multi_az
  publicly_accessible     = false
  skip_final_snapshot     = true
  backup_retention_period = 1

  tags = { Name = "${var.name}-orders-postgres" }
}

# ---------- 3. Amazon DynamoDB (Serverless cho carts) ----------
resource "aws_dynamodb_table" "carts" {
  name         = "${var.name}-carts"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  attribute {
    name = "customerId"
    type = "S"
  }

  global_secondary_index {
    name            = "idx_global_customerId"
    hash_key        = "customerId"
    projection_type = "ALL"
  }

  point_in_time_recovery {
    enabled = true
  }

  tags = { Name = "${var.name}-carts" }
}

# ---------- 4. Amazon ElastiCache Redis (cho checkout) ----------
resource "aws_elasticache_cluster" "redis" {
  cluster_id           = "${var.name}-checkout-redis"
  engine               = "redis"
  engine_version       = "7.0"
  node_type            = "cache.t3.micro"
  num_cache_nodes      = 1
  parameter_group_name = "default.redis7"
  port                 = 6379
  subnet_group_name    = aws_elasticache_subnet_group.this.name
  security_group_ids   = [aws_security_group.elasticache.id]

  tags = { Name = "${var.name}-checkout-redis" }
}

# ---------- 5. Amazon SQS (Serverless Messaging cho orders) ----------
resource "aws_sqs_queue" "orders" {
  name                      = "${var.name}-orders"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 86400

  tags = { Name = "${var.name}-orders-sqs" }
}
