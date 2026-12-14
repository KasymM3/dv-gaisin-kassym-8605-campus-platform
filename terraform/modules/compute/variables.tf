variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "availability_zone" {
  type = string
}

variable "ami_id" {
  type = string
}

variable "public_subnet_id" {
  type = string
}

variable "private_subnet_id" {
  type = string
}

variable "private_subnet_cidr" {
  type = string
}

variable "security_groups" {
  type = map(string)
}

variable "instance_profiles" {
  type = map(string)
}

variable "k3s_instance_type" {
  type = string
}

variable "db_instance_type" {
  type = string
}

variable "nat_instance_type" {
  type = string
}

variable "k3s_version" {
  type = string
}

variable "mysql_image" {
  type = string
}

variable "db_root_secret_name" {
  type = string
}
