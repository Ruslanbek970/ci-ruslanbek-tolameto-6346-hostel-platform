# Security-group chaining: internet -> ALB (80/443) -> k3s nodes (80, Traefik) -> PostgreSQL (5432).
# Sources are SG references, never "the whole VPC".

resource "aws_security_group" "alb" {
  name        = "${var.prefix}-sg-alb"
  description = "ALB: HTTP/HTTPS from the internet"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-sg-alb" }
}

resource "aws_security_group" "nodes" {
  name        = "${var.prefix}-sg-k3s-nodes"
  description = "k3s nodes: Traefik from the ALB only, cluster traffic between nodes"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-sg-k3s-nodes" }
}

resource "aws_security_group" "db" {
  name        = "${var.prefix}-sg-db"
  description = "PostgreSQL: 5432 from k3s nodes only (+ replication inside the db tier)"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-sg-db" }
}

# ---- ALB
resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet (redirected to HTTPS)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "alb_to_nodes" {
  security_group_id            = aws_security_group.alb.id
  description                  = "to Traefik ingress on the nodes"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

# ---- k3s nodes
resource "aws_vpc_security_group_ingress_rule" "nodes_from_alb" {
  security_group_id            = aws_security_group.nodes.id
  description                  = "Traefik ingress from the ALB only"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

resource "aws_vpc_security_group_ingress_rule" "nodes_self" {
  security_group_id            = aws_security_group.nodes.id
  description                  = "k3s: API 6443, kubelet 10250, flannel VXLAN 8472/udp, metrics between nodes"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
}

resource "aws_vpc_security_group_egress_rule" "nodes_out" {
  security_group_id = aws_security_group.nodes.id
  description       = "egress via NAT: ECR, SSM, CloudWatch, S3, package mirrors, DB"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---- PostgreSQL
resource "aws_vpc_security_group_ingress_rule" "db_from_nodes" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from the k3s nodes (app tier) only"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_ingress_rule" "db_self" {
  security_group_id            = aws_security_group.db.id
  description                  = "streaming replication between primary and replica"
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_egress_rule" "db_out" {
  security_group_id = aws_security_group.db.id
  description       = "egress via NAT/S3 endpoint: packages, S3 backups, SSM, CloudWatch"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
