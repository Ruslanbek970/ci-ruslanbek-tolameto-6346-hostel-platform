variable "prefix" { type = string }
variable "region" { type = string }
variable "vpc_cidr" { type = string }
variable "azs" { type = list(string) }
variable "flow_logs_bucket_arn" { type = string }
