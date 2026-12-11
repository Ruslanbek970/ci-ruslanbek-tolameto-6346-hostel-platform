output "alb_sg_id" { value = aws_security_group.alb.id }
output "nodes_sg_id" { value = aws_security_group.nodes.id }
output "db_sg_id" { value = aws_security_group.db.id }
