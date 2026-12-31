# A small set of alarms (within the CloudWatch free tier of 10) plus failed
# ECS deployments, all to one SNS topic.

#trivy:ignore:AWS-0095 CloudWatch alarms can't publish to a topic encrypted with the AWS-managed SNS key; alarm messages hold no secrets.
resource "aws_sns_topic" "alerts" {
  name         = "${local.name}-alerts"
  display_name = "SupportPilot ${var.environment} alerts"
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid       = "CloudWatchAlarms"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "EventBridgeRules"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.ecs_deployment_failed.arn]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

resource "aws_sns_topic_subscription" "alert_email" {
  count = var.alert_email != "" ? 1 : 0

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

locals {
  alarm_actions = [aws_sns_topic.alerts.arn]

  alarms = {
    "alb-5xx" = {
      description = "The load balancer or the app returned 5xx errors"
      namespace   = "AWS/ApplicationELB"
      metric      = "HTTPCode_Target_5XX_Count"
      statistic   = "Sum"
      threshold   = 10
      operator    = "GreaterThanOrEqualToThreshold"
      dimensions  = { LoadBalancer = aws_lb.public.arn_suffix }
    }
    "api-unhealthy" = {
      description = "Internal API has no healthy task behind the load balancer"
      namespace   = "AWS/ApplicationELB"
      metric      = "HealthyHostCount"
      statistic   = "Minimum"
      threshold   = 1
      operator    = "LessThanThreshold"
      dimensions  = { LoadBalancer = aws_lb.public.arn_suffix, TargetGroup = aws_lb_target_group.api.arn_suffix }
    }
    "web-unhealthy" = {
      description = "Web app has no healthy task behind the load balancer"
      namespace   = "AWS/ApplicationELB"
      metric      = "HealthyHostCount"
      statistic   = "Minimum"
      threshold   = 1
      operator    = "LessThanThreshold"
      dimensions  = { LoadBalancer = aws_lb.public.arn_suffix, TargetGroup = aws_lb_target_group.web.arn_suffix }
    }
    "api-cpu-high" = {
      description = "Internal API CPU above 85%"
      namespace   = "AWS/ECS"
      metric      = "CPUUtilization"
      statistic   = "Average"
      threshold   = 85
      operator    = "GreaterThanThreshold"
      dimensions  = { ClusterName = aws_ecs_cluster.this.name, ServiceName = aws_ecs_service.api_internal.name }
    }
    "db-cpu-high" = {
      description = "Database CPU above 85%"
      namespace   = "AWS/RDS"
      metric      = "CPUUtilization"
      statistic   = "Average"
      threshold   = 85
      operator    = "GreaterThanThreshold"
      dimensions  = { DBInstanceIdentifier = aws_db_instance.this.identifier }
    }
    "db-storage-low" = {
      description = "Database free storage below 2 GiB"
      namespace   = "AWS/RDS"
      metric      = "FreeStorageSpace"
      statistic   = "Minimum"
      threshold   = 2147483648
      operator    = "LessThanThreshold"
      dimensions  = { DBInstanceIdentifier = aws_db_instance.this.identifier }
    }
    "partner-api-5xx" = {
      description = "Partner API returned 5xx errors"
      namespace   = "AWS/ApiGateway"
      metric      = "5xx"
      statistic   = "Sum"
      threshold   = 5
      operator    = "GreaterThanOrEqualToThreshold"
      dimensions  = { ApiId = aws_apigatewayv2_api.partner.id, Stage = "$default" }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  statistic           = each.value.statistic
  dimensions          = each.value.dimensions
  period              = 300
  evaluation_periods  = 1
  threshold           = each.value.threshold
  comparison_operator = each.value.operator
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
}

resource "aws_cloudwatch_event_rule" "ecs_deployment_failed" {
  name        = "${local.name}-ecs-deployment-failed"
  description = "An ECS deployment of ${local.name} failed or was rolled back"

  event_pattern = jsonencode({
    source        = ["aws.ecs"]
    "detail-type" = ["ECS Deployment State Change"]
    resources     = [{ prefix = "arn:aws:ecs:${var.region}:${local.account_id}:service/${local.name}/" }]
    detail        = { eventName = ["SERVICE_DEPLOYMENT_FAILED"] }
  })
}

resource "aws_cloudwatch_event_target" "ecs_deployment_failed" {
  rule = aws_cloudwatch_event_rule.ecs_deployment_failed.name
  arn  = aws_sns_topic.alerts.arn
}
