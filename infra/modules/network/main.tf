# 3-tier network across 2 AZs carved from the variant CIDR:
#   public (ALB, NAT)  app (k3s nodes)  db (PostgreSQL)
locals {
  tiers = {
    public = { offset = 0, public = true }
    app    = { offset = 10, public = false }
    db     = { offset = 20, public = false }
  }
  # one subnet per tier per AZ: 10.16.<offset+az_index>.0/24
  subnets = merge([
    for tier, t in local.tiers : {
      for i, az in var.azs : "${tier}-${substr(az, -1, 1)}" => {
        tier   = tier
        az     = az
        cidr   = cidrsubnet(var.vpc_cidr, 8, t.offset + i)
        public = t.public
      }
    }
  ]...)
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.prefix}-vpc" }
}

# The default SG of a VPC allows all traffic between its members: lock it down.
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.prefix}-default-locked" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.prefix}-igw" }
}

resource "aws_subnet" "this" {
  for_each                = local.subnets
  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = false
  tags = {
    Name = "${var.prefix}-${each.key}"
    Tier = each.value.tier
  }
}

# ---- egress: ONE NAT gateway in the first AZ (ADR-0002: cost vs AZ resilience)
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${var.prefix}-nat-eip" }
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.this["public-${substr(var.azs[0], -1, 1)}"].id
  tags          = { Name = "${var.prefix}-nat" }
  depends_on    = [aws_internet_gateway.this]
}

# ---- route tables: one per tier
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.prefix}-rt-public" }
}

resource "aws_route_table" "private" {
  for_each = toset(["app", "db"])
  vpc_id   = aws_vpc.this.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.this.id
  }
  tags = { Name = "${var.prefix}-rt-${each.key}" }
}

resource "aws_route_table_association" "this" {
  for_each       = local.subnets
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = each.value.public ? aws_route_table.public.id : aws_route_table.private[each.value.tier].id
}

# S3 gateway endpoint: backups / bootstrap scripts / attachments don't pay NAT data processing
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [for rt in aws_route_table.private : rt.id]
  tags              = { Name = "${var.prefix}-vpce-s3" }
}

# ---- second layer: stateless NACL on the DB subnets (deny by default)
locals {
  app_cidrs = [for k, s in local.subnets : s.cidr if s.tier == "app"]
  db_cidrs  = [for k, s in local.subnets : s.cidr if s.tier == "db"]
}

resource "aws_network_acl" "db" {
  vpc_id     = aws_vpc.this.id
  subnet_ids = [for k, s in aws_subnet.this : s.id if local.subnets[k].tier == "db"]
  tags       = { Name = "${var.prefix}-nacl-db" }

  # PostgreSQL only from the app tier ...
  dynamic "ingress" {
    for_each = local.app_cidrs
    content {
      rule_no    = 100 + ingress.key
      action     = "allow"
      protocol   = "tcp"
      cidr_block = ingress.value
      from_port  = 5432
      to_port    = 5432
    }
  }
  # ... and inside the db tier (streaming replication, restore tests)
  dynamic "ingress" {
    for_each = local.db_cidrs
    content {
      rule_no    = 120 + ingress.key
      action     = "allow"
      protocol   = "tcp"
      cidr_block = ingress.value
      from_port  = 5432
      to_port    = 5432
    }
  }
  # everybody else is explicitly denied 5432 (before the ephemeral-port allow below)
  ingress {
    rule_no    = 150
    action     = "deny"
    protocol   = "tcp"
    cidr_block = "0.0.0.0/0"
    from_port  = 5432
    to_port    = 5432
  }
  # return traffic for connections the DB hosts opened (apt, S3, SSM, CloudWatch via NAT)
  ingress {
    rule_no    = 200
    action     = "allow"
    protocol   = "tcp"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  egress {
    rule_no    = 100
    action     = "allow"
    protocol   = "tcp"
    cidr_block = "0.0.0.0/0"
    from_port  = 443
    to_port    = 443
  }
  egress {
    rule_no    = 110
    action     = "allow"
    protocol   = "tcp"
    cidr_block = "0.0.0.0/0"
    from_port  = 80
    to_port    = 80
  }
  dynamic "egress" {
    for_each = local.db_cidrs
    content {
      rule_no    = 120 + egress.key
      action     = "allow"
      protocol   = "tcp"
      cidr_block = egress.value
      from_port  = 5432
      to_port    = 5432
    }
  }
  # responses to app/db clients
  egress {
    rule_no    = 200
    action     = "allow"
    protocol   = "tcp"
    cidr_block = var.vpc_cidr
    from_port  = 1024
    to_port    = 65535
  }
}

# VPC Flow Logs (REJECT only) to the log bucket: shows what the SG/NACL layers drop
resource "aws_flow_log" "rejects" {
  vpc_id               = aws_vpc.this.id
  traffic_type         = "REJECT"
  log_destination_type = "s3"
  log_destination      = "${var.flow_logs_bucket_arn}/flow-logs/"
  tags                 = { Name = "${var.prefix}-flowlogs-reject" }
}
