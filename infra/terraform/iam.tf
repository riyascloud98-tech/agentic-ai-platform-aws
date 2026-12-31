# Three roles, each with only what it needs:
#
#   execution role  ECS itself: pull images, write logs, read the app secrets
#   app role        internal API + worker: the documents bucket (+ Bedrock)
#   external role   partner API: Bedrock only (no S3)
#
# The web app container calls no AWS API and gets no task role.

data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    # Confused-deputy protection: only ECS acting for this account.
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:ecs:${var.region}:${local.account_id}:*"]
    }
  }
}

# ---------------------------------------------------------------- execution role

resource "aws_iam_role" "execution" {
  name               = "${local.name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
  # Set by the GitHub deploy (infra/bootstrap); empty when you deploy locally.
  permissions_boundary = var.iam_permissions_boundary_arn == "" ? null : var.iam_permissions_boundary_arn
}

# AWS managed: ECR pull + CloudWatch Logs for the awslogs driver.
resource "aws_iam_role_policy_attachment" "execution_managed" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

locals {
  app_secret_arns = compact([
    aws_secretsmanager_secret.django_secret_key.arn,
    aws_secretsmanager_secret.demo_user_password.arn,
    aws_db_instance.this.master_user_secret[0].secret_arn,
    var.llm_provider == "anthropic" ? aws_secretsmanager_secret.anthropic_api_key[0].arn : "",
  ])
}

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    sid       = "ReadAppSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = local.app_secret_arns
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name   = "read-app-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution_secrets.json
}

# ---------------------------------------------------------------- Bedrock (llm_provider = bedrock)

locals {
  bedrock_profiles = [var.bedrock_model_id, var.bedrock_fallback_model_id]
  # "global.anthropic.claude-opus-5-6" -> "anthropic.claude-opus-5-6"
  bedrock_models = [for id in local.bedrock_profiles : join(".", slice(split(".", id), 1, length(split(".", id))))]
  bedrock_profile_arns = [
    for id in local.bedrock_profiles : "arn:aws:bedrock:${var.region}:${local.account_id}:inference-profile/${id}"
  ]
}

data "aws_iam_policy_document" "bedrock" {
  # Call the cross-region inference profiles (streaming and non-streaming).
  statement {
    sid       = "InvokeInferenceProfiles"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = local.bedrock_profile_arns
  }

  # The profile routes to the foundation model in another Region; allow that
  # only when the request came through one of the profiles above.
  statement {
    sid     = "InvokeModelsThroughProfiles"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = flatten([
      for m in local.bedrock_models : [
        "arn:aws:bedrock:*::foundation-model/${m}*",
        "arn:aws:bedrock:::foundation-model/${m}*",
      ]
    ])
    condition {
      test     = "StringLike"
      variable = "bedrock:InferenceProfileArn"
      values   = local.bedrock_profile_arns
    }
  }
}

# ---------------------------------------------------------------- app role (internal API, worker)

resource "aws_iam_role" "app" {
  name               = "${local.name}-app-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
  # Set by the GitHub deploy (infra/bootstrap); empty when you deploy locally.
  permissions_boundary = var.iam_permissions_boundary_arn == "" ? null : var.iam_permissions_boundary_arn
}

# Baseline from IAM Policy Autopilot (static analysis of apps/knowledge/storage.py),
# narrowed to the three calls the code makes and to this one bucket. No KMS
# permissions: the bucket uses S3-managed keys (SSE-S3).
data "aws_iam_policy_document" "app_documents" {
  statement {
    sid       = "DocumentsReadWrite"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.documents.arn}/tenants/*"]
  }
}

resource "aws_iam_role_policy" "app_documents" {
  name   = "documents-bucket"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app_documents.json
}

resource "aws_iam_role_policy" "app_bedrock" {
  count = var.llm_provider == "bedrock" ? 1 : 0

  name   = "bedrock-claude"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.bedrock.json
}

# ---------------------------------------------------------------- external role (partner API)

resource "aws_iam_role" "external" {
  name               = "${local.name}-external-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
  # Set by the GitHub deploy (infra/bootstrap); empty when you deploy locally.
  permissions_boundary = var.iam_permissions_boundary_arn == "" ? null : var.iam_permissions_boundary_arn
}

resource "aws_iam_role_policy" "external_bedrock" {
  count = var.llm_provider == "bedrock" ? 1 : 0

  name   = "bedrock-claude"
  role   = aws_iam_role.external.id
  policy = data.aws_iam_policy_document.bedrock.json
}
