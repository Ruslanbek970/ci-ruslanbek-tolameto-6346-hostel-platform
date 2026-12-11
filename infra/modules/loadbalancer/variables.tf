variable "prefix" { type = string }
variable "region" { type = string }
variable "vpc_id" { type = string }
variable "alb_sg_id" { type = string }
variable "public_subnet_ids" { type = list(string) }
variable "node_instance_ids" { type = map(string) }
variable "logs_bucket" { type = string }

variable "cert_domain" {
  type    = string
  default = "hostel.example.internal"
}
