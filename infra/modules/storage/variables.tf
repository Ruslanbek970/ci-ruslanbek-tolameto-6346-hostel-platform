variable "prefix" { type = string }
variable "backup_retention_days" { type = number }

variable "bootstrap_dir" {
  type        = string
  description = "directory with the node bootstrap scripts uploaded to s3://<bucket>/bootstrap/"
}
