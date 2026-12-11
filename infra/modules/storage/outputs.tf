output "files_bucket" { value = local.files_bucket }
output "files_bucket_arn" { value = aws_cloudformation_stack.buckets.outputs["FilesArn"] }
output "alb_logs_bucket" { value = aws_cloudformation_stack.buckets.outputs["LogsArn"] != "" ? local.logs_bucket : "" }
output "alb_logs_bucket_arn" { value = aws_cloudformation_stack.buckets.outputs["LogsArn"] }
output "bootstrap_hashes" { value = { for k, o in aws_s3_object.bootstrap : k => o.source_hash } }
