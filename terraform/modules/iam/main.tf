locals {
  roles = toset(["k3s", "db", "nat"])

  workloads = var.existing_instance_profile_name == null ? local.roles : toset([])

  policies = {
    k3s = [
      {
        Sid      = "ReadRegistryAuth"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = ["*"]
      },
      {
        Sid      = "PullAppImage"
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = [var.ecr_repository_arn]
      },
      {
        Sid      = "ReadAppSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [for name in ["app-secret-key", "clickhouse", "db-app-ro", "db-app-rw", "grafana"] : var.secret_arns[name]]
      },
      {
        Sid      = "AssumeApplicationStorageRole"
        Effect   = "Allow"
        Action   = ["sts:AssumeRole"]
        Resource = [aws_iam_role.app_storage[0].arn]
      }
    ]
    db = [
      {
        Sid      = "ReadDatabaseSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [for name in ["db-admin", "db-app-ro", "db-app-rw", "db-root"] : var.secret_arns[name]]
      },
      {
        Sid      = "ListBackups"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [var.backup_bucket_arn]
      },
      {
        Sid      = "ReadAndWriteBackups"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"]
        Resource = ["${var.backup_bucket_arn}/*"]
      }
    ]
  }
}

resource "aws_iam_role" "server" {
  for_each = local.workloads

  name = "${var.prefix}-${each.key}-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  for_each = aws_iam_role.server

  role       = each.value.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "project" {
  for_each = var.existing_instance_profile_name == null ? local.policies : {}

  name = "${var.prefix}-${each.key}-access"
  role = aws_iam_role.server[each.key].name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = each.value
  })
}

resource "aws_iam_instance_profile" "server" {
  for_each = aws_iam_role.server

  name = "${var.prefix}-${each.key}-profile"
  role = each.value.name
}

output "instance_profiles" {
  value = {
    for name in local.roles : name => var.existing_instance_profile_name != null ? var.existing_instance_profile_name : aws_iam_instance_profile.server[name].name
  }
}

resource "aws_iam_role" "app_storage" {
  count = var.existing_instance_profile_name == null ? 1 : 0

  name = "${var.prefix}-app-storage"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = aws_iam_role.server["k3s"].arn }
    }]
  })
}

resource "aws_iam_role_policy" "app_storage" {
  count = length(aws_iam_role.app_storage)

  name = "${var.prefix}-app-storage"
  role = aws_iam_role.app_storage[0].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [var.storage_bucket_arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = ["${var.storage_bucket_arn}/*"]
      }
    ]
  })
}

output "app_storage_role_arn" {
  value = try(aws_iam_role.app_storage[0].arn, null)
}
