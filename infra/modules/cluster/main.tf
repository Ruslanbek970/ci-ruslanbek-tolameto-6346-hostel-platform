# k3s-fixed-3-nodes: 1 server + 2 agents, all from ONE launch template, spread over 2 AZs.
# Scaling happens at pod level (HPA); a lost node is replaced by re-applying Terraform.

resource "aws_launch_template" "k3s" {
  name                   = "${var.prefix}-lt-k3s-node"
  image_id               = var.ami_id
  instance_type          = var.instance_type
  update_default_version = true

  iam_instance_profile { name = var.instance_profile_name }

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 2 # pods (Fluent Bit, app S3 client) reach IMDS through one extra hop
    instance_metadata_tags      = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  monitoring { enabled = true } # 1-minute CPU for the variant CPU alarm

  user_data = base64encode(templatefile("${path.module}/../../templates/user-data.sh.tftpl", {
    prefix = var.prefix
    region = var.region
    bucket = var.bucket
    role   = "k3s-node"
    extra_env = {
      K3S_CHANNEL  = var.k3s_channel
      SERVER_IP    = var.server_ip
      ECR_REGISTRY = split("/", var.ecr_repository_url)[0]
      APP_NS       = var.app_namespace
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
    server  = { subnet = var.app_subnet_ids[0], ip = var.server_ip, role = "server" }
    agent-1 = { subnet = var.app_subnet_ids[0], ip = null, role = "agent" }
    agent-2 = { subnet = var.app_subnet_ids[1], ip = null, role = "agent" }
  }
}

resource "aws_instance" "node" {
  for_each               = local.nodes
  subnet_id              = each.value.subnet
  private_ip             = each.value.ip
  vpc_security_group_ids = [var.nodes_sg_id] # instance level: a fixed private_ip + SG in the template is rejected by EC2

  # same settings as the launch template, repeated so scanners see the encrypted root disk
  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }

  launch_template {
    id      = aws_launch_template.k3s.id
    version = aws_launch_template.k3s.latest_version
  }

  tags = {
    Name    = "${var.prefix}-k3s-${each.key}"
    K3sRole = each.value.role
    Tier    = "app"
  }
}
