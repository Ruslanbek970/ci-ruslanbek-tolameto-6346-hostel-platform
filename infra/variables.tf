# ---- personal variant (values in terraform.tfvars)
variable "prefix" { type = string }
variable "theme" { type = string }
variable "vpc_cidr" { type = string }
variable "traffic_pattern" { type = string }
variable "rpo_minutes" { type = number }
variable "rto_hours" { type = number }
variable "monthly_budget_usd" { type = number }

variable "db_engine" {
  type = string
  validation {
    condition     = var.db_engine == "postgresql"
    error_message = "This platform implements the postgresql variant."
  }
}

variable "clickhouse_required" { type = bool }

variable "cluster" {
  type = string
  validation {
    condition     = var.cluster == "k3s-fixed-3-nodes"
    error_message = "This platform implements k3s-fixed-3-nodes."
  }
}

variable "hpa_cpu_target" { type = number }

variable "password_min_length" {
  type = number
  validation {
    condition     = var.password_min_length >= 12 && var.password_min_length <= 16
    error_message = "Variant password_min_length is 12..16."
  }
}

variable "password_require_symbol" { type = bool }
variable "alert_cpu_pct" { type = number }
variable "alert_5xx_per_min" { type = number }
variable "backup_retention_days" { type = number }

# ---- platform settings
variable "region" {
  type    = string
  default = "us-east-1"
}

variable "azs" {
  type    = list(string)
  default = ["us-east-1a", "us-east-1b"]
}

variable "instance_profile_name" {
  type        = string
  default     = "LabInstanceProfile"
  description = "Learner Lab cannot create IAM roles; the real-account policy is in docs/iam/"
}

variable "node_instance_type" {
  type    = string
  default = "t3.small"
}

variable "db_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "k3s_channel" {
  type    = string
  default = "v1.34"
}

variable "postgres_version" {
  type    = string
  default = "18"
}

variable "generated_password_length" {
  type    = number
  default = 24
}

variable "alert_email" {
  type      = string
  default   = ""
  sensitive = true
}

variable "enable_budget" {
  type    = bool
  default = false
}
