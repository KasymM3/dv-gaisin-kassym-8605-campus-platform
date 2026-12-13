terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "aws_region" {
  description = "AWS region where the project ECR repository and k3s host run."
  type        = string
  default     = "us-east-1"
}

variable "resource_prefix" {
  description = "Prefix used by the already provisioned project resources."
  type        = string
  default     = "dv-gaisin-kassym-8605"
}

variable "github_repository_subject" {
  description = "Case-sensitive immutable GitHub OIDC owner@ID/repository@ID subject segment."
  type        = string
  default     = "KasymM3@71558325/dv-gaisin-kassym-8605-campus-platform@1493870771"
}

variable "existing_oidc_provider_arn" {
  description = "ARN of an existing GitHub OIDC provider in the account, if one is already managed elsewhere."
  type        = string
  default     = null
}

provider "aws" {
  region = var.aws_region
}

data "aws_ecr_repository" "app" {
  name = "${var.resource_prefix}-app"
}

data "aws_instance" "k3s" {
  filter {
    name   = "tag:Name"
    values = ["${var.resource_prefix}-k3s"]
  }

  filter {
    name   = "instance-state-name"
    values = ["running", "stopped"]
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.existing_oidc_provider_arn == null ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  oidc_provider_arn = var.existing_oidc_provider_arn != null ? var.existing_oidc_provider_arn : aws_iam_openid_connect_provider.github[0].arn
  subjects = {
    deploy  = "repo:${var.github_repository_subject}:ref:refs/heads/main"
    release = "repo:${var.github_repository_subject}:environment:prod"
  }
}

resource "aws_ssm_document" "deployment" {
  name            = "${var.resource_prefix}-deployment"
  document_type   = "Command"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Deploy or roll back the Gym classes application on the project k3s host."
    parameters = {
      Mode = {
        type              = "String"
        interpolationType = "ENV_VAR"
        allowedValues     = ["deploy", "rollback"]
      }
      Digest = {
        type              = "String"
        interpolationType = "ENV_VAR"
        allowedPattern    = "^(sha256:[0-9a-f]{64})?$"
        default           = ""
      }
      Commit = {
        type              = "String"
        interpolationType = "ENV_VAR"
        allowedPattern    = "^([0-9a-f]{40})?$"
        default           = ""
      }
      Version = {
        type              = "String"
        interpolationType = "ENV_VAR"
        allowedPattern    = "^(git-[0-9a-f]{12}|v[0-9]+[.][0-9]+[.][0-9]+)?$"
        default           = ""
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "updateGymClasses"
      inputs = {
        timeoutSeconds = "300"
        runCommand = [templatefile("${path.module}/deployment.sh.tftpl", {
          prefix         = var.resource_prefix
          repository_url = data.aws_ecr_repository.app.repository_url
        })]
      }
    }]
  })
}

resource "aws_iam_role" "github" {
  for_each = local.subjects
  name     = "${var.resource_prefix}-github-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = each.value
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github" {
  for_each = aws_iam_role.github
  name     = "${var.resource_prefix}-deploy"
  role     = each.value.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadRegistryAuth"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid    = "PublishProjectImages"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
          "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload",
          "ecr:PutImage", "ecr:UploadLayerPart"
        ]
        Resource = data.aws_ecr_repository.app.arn
      },
      {
        Sid      = "RunProjectDeployment"
        Effect   = "Allow"
        Action   = ["ssm:SendCommand"]
        Resource = [aws_ssm_document.deployment.arn, data.aws_instance.k3s.arn]
      },
      {
        Sid      = "ReadCommandResult"
        Effect   = "Allow"
        Action   = ["ssm:GetCommandInvocation"]
        Resource = "*"
      }
    ]
  })
}

output "github_variables" {
  description = "Repository variables for main and production environment variables for v* releases."
  value = {
    AWS_REGION      = var.aws_region
    AWS_DEPLOY_ROLE = aws_iam_role.github["deploy"].arn
    ECR_REPOSITORY  = data.aws_ecr_repository.app.name
    SSM_DOCUMENT    = aws_ssm_document.deployment.name
    K3S_INSTANCE_ID = data.aws_instance.k3s.id
    APP_URL         = "http://${data.aws_instance.k3s.public_ip}"
  }
}

output "release_role" {
  description = "Set AWS_RELEASE_ROLE in the protected prod GitHub Environment."
  value       = aws_iam_role.github["release"].arn
}
