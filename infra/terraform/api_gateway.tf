# Partner API:
#   caller -> API Gateway (HTTP API: TLS, throttling, access logs)
#          -> VPC link -> Cloud Map -> external API tasks (private, port 8000)
#
# Cloud Map service discovery replaces an internal load balancer here: same
# private path, but about US$16-20/month cheaper.

resource "aws_service_discovery_private_dns_namespace" "this" {
  name        = "${local.name}.internal"
  description = "Private service discovery for ${local.name}"
  vpc         = aws_vpc.this.id
}

resource "aws_service_discovery_service" "api_external" {
  name = "api-external"

  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.this.id
    routing_policy = "MULTIVALUE"
    dns_records {
      type = "SRV" # carries the port, which API Gateway needs
      ttl  = 10
    }
  }

  # No health_check_custom_config block: its only setting is deprecated, and
  # the empty block makes the AWS provider replace this service on every
  # apply (which fails while tasks are registered). ECS still deregisters
  # tasks that stop or fail their container health check.
}

resource "aws_apigatewayv2_api" "partner" {
  name          = "${local.name}-partner"
  protocol_type = "HTTP"
  description   = "SupportPilot partner API"
  # Callers must use the custom domain when one is configured.
  disable_execute_api_endpoint = local.use_domain
}

resource "aws_apigatewayv2_vpc_link" "this" {
  name               = local.name
  subnet_ids         = local.task_subnet_ids
  security_group_ids = [aws_security_group.vpc_link.id]
}

resource "aws_apigatewayv2_integration" "external_api" {
  api_id               = aws_apigatewayv2_api.partner.id
  integration_type     = "HTTP_PROXY"
  integration_method   = "ANY"
  integration_uri      = aws_service_discovery_service.api_external.arn
  connection_type      = "VPC_LINK"
  connection_id        = aws_apigatewayv2_vpc_link.this.id
  timeout_milliseconds = 30000
}

resource "aws_apigatewayv2_route" "v1" {
  api_id    = aws_apigatewayv2_api.partner.id
  route_key = "ANY /v1/{proxy+}"
  target    = "integrations/${aws_apigatewayv2_integration.external_api.id}"
}

resource "aws_cloudwatch_log_group" "partner_api" {
  name              = "/aws/apigateway/${local.name}-partner"
  retention_in_days = var.log_retention_days
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.partner.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_rate_limit  = var.partner_api_rate_limit
    throttling_burst_limit = var.partner_api_burst_limit
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.partner_api.arn
    format = jsonencode({
      requestId      = "$context.requestId"
      ip             = "$context.identity.sourceIp"
      method         = "$context.httpMethod"
      path           = "$context.path"
      status         = "$context.status"
      latencyMs      = "$context.responseLatency"
      integrationErr = "$context.integrationErrorMessage"
    })
  }
}
