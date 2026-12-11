data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

locals {
  app_namespace = "hostel"
  # fixed private IPs: the k3s API endpoint and the two PostgreSQL hosts
  server_ip  = cidrhost(module.network.subnet_cidrs.app[0], 10)
  primary_ip = cidrhost(module.network.subnet_cidrs.db[0], 10)
  replica_ip = cidrhost(module.network.subnet_cidrs.db[1], 10)
}

module "network" {
  source   = "./modules/network"
  prefix   = var.prefix
  region   = var.region
  vpc_cidr = var.vpc_cidr
  azs      = var.azs

  flow_logs_bucket_arn = module.storage.alb_logs_bucket_arn
}

module "security" {
  source = "./modules/security"
  prefix = var.prefix
  vpc_id = module.network.vpc_id
}

module "secrets" {
  source                  = "./modules/secrets"
  prefix                  = var.prefix
  password_length         = max(var.generated_password_length, var.password_min_length)
  password_require_symbol = var.password_require_symbol
}

module "storage" {
  source                = "./modules/storage"
  prefix                = var.prefix
  backup_retention_days = var.backup_retention_days
  bootstrap_dir         = "${path.root}/../scripts/node"
}

module "registry" {
  source = "./modules/registry"
  prefix = var.prefix
}

module "database" {
  source                = "./modules/database"
  prefix                = var.prefix
  region                = var.region
  bucket                = module.storage.files_bucket
  ami_id                = data.aws_ami.ubuntu.id
  instance_type         = var.db_instance_type
  instance_profile_name = var.instance_profile_name
  db_sg_id              = module.security.db_sg_id
  db_subnet_ids         = module.network.subnet_ids.db
  azs                   = var.azs
  app_cidrs             = module.network.subnet_cidrs.app
  db_cidrs              = module.network.subnet_cidrs.db
  primary_ip            = local.primary_ip
  replica_ip            = local.replica_ip
  postgres_version      = var.postgres_version
  password_min_length   = var.password_min_length
  backup_retention_days = var.backup_retention_days
  backup_every_minutes  = var.rpo_minutes

  # boot scripts and secrets must exist before the VMs boot
  depends_on = [module.storage, module.secrets, module.network]
}

module "cluster" {
  source                = "./modules/cluster"
  prefix                = var.prefix
  region                = var.region
  bucket                = module.storage.files_bucket
  ami_id                = data.aws_ami.ubuntu.id
  instance_type         = var.node_instance_type
  instance_profile_name = var.instance_profile_name
  nodes_sg_id           = module.security.nodes_sg_id
  app_subnet_ids        = module.network.subnet_ids.app
  server_ip             = local.server_ip
  k3s_channel           = var.k3s_channel
  ecr_repository_url    = module.registry.repository_url
  app_namespace         = local.app_namespace

  depends_on = [module.storage, module.secrets, module.network]
}

module "loadbalancer" {
  source            = "./modules/loadbalancer"
  prefix            = var.prefix
  region            = var.region
  vpc_id            = module.network.vpc_id
  alb_sg_id         = module.security.alb_sg_id
  public_subnet_ids = module.network.subnet_ids.public
  node_instance_ids = module.cluster.instance_ids
  logs_bucket       = module.storage.alb_logs_bucket
}

module "monitoring" {
  source             = "./modules/monitoring"
  prefix             = var.prefix
  region             = var.region
  alb_arn_suffix     = module.loadbalancer.arn_suffix
  tg_arn_suffix      = module.loadbalancer.target_group_arn_suffix
  node_instance_ids  = module.cluster.instance_ids
  db_instance_ids    = module.database.instance_ids
  alert_cpu_pct      = var.alert_cpu_pct
  alert_5xx_per_min  = var.alert_5xx_per_min
  hpa_cpu_target     = var.hpa_cpu_target
  rpo_minutes        = var.rpo_minutes
  monthly_budget_usd = var.monthly_budget_usd
  alert_email        = var.alert_email
  enable_budget      = var.enable_budget
}
