variable "prefix" {
  type = string
}

variable "existing_instance_profile_name" {
  type = string
}

variable "ecr_repository_arn" {
  type = string
}

variable "storage_bucket_arn" {
  type = string
}

variable "backup_bucket_arn" {
  type = string
}

variable "secret_arns" {
  type = map(string)
}
