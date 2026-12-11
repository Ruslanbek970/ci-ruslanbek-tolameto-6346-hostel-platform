variable "prefix" { type = string }
variable "region" { type = string }
variable "alb_arn_suffix" { type = string }
variable "tg_arn_suffix" { type = string }
variable "node_instance_ids" { type = map(string) }
variable "db_instance_ids" { type = map(string) }
variable "alert_cpu_pct" { type = number }
variable "alert_5xx_per_min" { type = number }
variable "hpa_cpu_target" { type = number }
variable "rpo_minutes" { type = number }
variable "monthly_budget_usd" { type = number }

variable "alert_email" {
  type        = string
  default     = ""
  description = "SNS e-mail subscriber; pass with TF_VAR_alert_email, not committed"
}

variable "enable_budget" {
  type    = bool
  default = true
}

variable "budget_filter_by_tag" {
  type        = bool
  default     = false
  description = "true on a real account with the Project cost allocation tag activated"
}

variable "log_retention_days" {
  type    = number
  default = 7
}
