variable "prefix" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_cidr" {
  type = string
}

variable "s3_prefix_list_id" {
  type = string
}

variable "enable_https_ingress" {
  type = bool
}
