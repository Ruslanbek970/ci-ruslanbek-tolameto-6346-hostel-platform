output "instance_ids" { value = { for k, i in aws_instance.db : k => i.id } }
output "private_ips" { value = { for k, i in aws_instance.db : k => i.private_ip } }
output "data_volume_ids" { value = { for k, v in aws_ebs_volume.pgdata : k => v.id } }
output "launch_template_id" { value = aws_launch_template.db.id }
