# One-time setup for GitHub Actions deploys, applied from your laptop:
#
#   state bucket        S3 bucket for the main stack's Terraform state
#   OIDC provider       lets GitHub Actions sign in to AWS with short-lived
#                       tokens: no AWS keys stored in GitHub
#   deploy role         assumed only by this repo's jobs in the approved
#                       GitHub Environment; permissions in deploy_policy.tf
#   task boundary       permissions boundary: the most any role created by
#                       the pipeline can ever do, whatever its own policies say

data "aws_caller_identity" "current" {}

locals {
  name       = "${var.project}-${var.environment}"
  account_id = data.aws_caller_identity.current.account_id
  state_key  = "${var.project}/${var.environment}/terraform.tfstate"

  # ARN prefixes reused by the policies
  arn_region = "${var.region}:${local.account_id}"
}

# ---------------------------------------------------------------- Terraform state bucket

resource "aws_s3_bucket" "state" {
  bucket = "${var.project}-tfstate-${local.account_id}-${var.region}"
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled" # recover an older state if a run goes wrong
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# SSE-S3 is enough here: the state holds no secret values (see the main
# stack's secrets.tf), and a KMS key would cost $1/month.
#trivy:ignore:AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

data "aws_iam_policy_document" "state_bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---------------------------------------------------------------- GitHub OIDC

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # No thumbprint: AWS verifies GitHub's certificate through its trusted CAs.
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  oidc_sub_prefix   = var.github_oidc_sub_prefix != "" ? var.github_oidc_sub_prefix : "repo:${var.github_repository}"
  oidc_provider_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

data "aws_iam_policy_document" "deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Only jobs of this repo that run in the GitHub Environment (which has
    # required reviewers). Not other repos, not forks, not other branches'
    # jobs outside the environment.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.oidc_sub_prefix}:environment:${var.github_environment}"]
    }
  }
}

# Path /ci/ keeps this role outside role/<name>-*, the only roles the
# deploy policy lets it change: it cannot edit itself.
resource "aws_iam_role" "deploy" {
  name                 = "${local.name}-github-deploy"
  path                 = "/ci/"
  description          = "GitHub Actions (${var.github_repository}, environment ${var.github_environment}) deploys ${local.name} with Terraform."
  assume_role_policy   = data.aws_iam_policy_document.deploy_trust.json
  max_session_duration = 7200 # a first deploy (database included) takes ~20 min
}

# ---------------------------------------------------------------- permissions boundary for task roles

# Upper limit for the three ECS roles the main stack creates. The deploy role
# can only create roles that carry this boundary, so a change to the
# Terraform code cannot give a container more than this.
data "aws_iam_policy_document" "task_boundary" {
  statement {
    sid       = "PullImages"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid       = "PullProjectImages"
    actions   = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"]
    resources = ["arn:aws:ecr:${local.arn_region}:repository/${local.name}/*"]
  }
  statement {
    sid       = "WriteProjectLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:${local.arn_region}:log-group:/ecs/${local.name}/*"]
  }
  statement {
    sid     = "ReadProjectSecrets"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      "arn:aws:secretsmanager:${local.arn_region}:secret:${local.name}/*",
      "arn:aws:secretsmanager:${local.arn_region}:secret:rds!*", # the RDS-managed DB password
    ]
  }
  statement {
    sid       = "ProjectDocuments"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${local.name}-documents-*/tenants/*"]
  }
  statement {
    sid     = "InvokeClaude"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:*:${local.account_id}:inference-profile/*anthropic.*",
      "arn:aws:bedrock:*::foundation-model/anthropic.*",
      "arn:aws:bedrock:::foundation-model/anthropic.*",
    ]
  }
}

resource "aws_iam_policy" "task_boundary" {
  name        = "${local.name}-task-boundary"
  description = "Permissions boundary for the ${local.name} ECS roles."
  policy      = data.aws_iam_policy_document.task_boundary.json
}
