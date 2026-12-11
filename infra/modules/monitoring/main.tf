# Dashboards, alarms (variant thresholds), log groups, metric filters and a saved
# Logs Insights query that follows one request_id. Everything as code.

locals {
  ns_app  = "${var.prefix}/App"
  ns_db   = "${var.prefix}/Postgres"
  ns_cwa  = "CWAgent"
  alarm_a = [aws_sns_topic.alerts.arn]
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.prefix}-alerts"
  kms_master_key_id = "alias/aws/sns" # encrypted at rest with the AWS-managed key
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---------------- logs
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.prefix}/app"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "postgres" {
  name              = "/${var.prefix}/postgres"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "nodes" {
  name              = "/${var.prefix}/nodes"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_metric_filter" "app_5xx" {
  name           = "${var.prefix}-app-5xx"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "{ $.status >= 500 }"
  metric_transformation {
    name          = "Log5xx"
    namespace     = local.ns_app
    value         = "1"
    default_value = "0"
  }
}

resource "aws_cloudwatch_query_definition" "trace_request" {
  name            = "${var.prefix}/follow-one-request_id"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-Q
    fields @timestamp, request_id, method, path, status, duration_ms, kubernetes.pod_name, kubernetes.host
    | filter request_id = "REPLACE_WITH_REQUEST_ID"
    | sort @timestamp asc
  Q
}

resource "aws_cloudwatch_query_definition" "errors" {
  name            = "${var.prefix}/5xx-and-slow-requests"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-Q
    fields @timestamp, request_id, path, status, duration_ms, kubernetes.pod_name
    | filter status >= 500 or duration_ms > 500
    | sort @timestamp desc
    | limit 100
  Q
}

resource "aws_cloudwatch_query_definition" "postgres" {
  name            = "${var.prefix}/postgres-errors"
  log_group_names = [aws_cloudwatch_log_group.postgres.name]
  query_string    = <<-Q
    fields @timestamp, @logStream, @message
    | filter @message like /ERROR|FATAL|PANIC/
    | sort @timestamp desc
    | limit 50
  Q
}

# ---------------- alarms
# 1) variant: cluster CPU above alert_cpu_pct (average of the 3 k3s nodes, 1-min detailed monitoring)
resource "aws_cloudwatch_metric_alarm" "cpu" {
  alarm_name          = "${var.prefix}-k3s-cpu-above-${var.alert_cpu_pct}pct"
  alarm_description   = "Average CPU of the k3s nodes > ${var.alert_cpu_pct}% (variant alert_cpu_pct)"
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.alert_cpu_pct
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a

  metric_query {
    id          = "cpu"
    expression  = "AVG(METRICS(\"n\"))"
    label       = "k3s nodes avg CPU"
    return_data = true
  }
  dynamic "metric_query" {
    for_each = var.node_instance_ids
    content {
      id = "n${replace(metric_query.key, "-", "")}"
      metric {
        namespace   = "AWS/EC2"
        metric_name = "CPUUtilization"
        dimensions  = { InstanceId = metric_query.value }
        period      = 60
        stat        = "Average"
      }
    }
  }
}

# 2) variant: 5xx per minute above alert_5xx_per_min (target 5xx + ALB-generated 5xx)
resource "aws_cloudwatch_metric_alarm" "http_5xx" {
  alarm_name          = "${var.prefix}-5xx-above-${var.alert_5xx_per_min}-per-min"
  alarm_description   = "ALB 5xx responses > ${var.alert_5xx_per_min}/min (variant alert_5xx_per_min)"
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.alert_5xx_per_min
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a

  metric_query {
    id          = "total"
    expression  = "FILL(t5xx,0) + FILL(e5xx,0)"
    label       = "5xx per minute"
    return_data = true
  }
  metric_query {
    id = "t5xx"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
      period      = 60
      stat        = "Sum"
    }
  }
  metric_query {
    id = "e5xx"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_ELB_5XX_Count"
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
      period      = 60
      stat        = "Sum"
    }
  }
}

# 3) unhealthy targets behind the ALB
resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  alarm_name          = "${var.prefix}-alb-unhealthy-targets"
  alarm_description   = "At least one k3s node fails the /readyz health check"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = { LoadBalancer = var.alb_arn_suffix, TargetGroup = var.tg_arn_suffix }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

# 4) p95 latency
resource "aws_cloudwatch_metric_alarm" "p95" {
  alarm_name          = "${var.prefix}-alb-p95-latency-above-500ms"
  alarm_description   = "p95 target response time > 0.5 s for 3 minutes"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  dimensions          = { LoadBalancer = var.alb_arn_suffix }
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 3
  threshold           = 0.5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

# 5) replication: replica disconnected or lagging (published by pg-metrics.sh on the primary)
resource "aws_cloudwatch_metric_alarm" "replica_down" {
  alarm_name          = "${var.prefix}-pg-replica-not-streaming"
  alarm_description   = "Primary sees no streaming replica (RPO at risk)"
  namespace           = local.ns_db
  metric_name         = "ReplicasStreaming"
  dimensions          = { DbRole = "primary" }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

resource "aws_cloudwatch_metric_alarm" "replica_lag" {
  alarm_name          = "${var.prefix}-pg-replication-lag-above-60s"
  alarm_description   = "Replay lag > 60 s on the replica"
  namespace           = local.ns_db
  metric_name         = "ReplicationLagSeconds"
  dimensions          = { DbRole = "primary" }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 60
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

# 6) DB data disk usage
resource "aws_cloudwatch_metric_alarm" "db_disk" {
  for_each            = toset(["primary", "replica"])
  alarm_name          = "${var.prefix}-pg-${each.key}-disk-above-80pct"
  alarm_description   = "PostgreSQL data volume usage > 80%"
  namespace           = local.ns_db
  metric_name         = "DataDiskUsedPercent"
  dimensions          = { DbRole = each.key }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

# 7) backups: no successful logical backup in the RPO window
resource "aws_cloudwatch_metric_alarm" "backup_missing" {
  alarm_name          = "${var.prefix}-pg-backup-missing"
  alarm_description   = "No successful pg_dump upload within ${var.rpo_minutes} minutes (RPO)"
  namespace           = local.ns_db
  metric_name         = "BackupSuccess"
  dimensions          = { DbRole = "primary" }
  statistic           = "Sum"
  period              = var.rpo_minutes * 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_a
  ok_actions          = local.alarm_a
}

# ---------------- budget at monthly_budget_usd (AWS Budgets works in Learner Lab)
resource "aws_budgets_budget" "monthly" {
  count        = var.enable_budget ? 1 : 0
  name         = "${var.prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Learner Lab is a linked account that cannot activate cost allocation tags, so there the budget
  # watches the whole account (stricter: it also counts the other project in the same lab).
  dynamic "cost_filter" {
    for_each = var.budget_filter_by_tag ? [1] : []
    content {
      name   = "TagKeyValue"
      values = [join("$", ["user:Project", var.prefix])] # AWS format user:<tag key>$<tag value>
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_email == "" ? [] : [var.alert_email]
  }
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.alert_email == "" ? [] : [var.alert_email]
  }
}
