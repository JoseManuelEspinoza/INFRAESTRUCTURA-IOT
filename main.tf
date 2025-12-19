terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# Obtener dinámicamente tu ID de cuenta AWS (para no ponerlo a mano)
data "aws_caller_identity" "current" {}

# ---------------------------
#  RED (VPC Default)
# ---------------------------
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

locals {
  # Usamos subnets públicas para simplificar el acceso libre
  subnets = slice(data.aws_subnets.default.ids, 0, 2)

  # 👇 NUEVO: URL del registry (sin el nombre del repo)
  ecr_registry = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
}

# ==========================================
#  1. ECR: DOS REPOSITORIOS
# ==========================================

# Repositorio para la API de Registro
resource "aws_ecr_repository" "repo_registro" {
  name                 = "iot-api-registro"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

# Repositorio para la API de Listado
resource "aws_ecr_repository" "repo_lista" {
  name                 = "iot-api-lista"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

# ---------------------------
#  2. RDS: BASE DE DATOS
# ---------------------------
resource "aws_security_group" "db_sg" {
  name        = "iot-db-sg"
  description = "Permite acceso al RDS desde la VPC"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.default.cidr_block]
  }
}

resource "aws_db_subnet_group" "iot_db_subnets" {
  name       = "iot-db-subnet-group"
  subnet_ids = local.subnets
}

resource "aws_db_instance" "iot_db" {
  identifier        = "iot-suelo-db"
  engine            = "postgres"
  #engine_version    = "16.1" # Fijamos una versión estable
  instance_class    = "db.t3.micro"
  allocated_storage = 20
  storage_type      = "gp2"
  
  db_name  = "iot_suelo"
  username = var.db_username
  password = var.db_password
  port     = 5432

  db_subnet_group_name   = aws_db_subnet_group.iot_db_subnets.name
  vpc_security_group_ids = [aws_security_group.db_sg.id]
  
  publicly_accessible    = true # Para que sea fácil depurar (opcional)
  skip_final_snapshot    = true
}

# ---------------------------
#  3. EKS: CLUSTER KUBERNETES
# ---------------------------
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "20.8.5"

  cluster_name    = var.cluster_name
  cluster_version = "1.29"
  vpc_id          = data.aws_vpc.default.id
  subnet_ids      = local.subnets

  cluster_endpoint_public_access           = true
  enable_cluster_creator_admin_permissions = true

  create_kms_key              = false
  create_cloudwatch_log_group = false

  # FIX IMPORTANTE
  cluster_encryption_config = []

  eks_managed_node_groups = {
    default = {
      min_size      = 1
      max_size      = 3
      desired_size  = 2
      instance_types = ["t3.micro"]
    }
  }
}


# ==========================================
#  4. DOCKER BUILD & PUSH (DOBLE)
# ==========================================

resource "null_resource" "build_push_registro" {
  depends_on = [aws_ecr_repository.repo_registro]
  triggers = { always_run = timestamp() }

  provisioner "local-exec" {
    # Apuntamos a la carpeta api_registro
    working_dir = "${path.module}/app/api_registro" 
    interpreter = ["PowerShell", "-Command"]
    command = <<EOT
      $ErrorActionPreference = "Stop"
      docker build -t iot-api-registro:latest .
      docker tag iot-api-registro:latest ${aws_ecr_repository.repo_registro.repository_url}:latest
      docker push ${aws_ecr_repository.repo_registro.repository_url}:latest
    EOT
  }
}

resource "null_resource" "build_push_lista" {
  depends_on = [aws_ecr_repository.repo_lista]
  triggers = { always_run = timestamp() }

  provisioner "local-exec" {
    # Apuntamos a la carpeta api_lista
    working_dir = "${path.module}/app/api_lista"
    interpreter = ["PowerShell", "-Command"]
    command = <<EOT
      $ErrorActionPreference = "Stop"
      docker build -t iot-api-lista:latest .
      docker tag iot-api-lista:latest ${aws_ecr_repository.repo_lista.repository_url}:latest
      docker push ${aws_ecr_repository.repo_lista.repository_url}:latest
    EOT
  }
}


# ---------------------------
#  PROVEEDOR KUBERNETES
# ---------------------------
data "aws_eks_cluster" "this" {
  name       = module.eks.cluster_name
  depends_on = [module.eks]
}

data "aws_eks_cluster_auth" "this" {
  name       = module.eks.cluster_name
  depends_on = [module.eks]
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.this.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.this.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.this.token
}


# ==========================================
#  5. DEPLOYMENTS Y SERVICES (DOBLE)
# ==========================================

# --- API REGISTRO ---
resource "kubernetes_deployment" "api_registro" {
  depends_on = [module.eks, aws_db_instance.iot_db, null_resource.build_push_registro]
  metadata {
    name = "api-registro-deploy"
  }

  spec {
    replicas = 1
    selector {
      match_labels = {
        app = "api-registro"
      }
    }
    template {
      metadata {
        labels = {
          app = "api-registro"
        }
      }
      spec {
        container {
          name  = "container-registro"
          image = "${aws_ecr_repository.repo_registro.repository_url}:latest"
          image_pull_policy = "Always"
          port {
            container_port = 8000
          }
          
          # CORRECCIÓN: Cada atributo en su propia línea, sin ;
          env {
            name  = "DB_USER"
            value = var.db_username
          }
          env {
            name  = "DB_PASSWORD"
            value = var.db_password
          }
          env {
            name  = "DB_HOST"
            value = aws_db_instance.iot_db.address
          }
          env {
            name  = "DB_NAME"
            value = "iot_suelo"
          }
        }
      }
    }
  }
}

# --- API LISTA ---
resource "kubernetes_deployment" "api_lista" {
  depends_on = [module.eks, aws_db_instance.iot_db, null_resource.build_push_lista]
  metadata {
    name = "api-lista-deploy"
  }

  spec {
    replicas = 1
    selector {
      match_labels = {
        app = "api-lista"
      }
    }
    template {
      metadata {
        labels = {
          app = "api-lista"
        }
      }
      spec {
        container {
          name  = "container-lista"
          image = "${aws_ecr_repository.repo_lista.repository_url}:latest"
          image_pull_policy = "Always"
          port {
            container_port = 8000
          }

          # CORRECCIÓN: Formato expandido
          env {
            name  = "DB_USER"
            value = var.db_username
          }
          env {
            name  = "DB_PASSWORD"
            value = var.db_password
          }
          env {
            name  = "DB_HOST"
            value = aws_db_instance.iot_db.address
          }
          env {
            name  = "DB_NAME"
            value = "iot_suelo"
          }
        }
      }
    }
  }
}
# --- SERVICIO PARA REGISTRO (LoadBalancer) ---
resource "kubernetes_service" "svc_registro" {
  metadata {
    name = "api-registro-service"
  }
  spec {
    selector = {
      app = "api-registro"
    }
    type = "LoadBalancer"
    port {
      port        = 80
      target_port = 8000
    }
  }
}

# --- SERVICIO PARA LISTA (LoadBalancer) ---
resource "kubernetes_service" "svc_lista" {
  metadata {
    name = "api-lista-service"
  }
  spec {
    selector = {
      app = "api-lista"
    }
    type = "LoadBalancer"
    port {
      port        = 80
      target_port = 8000
    }
  }
}