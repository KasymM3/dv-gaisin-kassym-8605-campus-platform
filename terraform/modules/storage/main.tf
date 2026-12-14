variable "prefix" {
  type = string
}

variable "bucket_name_suffix" {
  type = string
}

variable "backup_retention_days" {
  type = number
}

locals {
  suffix = var.bucket_name_suffix == "" ? "" : "-${var.bucket_name_suffix}"
}

resource "aws_s3_bucket" "this" {
  for_each = toset(["storage", "backups"])

  bucket = "${var.prefix}-${each.key}${local.suffix}"
  tags   = { Name = "${var.prefix}-${each.key}${local.suffix}" }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = aws_s3_bucket.this
  bucket   = each.value.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = aws_s3_bucket.this
  bucket   = each.value.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# The project uses SSE-S3 for both buckets. Bucket policy requires TLS.
#trivy:ignore:AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = aws_s3_bucket.this
  bucket   = each.value.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_policy" "tls" {
  for_each = aws_s3_bucket.this
  bucket   = each.value.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [each.value.arn, "${each.value.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket = aws_s3_bucket.this["backups"].id

  rule {
    id     = "expire-backups"
    status = "Enabled"
    filter {}

    expiration {
      days = var.backup_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

output "storage_bucket_name" {
  value = aws_s3_bucket.this["storage"].bucket
}

output "storage_bucket_arn" {
  value = aws_s3_bucket.this["storage"].arn
}

output "backup_bucket_name" {
  value = aws_s3_bucket.this["backups"].bucket
}

output "backup_bucket_arn" {
  value = aws_s3_bucket.this["backups"].arn
}
