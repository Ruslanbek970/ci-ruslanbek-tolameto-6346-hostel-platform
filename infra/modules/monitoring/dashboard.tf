locals {
  alb   = var.alb_arn_suffix
  nodes = var.node_instance_ids
  dbs   = var.db_instance_ids

  widgets = [
    { type = "text", x = 0, y = 0, width = 24, height = 2, properties = { markdown = "# ${var.prefix} — Hostel guests platform\nALB → k3s (3 nodes, 2 AZ) → PostgreSQL primary/replica. Thresholds: CPU ${var.alert_cpu_pct}%, 5xx > ${var.alert_5xx_per_min}/min, HPA ${var.hpa_cpu_target}%." } },

    { type = "metric", x = 0, y = 2, width = 8, height = 6, properties = {
      title = "ALB requests & 5xx (per min)", region = var.region, stat = "Sum", period = 60, view = "timeSeries"
      metrics = [
        ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", local.alb],
        [".", "HTTPCode_Target_5XX_Count", ".", ".", { color = "#d62728" }],
        [".", "HTTPCode_ELB_5XX_Count", ".", ".", { color = "#ff7f0e" }],
      ]
      annotations = { horizontal = [{ label = "5xx alarm", value = var.alert_5xx_per_min }] }
    } },
    { type = "metric", x = 8, y = 2, width = 8, height = 6, properties = {
      title = "ALB latency p50 / p95 (s)", region = var.region, period = 60, view = "timeSeries"
      metrics = [
        ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", local.alb, { stat = "p50" }],
        ["...", { stat = "p95" }],
      ]
      annotations = { horizontal = [{ label = "p95 alarm", value = 0.5 }] }
    } },
    { type = "metric", x = 16, y = 2, width = 8, height = 6, properties = {
      title = "Healthy / unhealthy targets", region = var.region, stat = "Maximum", period = 60, view = "timeSeries"
      metrics = [
        ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", var.tg_arn_suffix, "LoadBalancer", local.alb],
        [".", "UnHealthyHostCount", ".", ".", ".", ".", { color = "#d62728" }],
      ]
    } },

    { type = "metric", x = 0, y = 8, width = 8, height = 6, properties = {
      title = "App RED: rate (req/s) from /metrics", region = var.region, period = 60, stat = "Average", view = "timeSeries"
      metrics = [
        [local.ns_app, "RequestRate", "Deployment", "campus-app"],
        [".", "ErrorRate5xx", ".", ".", { color = "#d62728" }],
      ]
    } },
    { type = "metric", x = 8, y = 8, width = 8, height = 6, properties = {
      title   = "App RED: duration p95 (ms) from /metrics", region = var.region, period = 60, stat = "Average", view = "timeSeries"
      metrics = [[local.ns_app, "LatencyP95Ms", "Deployment", "campus-app"]]
    } },
    { type = "metric", x = 16, y = 8, width = 8, height = 6, properties = {
      title = "Pods: HPA replicas, ready pods, restarts", region = var.region, period = 60, stat = "Maximum", view = "timeSeries"
      metrics = [
        [local.ns_app, "HpaCurrentReplicas", "Deployment", "campus-app"],
        [".", "HpaDesiredReplicas", ".", "."],
        [".", "ReadyPods", ".", "."],
        [".", "PodRestarts", ".", ".", { color = "#d62728" }],
      ]
    } },

    { type = "metric", x = 0, y = 14, width = 12, height = 6, properties = {
      title       = "k3s node CPU % (alarm ${var.alert_cpu_pct}%)", region = var.region, period = 60, stat = "Average", view = "timeSeries"
      metrics     = [for k, id in local.nodes : ["AWS/EC2", "CPUUtilization", "InstanceId", id, { label = k }]]
      annotations = { horizontal = [{ label = "CPU alarm", value = var.alert_cpu_pct }] }
    } },
    { type = "metric", x = 12, y = 14, width = 12, height = 6, properties = {
      title   = "Node memory used %", region = var.region, period = 60, stat = "Average", view = "timeSeries"
      metrics = [for k, id in merge(local.nodes, local.dbs) : [local.ns_cwa, "mem_used_percent", "InstanceId", id, { label = k }]]
    } },

    { type = "metric", x = 0, y = 20, width = 8, height = 6, properties = {
      title = "PostgreSQL replication (lag s / bytes)", region = var.region, period = 60, stat = "Maximum", view = "timeSeries"
      metrics = [
        [local.ns_db, "ReplicationLagSeconds", "DbRole", "primary"],
        [".", "ReplicationLagBytes", ".", ".", { yAxis = "right" }],
        [".", "ReplicasStreaming", ".", "."],
      ]
    } },
    { type = "metric", x = 8, y = 20, width = 8, height = 6, properties = {
      title = "PostgreSQL connections", region = var.region, period = 60, stat = "Maximum", view = "timeSeries"
      metrics = [
        [local.ns_db, "Connections", "DbRole", "primary"],
        ["...", "replica"],
      ]
    } },
    { type = "metric", x = 16, y = 20, width = 8, height = 6, properties = {
      title = "PostgreSQL data disk used % / backups", region = var.region, period = 300, stat = "Maximum", view = "timeSeries"
      metrics = [
        [local.ns_db, "DataDiskUsedPercent", "DbRole", "primary"],
        ["...", "replica"],
        [".", "BackupSuccess", ".", "primary", { stat = "Sum", yAxis = "right" }],
      ]
    } },

    { type = "alarm", x = 0, y = 26, width = 24, height = 4, properties = {
      title = "Alarms"
      alarms = concat(
        [aws_cloudwatch_metric_alarm.cpu.arn, aws_cloudwatch_metric_alarm.http_5xx.arn, aws_cloudwatch_metric_alarm.unhealthy.arn,
          aws_cloudwatch_metric_alarm.p95.arn, aws_cloudwatch_metric_alarm.replica_down.arn, aws_cloudwatch_metric_alarm.replica_lag.arn,
        aws_cloudwatch_metric_alarm.backup_missing.arn],
        [for a in aws_cloudwatch_metric_alarm.db_disk : a.arn],
      )
    } },
  ]
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.prefix}-platform"
  dashboard_body = jsonencode({ widgets = local.widgets })
}
