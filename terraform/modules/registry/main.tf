variable "prefix" {
  type = string
}

resource "aws_ecr_repository" "app" {
  name                 = "${var.prefix}-app"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

output "repository_arn" {
  value = aws_ecr_repository.app.arn
}

output "repository_url" {
  value = aws_ecr_repository.app.repository_url
}
