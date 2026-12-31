# What the GitHub deploy role may do: exactly the actions the main stack's
# Terraform and scripts/deploy.sh / destroy.sh call, no "service:*" and no
# AWS managed admin policy.
#
#   * Resources are limited to the stack's names (<project>-<environment>...)
#     wherever the service supports it. EC2 networking, API Gateway, Cloud Map,
#     Application Auto Scaling, ElastiCache and ACM create calls only accept
#     "*": those statements list only the create/update/delete calls the stack
#     makes, and the region guard below still applies.
#   * IAM: only roles named <name>-*, only with the task boundary attached,
#     only passed to ECS tasks. The deploy role cannot change itself (/ci/).
#   * It can read the app's own secrets (the Terraform provider reads them
#     back) but no other secret in the account.
#
# Split in three managed policies to stay under the 6,144-character limit.

locals {
  n  = local.name
  ar = local.arn_region

  task_role_arns = [for r in ["ecs-execution", "app-task", "external-task"] : "arn:aws:iam::${local.account_id}:role/${local.n}-${r}"]
}

# ================================================================ 1. state, reads, IAM, guard rails

data "aws_iam_policy_document" "deploy_core" {
  statement {
    sid       = "StateBucketList"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${local.state_key}*"]
    }
  }
  statement {
    sid       = "StateObjects" # the state file and its lock file (use_lockfile)
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/${local.state_key}", "${aws_s3_bucket.state.arn}/${local.state_key}.tflock"]
  }

  # Describe/List/Get only. No secret values, no S3 objects, no log events.
  statement {
    sid = "ReadOnly"
    actions = [
      "sts:GetCallerIdentity",
      "ec2:Describe*",
      "ecs:Describe*", "ecs:List*",
      "ecr:GetAuthorizationToken", "ecr:DescribeRepositories", "ecr:DescribeImages", "ecr:ListImages",
      "ecr:ListTagsForResource", "ecr:GetLifecyclePolicy", "ecr:GetRepositoryPolicy",
      "elasticloadbalancing:Describe*",
      "application-autoscaling:Describe*", "application-autoscaling:ListTagsForResource",
      "rds:Describe*", "rds:ListTagsForResource",
      "elasticache:Describe*", "elasticache:ListTagsForResource",
      "logs:DescribeLogGroups", "logs:DescribeLogStreams", "logs:ListTagsForResource", "logs:ListTagsLogGroup",
      "logs:DescribeResourcePolicies", "logs:GetLogDelivery", "logs:ListLogDeliveries",
      "cloudwatch:DescribeAlarms", "cloudwatch:ListTagsForResource",
      "events:DescribeRule", "events:ListTargetsByRule", "events:ListTagsForResource",
      "sns:GetTopicAttributes", "sns:GetSubscriptionAttributes", "sns:ListSubscriptionsByTopic", "sns:ListTagsForResource",
      "secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy", "secretsmanager:ListSecretVersionIds",
      "servicediscovery:Get*", "servicediscovery:List*",
      "route53:GetHostedZone", "route53:ListHostedZones", "route53:ListHostedZonesByName",
      "route53:ListResourceRecordSets", "route53:GetChange", "route53:ListTagsForResource",
      "acm:DescribeCertificate", "acm:ListCertificates", "acm:ListTagsForCertificate",
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:GetPolicy", "iam:GetPolicyVersion",
      "kms:DescribeKey",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ReadApiGateway"
    actions   = ["apigateway:GET"]
    resources = ["arn:aws:apigateway:${var.region}::/*"]
  }

  # ---- IAM: the three ECS roles only
  statement {
    sid = "ManageTaskRoles"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:TagRole", "iam:UntagRole", "iam:UpdateRole",
      "iam:UpdateRoleDescription", "iam:UpdateAssumeRolePolicy", "iam:PutRolePermissionsBoundary",
      "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:DetachRolePolicy",
    ]
    resources = local.task_role_arns
  }
  statement {
    sid       = "AttachOnlyTheEcsExecutionPolicy"
    actions   = ["iam:AttachRolePolicy"]
    resources = local.task_role_arns
    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values   = ["arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"]
    }
  }
  statement {
    sid       = "PassTaskRolesToEcsOnly"
    actions   = ["iam:PassRole"]
    resources = local.task_role_arns
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
  statement {
    sid       = "ServiceLinkedRoles" # created once per account by the services themselves
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/aws-service-role/*"]
    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values = [
        "ecs.amazonaws.com", "elasticloadbalancing.amazonaws.com", "rds.amazonaws.com",
        "elasticache.amazonaws.com", "ecs.application-autoscaling.amazonaws.com", "ops.apigateway.amazonaws.com",
      ]
    }
  }

  # ---- guard rails (explicit Deny wins over any Allow)
  statement {
    sid    = "DenyRolesWithoutTheBoundary"
    effect = "Deny"
    actions = [
      "iam:CreateRole", "iam:PutRolePermissionsBoundary", "iam:PutRolePolicy", "iam:AttachRolePolicy",
    ]
    resources = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.task_boundary.arn]
    }
  }
  statement {
    sid       = "DenyRemovingTheBoundary"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }
  statement {
    sid         = "DenyOtherRegions"
    effect      = "Deny"
    not_actions = ["iam:*", "sts:*", "route53:*"] # global services
    resources   = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }
}

# ================================================================ 2. network and compute

data "aws_iam_policy_document" "deploy_compute" {
  statement {
    sid = "Network" # EC2 create calls take no name-scoped resource
    actions = [
      "ec2:CreateVpc", "ec2:DeleteVpc", "ec2:ModifyVpcAttribute",
      "ec2:CreateSubnet", "ec2:DeleteSubnet", "ec2:ModifySubnetAttribute",
      "ec2:CreateInternetGateway", "ec2:DeleteInternetGateway", "ec2:AttachInternetGateway", "ec2:DetachInternetGateway",
      "ec2:CreateRouteTable", "ec2:DeleteRouteTable", "ec2:CreateRoute", "ec2:DeleteRoute", "ec2:ReplaceRoute",
      "ec2:AssociateRouteTable", "ec2:DisassociateRouteTable", "ec2:ReplaceRouteTableAssociation",
      "ec2:CreateNatGateway", "ec2:DeleteNatGateway",
      "ec2:AllocateAddress", "ec2:ReleaseAddress", "ec2:AssociateAddress", "ec2:DisassociateAddress",
      "ec2:CreateVpcEndpoint", "ec2:DeleteVpcEndpoints", "ec2:ModifyVpcEndpoint",
      "ec2:CreateSecurityGroup", "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress", "ec2:ModifySecurityGroupRules",
      "ec2:UpdateSecurityGroupRuleDescriptionsIngress", "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
      "ec2:CreateTags", "ec2:DeleteTags",
    ]
    resources = ["*"]
  }

  statement {
    sid = "Ecr"
    actions = [
      "ecr:CreateRepository", "ecr:DeleteRepository", "ecr:PutLifecyclePolicy", "ecr:DeleteLifecyclePolicy",
      "ecr:PutImageTagMutability", "ecr:PutImageScanningConfiguration", "ecr:TagResource", "ecr:UntagResource",
      "ecr:BatchDeleteImage", "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
    ]
    resources = ["arn:aws:ecr:${local.ar}:repository/${local.n}/*"]
  }

  statement {
    sid = "EcsClusterAndServices"
    actions = [
      "ecs:CreateCluster", "ecs:DeleteCluster", "ecs:UpdateCluster", "ecs:UpdateClusterSettings",
      "ecs:PutClusterCapacityProviders", "ecs:CreateService", "ecs:UpdateService", "ecs:DeleteService",
      "ecs:TagResource", "ecs:UntagResource",
    ]
    resources = [
      "arn:aws:ecs:${local.ar}:cluster/${local.n}",
      "arn:aws:ecs:${local.ar}:service/${local.n}/*",
      "arn:aws:ecs:${local.ar}:task-definition/${local.n}-*:*",
    ]
  }
  statement {
    sid       = "EcsTaskDefinitions" # registering is harmless without PassRole, which is scoped above
    actions   = ["ecs:RegisterTaskDefinition", "ecs:DeregisterTaskDefinition"]
    resources = ["*"]
  }

  statement {
    sid = "LoadBalancer"
    actions = [
      "elasticloadbalancing:CreateLoadBalancer", "elasticloadbalancing:DeleteLoadBalancer",
      "elasticloadbalancing:ModifyLoadBalancerAttributes", "elasticloadbalancing:SetSecurityGroups",
      "elasticloadbalancing:SetSubnets", "elasticloadbalancing:CreateTargetGroup",
      "elasticloadbalancing:DeleteTargetGroup", "elasticloadbalancing:ModifyTargetGroup",
      "elasticloadbalancing:ModifyTargetGroupAttributes", "elasticloadbalancing:CreateListener",
      "elasticloadbalancing:DeleteListener", "elasticloadbalancing:ModifyListener",
      "elasticloadbalancing:ModifyListenerAttributes", "elasticloadbalancing:CreateRule",
      "elasticloadbalancing:DeleteRule", "elasticloadbalancing:ModifyRule", "elasticloadbalancing:SetRulePriorities",
      "elasticloadbalancing:AddTags", "elasticloadbalancing:RemoveTags",
    ]
    resources = [
      "arn:aws:elasticloadbalancing:${local.ar}:loadbalancer/app/${local.n}/*",
      "arn:aws:elasticloadbalancing:${local.ar}:targetgroup/${local.n}-*/*",
      "arn:aws:elasticloadbalancing:${local.ar}:listener/app/${local.n}/*",
      "arn:aws:elasticloadbalancing:${local.ar}:listener-rule/app/${local.n}/*",
    ]
  }

  statement {
    sid = "AutoScaling" # internal API CPU scaling (api_internal_max_count > 1)
    actions = [
      "application-autoscaling:RegisterScalableTarget", "application-autoscaling:DeregisterScalableTarget",
      "application-autoscaling:PutScalingPolicy", "application-autoscaling:DeleteScalingPolicy",
      "application-autoscaling:TagResource", "application-autoscaling:UntagResource",
    ]
    resources = ["*"]
  }

  statement {
    sid = "PartnerApiGateway"
    actions = [
      "apigateway:POST", "apigateway:PUT", "apigateway:PATCH", "apigateway:DELETE",
      # Checked separately when a VPC link or stage is created with tags.
      "apigateway:TagResource", "apigateway:UntagResource",
    ]
    resources = [
      "arn:aws:apigateway:${var.region}::/apis", "arn:aws:apigateway:${var.region}::/apis/*",
      "arn:aws:apigateway:${var.region}::/vpclinks", "arn:aws:apigateway:${var.region}::/vpclinks/*",
      "arn:aws:apigateway:${var.region}::/domainnames", "arn:aws:apigateway:${var.region}::/domainnames/*",
      "arn:aws:apigateway:${var.region}::/tags/*",
    ]
  }

  statement {
    sid = "CloudMap" # private namespace for the partner API's service discovery
    actions = [
      "servicediscovery:CreatePrivateDnsNamespace", "servicediscovery:UpdatePrivateDnsNamespace",
      "servicediscovery:DeleteNamespace", "servicediscovery:CreateService", "servicediscovery:UpdateService",
      "servicediscovery:DeleteService", "servicediscovery:TagResource", "servicediscovery:UntagResource",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "CloudMapHostedZone" # Cloud Map creates/deletes its private zone with the caller's rights
    actions   = ["route53:CreateHostedZone", "route53:DeleteHostedZone"]
    resources = ["*"]
  }

  # Only with a custom domain.
  statement {
    sid = "Certificate"
    actions = [
      "acm:RequestCertificate", "acm:DeleteCertificate", "acm:AddTagsToCertificate", "acm:RemoveTagsFromCertificate",
    ]
    resources = ["*"]
  }
  dynamic "statement" {
    for_each = var.route53_zone_id == "" ? [] : [var.route53_zone_id]
    content {
      sid       = "DnsRecords"
      actions   = ["route53:ChangeResourceRecordSets"]
      resources = ["arn:aws:route53:::hostedzone/${statement.value}"]
    }
  }
}

# ================================================================ 3. data, secrets, monitoring

data "aws_iam_policy_document" "deploy_data" {
  statement {
    sid = "Database"
    actions = [
      "rds:CreateDBInstance", "rds:DeleteDBInstance", "rds:ModifyDBInstance", "rds:RebootDBInstance",
      "rds:CreateDBSubnetGroup", "rds:DeleteDBSubnetGroup", "rds:ModifyDBSubnetGroup",
      "rds:CreateDBSnapshot", "rds:AddTagsToResource", "rds:RemoveTagsFromResource",
    ]
    resources = [
      "arn:aws:rds:${local.ar}:db:${local.n}",
      "arn:aws:rds:${local.ar}:subgrp:${local.n}",
      "arn:aws:rds:${local.ar}:snapshot:${local.n}-*",
      "arn:aws:rds:${local.ar}:pg:*", # default parameter and option groups
      "arn:aws:rds:${local.ar}:og:*",
    ]
  }
  statement {
    sid = "DatabaseManagedPassword" # RDS stores the master password as rds!db-... with the caller's rights
    actions = [
      "secretsmanager:CreateSecret", "secretsmanager:TagResource", "secretsmanager:RotateSecret",
      "secretsmanager:DeleteSecret",
    ]
    resources = ["arn:aws:secretsmanager:${local.ar}:secret:rds!*"]
  }

  statement {
    sid = "Cache" # ElastiCache needs "*" here; only with enable_cache = true
    actions = [
      "elasticache:CreateReplicationGroup", "elasticache:DeleteReplicationGroup", "elasticache:ModifyReplicationGroup",
      "elasticache:CreateCacheSubnetGroup", "elasticache:DeleteCacheSubnetGroup", "elasticache:ModifyCacheSubnetGroup",
      "elasticache:AddTagsToResource", "elasticache:RemoveTagsFromResource",
    ]
    resources = ["*"]
  }

  statement {
    sid = "DocumentsBucket"
    actions = [
      "s3:CreateBucket", "s3:DeleteBucket", "s3:ListBucket", "s3:ListBucketVersions",
      "s3:GetBucket*", "s3:GetAccelerateConfiguration", "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration", "s3:GetEncryptionConfiguration",
      "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketOwnershipControls", "s3:PutBucketTagging", "s3:PutEncryptionConfiguration",
      "s3:PutLifecycleConfiguration",
    ]
    resources = ["arn:aws:s3:::${local.n}-documents-*"]
  }
  statement {
    sid       = "EmptyDocumentsBucketOnDestroy"
    actions   = ["s3:DeleteObject", "s3:DeleteObjectVersion"]
    resources = ["arn:aws:s3:::${local.n}-documents-*/*"]
  }

  statement {
    sid = "AppSecrets"
    actions = [
      "secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:RestoreSecret",
      "secretsmanager:UpdateSecret", "secretsmanager:PutSecretValue", "secretsmanager:GetSecretValue",
      "secretsmanager:TagResource", "secretsmanager:UntagResource",
    ]
    resources = ["arn:aws:secretsmanager:${local.ar}:secret:${local.n}/*"]
  }

  statement {
    sid = "LogGroups"
    actions = [
      "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy",
      "logs:TagResource", "logs:UntagResource", "logs:TagLogGroup", "logs:UntagLogGroup",
    ]
    resources = [
      "arn:aws:logs:${local.ar}:log-group:/ecs/${local.n}/*",
      "arn:aws:logs:${local.ar}:log-group:/aws/apigateway/${local.n}-*",
    ]
  }
  statement {
    sid = "ApiGatewayAccessLogs" # documented requirement for HTTP API access logging
    actions = [
      "logs:CreateLogDelivery", "logs:UpdateLogDelivery", "logs:DeleteLogDelivery", "logs:PutResourcePolicy",
    ]
    resources = ["*"]
  }

  statement {
    sid     = "Alarms"
    actions = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource"]
    resources = [
      "arn:aws:cloudwatch:${local.ar}:alarm:${local.n}-*",
      "arn:aws:cloudwatch:${local.ar}:alarm:TargetTracking-service/${local.n}/*", # created by auto scaling
    ]
  }
  statement {
    sid = "AlertsTopic"
    actions = [
      "sns:CreateTopic", "sns:DeleteTopic", "sns:SetTopicAttributes", "sns:Subscribe", "sns:Unsubscribe",
      "sns:TagResource", "sns:UntagResource",
    ]
    resources = ["arn:aws:sns:${local.ar}:${local.n}-alerts", "arn:aws:sns:${local.ar}:${local.n}-alerts:*"]
  }
  statement {
    sid       = "DeploymentFailedRule"
    actions   = ["events:PutRule", "events:DeleteRule", "events:PutTargets", "events:RemoveTargets", "events:TagResource", "events:UntagResource"]
    resources = ["arn:aws:events:${local.ar}:rule/${local.n}-*"]
  }
}

# ================================================================ attach

resource "aws_iam_policy" "deploy" {
  for_each = {
    core    = data.aws_iam_policy_document.deploy_core.json
    compute = data.aws_iam_policy_document.deploy_compute.json
    data    = data.aws_iam_policy_document.deploy_data.json
  }

  name        = "${local.name}-github-deploy-${each.key}"
  path        = "/ci/"
  description = "GitHub Actions deploy of ${local.name}: ${each.key}."
  policy      = each.value
}

resource "aws_iam_role_policy_attachment" "deploy" {
  for_each = aws_iam_policy.deploy

  role       = aws_iam_role.deploy.name
  policy_arn = each.value.arn
}
