variable "prefix" { type = string }
variable "region" { type = string }
variable "bucket" { type = string }
variable "ami_id" { type = string }
variable "instance_type" { type = string }
variable "instance_profile_name" { type = string }
variable "db_sg_id" { type = string }
variable "db_subnet_ids" { type = list(string) }
variable "azs" { type = list(string) }
variable "app_cidrs" { type = list(string) }
variable "db_cidrs" { type = list(string) }
variable "primary_ip" { type = string }
variable "replica_ip" { type = string }
variable "postgres_version" { type = string }
variable "password_min_length" { type = number }
variable "backup_retention_days" { type = number }
variable "backup_every_minutes" { type = number }

variable "data_volume_gb" {
  type    = number
  default = 10
}
