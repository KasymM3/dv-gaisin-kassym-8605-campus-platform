output "application_url" {
  description = "HTTP ingress address to use after deploying the app."
  value       = "http://${module.compute.k3s_public_ip}"
}

output "vpc_id" {
  description = "Project VPC ID."
  value       = module.network.vpc_id
}

output "subnet_ids" {
  description = "Public and private subnet IDs."
  value = {
    public  = module.network.public_subnet_id
    private = module.network.private_subnet_id
  }
}

output "instance_ids" {
  description = "Instance IDs for AWS Systems Manager Session Manager."
  value       = module.compute.instance_ids
}

output "mysql_private_ip" {
  description = "Private IPv4 address for the MySQL endpoint on TCP 3306."
  value       = module.compute.mysql_private_ip
}

output "nat_public_ip" {
  description = "Public egress IPv4 address for the private subnet."
  value       = module.compute.nat_public_ip
}

output "ecr_repository_url" {
  description = "Private ECR URL for application images."
  value       = module.registry.repository_url
}

output "s3_buckets" {
  description = "Application file and backup bucket names."
  value = {
    storage = module.storage.storage_bucket_name
    backups = module.storage.backup_bucket_name
  }
}

output "backup_retention_days" {
  description = "Configured expiry of current backup objects."
  value       = var.backup_retention_days
}

output "secret_names" {
  description = "Names of secret placeholders to populate outside Terraform."
  value       = module.secrets.names
}

output "app_storage_role_arn" {
  description = "S3-only IAM role assumed by the k3s host for the application."
  value       = module.iam.app_storage_role_arn
}
