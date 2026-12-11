# Every credential is generated here and stored ONLY in SSM Parameter Store as SecureString
# (Learner Lab fallback for Secrets Manager, see ADR-0006). Nodes read them at boot with
# their instance role. Passwords follow the variant policy: length >= 16, no symbol required.
# NOTE: random_password values are also in the Terraform state -> state lives in an
# encrypted, private, versioned S3 bucket (see infra/bootstrap).

locals {
  db_users = ["admin", "app_rw", "app_ro", "replicator"]
}

resource "random_password" "db" {
  for_each = toset(local.db_users)

  length      = var.password_length
  special     = var.password_require_symbol
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
  min_special = var.password_require_symbol ? 2 : 0
}

resource "random_password" "secret_key" {
  length  = 48
  special = false
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "aws_ssm_parameter" "db" {
  for_each    = random_password.db
  name        = "/${var.prefix}/db/${each.key}_password"
  description = "PostgreSQL password for role ${each.key}"
  type        = "SecureString"
  value       = each.value.result
}

resource "aws_ssm_parameter" "secret_key" {
  name        = "/${var.prefix}/app/secret_key"
  description = "campus-app SECRET_KEY (>= 32 chars)"
  type        = "SecureString"
  value       = random_password.secret_key.result
}

resource "aws_ssm_parameter" "k3s_token" {
  name        = "/${var.prefix}/k3s/token"
  description = "k3s cluster join token"
  type        = "SecureString"
  value       = random_password.k3s_token.result
}
