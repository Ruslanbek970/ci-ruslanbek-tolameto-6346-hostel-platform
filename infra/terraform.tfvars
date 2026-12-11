# Personal variant — CSS4005 final project (no secrets in this file)
prefix                  = "ci-ruslanbek-tolameto-6346"
theme                   = "Hostel guests"
vpc_cidr                = "10.16.0.0/16"
traffic_pattern         = "spiky"
rpo_minutes             = 15
rto_hours               = 4
monthly_budget_usd      = 15
db_engine               = "postgresql"
clickhouse_required     = false
cluster                 = "k3s-fixed-3-nodes"
hpa_cpu_target          = 60
password_min_length     = 16
password_require_symbol = false
alert_cpu_pct           = 60
alert_5xx_per_min       = 5
backup_retention_days   = 7
