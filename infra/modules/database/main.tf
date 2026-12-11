# Self-hosted PostgreSQL: primary in AZ a, streaming replica in AZ b (db subnets only).
# Data lives on a separate encrypted EBS volume (not the OS disk).

resource "aws_launch_template" "db" {
  name                   = "${var.prefix}-lt-db"
  image_id               = var.ami_id
  instance_type          = var.instance_type
  update_default_version = true

  iam_instance_profile { name = var.instance_profile_name }

  metadata_options {
    http_tokens            = "required" # IMDSv2 only
    http_endpoint          = "enabled"
    instance_metadata_tags = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  monitoring { enabled = true }

  user_data = base64encode(templatefile("${path.module}/../../templates/user-data.sh.tftpl", {
    prefix = var.prefix
    region = var.region
    bucket = var.bucket
    role   = "db-node"
    extra_env = {
      PG_VERSION          = var.postgres_version
      PRIMARY_IP          = var.primary_ip
      REPLICA_IP          = var.replica_ip
      APP_CIDRS           = join(",", var.app_cidrs)
      DB_CIDRS            = join(",", var.db_cidrs)
      PASSWORD_MIN_LENGTH = var.password_min_length
      RETENTION_DAYS      = var.backup_retention_days
      BACKUP_MINUTES      = var.backup_every_minutes
    }
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Project = var.prefix }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Project = var.prefix }
  }
}

locals {
  nodes = {
    primary = { subnet = var.db_subnet_ids[0], ip = var.primary_ip, az = var.azs[0] }
    replica = { subnet = var.db_subnet_ids[1], ip = var.replica_ip, az = var.azs[1] }
  }
}

resource "aws_instance" "db" {
  for_each               = local.nodes
  subnet_id              = each.value.subnet
  private_ip             = each.value.ip
  vpc_security_group_ids = [var.db_sg_id] # instance level: a fixed private_ip + SG in the template is rejected by EC2

  # same settings as the launch template, repeated so scanners see the encrypted root disk
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }

  launch_template {
    id      = aws_launch_template.db.id
    version = aws_launch_template.db.latest_version
  }

  tags = {
    Name   = "${var.prefix}-pg-${each.key}"
    DbRole = each.key # read by the boot script through IMDS instance tags
    Tier   = "db"
  }

  lifecycle { ignore_changes = [launch_template] } # template changes don't recreate the DB VMs
}

resource "aws_ebs_volume" "pgdata" {
  for_each          = local.nodes
  availability_zone = each.value.az
  size              = var.data_volume_gb
  type              = "gp3"
  encrypted         = true
  tags = {
    Name      = "${var.prefix}-pgdata-${each.key}"
    Role      = "pgdata"
    DbRole    = each.key
    Retention = "${var.backup_retention_days}d"
  }
}

resource "aws_volume_attachment" "pgdata" {
  for_each    = local.nodes
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.pgdata[each.key].id
  instance_id = aws_instance.db[each.key].id
}
