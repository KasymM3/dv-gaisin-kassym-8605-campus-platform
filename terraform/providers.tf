provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.resource_prefix
      ManagedBy = "Terraform"
    }
  }
}
