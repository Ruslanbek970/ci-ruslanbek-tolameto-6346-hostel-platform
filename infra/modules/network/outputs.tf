output "vpc_id" { value = aws_vpc.this.id }
output "vpc_cidr" { value = aws_vpc.this.cidr_block }

output "subnet_ids" {
  description = "map tier => list of subnet ids (AZ order)"
  value = {
    for tier in ["public", "app", "db"] :
    tier => [for k in sort(keys(local.subnets)) : aws_subnet.this[k].id if local.subnets[k].tier == tier]
  }
}

output "subnet_cidrs" {
  value = {
    for tier in ["public", "app", "db"] :
    tier => [for k in sort(keys(local.subnets)) : local.subnets[k].cidr if local.subnets[k].tier == tier]
  }
}

output "subnet_plan" {
  value = { for k, s in local.subnets : k => "${s.cidr} (${s.az})" }
}
