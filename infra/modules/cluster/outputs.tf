output "instance_ids" { value = { for k, i in aws_instance.node : k => i.id } }
output "private_ips" { value = { for k, i in aws_instance.node : k => i.private_ip } }
output "azs" { value = { for k, i in aws_instance.node : k => i.availability_zone } }
output "server_instance_id" { value = aws_instance.node["server"].id }
output "launch_template_id" { value = aws_launch_template.k3s.id }
