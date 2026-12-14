variable "aws_region" {
  type        = string
  description = "AWS region for all project resources."
}

variable "availability_zone" {
  type        = string
  description = "Availability zone shared by the application, database and NAT."
}

variable "resource_prefix" {
  type        = string
  description = "Personal variant prefix used in resource names."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,40}[a-z0-9]$", var.resource_prefix))
    error_message = "Use a 3–42 character prefix made of lowercase letters, digits and hyphens."
  }
}

variable "vpc_cidr" {
  type        = string
  description = "IPv4 CIDR of the project VPC."
}

variable "public_subnet_cidr" {
  type        = string
  description = "IPv4 CIDR for k3s and the NAT instance."
}

variable "private_subnet_cidr" {
  type        = string
  description = "IPv4 CIDR for the MySQL instance."
}

variable "ami_id" {
  type        = string
  description = "Pinned Amazon Linux 2023 x86_64 AMI in the selected region."

  validation {
    condition     = can(regex("^ami-[0-9a-f]{17}$", var.ami_id))
    error_message = "Use a regional EC2 AMI ID."
  }
}

variable "k3s_instance_type" {
  type        = string
  description = "EC2 instance type for the single k3s server."
}

variable "db_instance_type" {
  type        = string
  description = "EC2 instance type for self-hosted MySQL."
}

variable "nat_instance_type" {
  type        = string
  description = "EC2 instance type for private subnet internet egress."
}

variable "k3s_version" {
  type        = string
  description = "Pinned k3s server version."

  validation {
    condition     = can(regex("^v[0-9]+[.][0-9]+[.][0-9]+[+]k3s[0-9]+$", var.k3s_version))
    error_message = "Use a full stable k3s release tag."
  }
}

variable "mysql_image" {
  type        = string
  description = "Official MySQL 8.4 image pinned by digest."

  validation {
    condition     = can(regex("^mysql:8[.]4[^@]*@sha256:[0-9a-f]{64}$", var.mysql_image))
    error_message = "Pin an official MySQL 8.4 image by SHA256 digest."
  }
}

variable "backup_retention_days" {
  type        = number
  description = "Expiration in days for backup objects."

  validation {
    condition     = var.backup_retention_days >= 1 && floor(var.backup_retention_days) == var.backup_retention_days
    error_message = "Use a positive integer for backup retention."
  }
}

variable "bucket_name_suffix" {
  type        = string
  default     = ""
  description = "Optional lowercase unique suffix if the default S3 bucket names are already taken."

  validation {
    condition     = var.bucket_name_suffix == "" || can(regex("^[a-z0-9]{1,10}$", var.bucket_name_suffix))
    error_message = "Use at most 10 lowercase letters or digits for the bucket suffix."
  }
}

variable "enable_https_ingress" {
  type        = bool
  default     = false
  description = "Open public TCP 443 after configuring TLS on the ingress."
}

variable "existing_instance_profile_name" {
  type        = string
  default     = null
  description = "Use a supplied profile, such as LabInstanceProfile, when the account does not allow creating EC2 IAM roles."
}
