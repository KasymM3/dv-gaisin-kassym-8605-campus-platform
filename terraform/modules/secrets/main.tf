variable "prefix" {
  type = string
}

resource "aws_secretsmanager_secret" "this" {
  for_each = toset(["app-secret-key", "clickhouse", "db-admin", "db-app-ro", "db-app-rw", "db-root", "grafana"])

  name                    = "${var.prefix}/${each.key}"
  description             = "Secret placeholder for ${var.prefix} (${each.key})"
  recovery_window_in_days = 7
}

output "arns" {
  value = { for key, secret in aws_secretsmanager_secret.this : key => secret.arn }
}

output "names" {
  value = { for key, secret in aws_secretsmanager_secret.this : key => secret.name }
}
