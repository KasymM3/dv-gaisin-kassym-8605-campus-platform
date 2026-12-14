module "network" {
  source = "./modules/network"

  prefix              = var.resource_prefix
  region              = var.aws_region
  availability_zone   = var.availability_zone
  vpc_cidr            = var.vpc_cidr
  public_subnet_cidr  = var.public_subnet_cidr
  private_subnet_cidr = var.private_subnet_cidr
}

module "security" {
  source = "./modules/security"

  prefix               = var.resource_prefix
  vpc_id               = module.network.vpc_id
  private_subnet_cidr  = var.private_subnet_cidr
  s3_prefix_list_id    = module.network.s3_prefix_list_id
  enable_https_ingress = var.enable_https_ingress
}

module "registry" {
  source = "./modules/registry"

  prefix = var.resource_prefix
}

module "storage" {
  source = "./modules/storage"

  prefix                = var.resource_prefix
  bucket_name_suffix    = var.bucket_name_suffix
  backup_retention_days = var.backup_retention_days
}

module "secrets" {
  source = "./modules/secrets"

  prefix = var.resource_prefix
}

module "iam" {
  source = "./modules/iam"

  prefix                         = var.resource_prefix
  existing_instance_profile_name = var.existing_instance_profile_name
  ecr_repository_arn             = module.registry.repository_arn
  storage_bucket_arn             = module.storage.storage_bucket_arn
  backup_bucket_arn              = module.storage.backup_bucket_arn
  secret_arns                    = module.secrets.arns
}

module "compute" {
  source = "./modules/compute"

  prefix              = var.resource_prefix
  region              = var.aws_region
  availability_zone   = var.availability_zone
  ami_id              = var.ami_id
  public_subnet_id    = module.network.public_subnet_id
  private_subnet_id   = module.network.private_subnet_id
  private_subnet_cidr = var.private_subnet_cidr
  security_groups     = module.security.security_groups
  instance_profiles   = module.iam.instance_profiles
  k3s_instance_type   = var.k3s_instance_type
  db_instance_type    = var.db_instance_type
  nat_instance_type   = var.nat_instance_type
  k3s_version         = var.k3s_version
  mysql_image         = var.mysql_image
  db_root_secret_name = module.secrets.names["db-root"]

  depends_on = [module.network, module.iam]
}

resource "aws_route" "private_egress" {
  route_table_id         = module.network.private_route_table_id
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = module.compute.nat_network_interface_id
}
