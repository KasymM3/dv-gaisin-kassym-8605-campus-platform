output "security_groups" {
  value = { for name, group in aws_security_group.server : name => group.id }
}
