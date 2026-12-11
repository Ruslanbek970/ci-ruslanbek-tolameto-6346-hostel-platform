output "sns_topic_arn" { value = aws_sns_topic.alerts.arn }
output "app_log_group" { value = aws_cloudwatch_log_group.app.name }
output "dashboard_name" { value = aws_cloudwatch_dashboard.main.dashboard_name }
output "alarm_names" {
  value = concat(
    [aws_cloudwatch_metric_alarm.cpu.alarm_name, aws_cloudwatch_metric_alarm.http_5xx.alarm_name,
      aws_cloudwatch_metric_alarm.unhealthy.alarm_name, aws_cloudwatch_metric_alarm.p95.alarm_name,
      aws_cloudwatch_metric_alarm.replica_down.alarm_name, aws_cloudwatch_metric_alarm.replica_lag.alarm_name,
    aws_cloudwatch_metric_alarm.backup_missing.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.db_disk : a.alarm_name],
  )
}
