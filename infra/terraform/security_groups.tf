# Inbound is opened only where traffic must come from:
#   internet -> ALB -> web / internal API
#   API Gateway VPC link -> external API
#   tasks -> database / cache
# Outbound is open for the tasks (ECR, Secrets Manager, Bedrock / Claude API).

resource "aws_security_group" "alb" {
  name        = "${local.name}-alb"
  description = "Public load balancer"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet (redirects to HTTPS when a domain is set)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  count = local.use_domain ? 1 : 0

  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "alb_to_web" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 3000
  to_port                      = 3000
}

resource "aws_vpc_security_group_egress_rule" "alb_to_api" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.api_internal.id
  ip_protocol                  = "tcp"
  from_port                    = 8001
  to_port                      = 8001
}

resource "aws_security_group" "vpc_link" {
  name        = "${local.name}-vpc-link"
  description = "API Gateway VPC link to the external API"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-vpc-link" }
}

resource "aws_vpc_security_group_egress_rule" "vpc_link_to_external" {
  security_group_id            = aws_security_group.vpc_link.id
  referenced_security_group_id = aws_security_group.api_external.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
}

# ---- tasks

resource "aws_security_group" "web" {
  name        = "${local.name}-web"
  description = "Web app tasks"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-web" }
}

resource "aws_security_group" "api_internal" {
  name        = "${local.name}-api-internal"
  description = "Internal API tasks"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-api-internal" }
}

resource "aws_security_group" "api_external" {
  name        = "${local.name}-api-external"
  description = "External (partner) API tasks"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-api-external" }
}

resource "aws_security_group" "worker" {
  name        = "${local.name}-worker"
  description = "Worker tasks (no inbound)"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-worker" }
}

resource "aws_vpc_security_group_ingress_rule" "web_from_alb" {
  security_group_id            = aws_security_group.web.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 3000
  to_port                      = 3000
}

resource "aws_vpc_security_group_ingress_rule" "api_internal_from_alb" {
  security_group_id            = aws_security_group.api_internal.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8001
  to_port                      = 8001
}

resource "aws_vpc_security_group_ingress_rule" "api_external_from_vpc_link" {
  security_group_id            = aws_security_group.api_external.id
  referenced_security_group_id = aws_security_group.vpc_link.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
}

locals {
  task_security_groups = {
    web          = aws_security_group.web.id
    api_internal = aws_security_group.api_internal.id
    api_external = aws_security_group.api_external.id
    worker       = aws_security_group.worker.id
  }
  backend_security_groups = { for k, v in local.task_security_groups : k => v if k != "web" }
}

# HTTPS out: ECR image pulls, Secrets Manager, CloudWatch Logs, S3, Bedrock or
# the Claude API. No VPC interface endpoints, to keep the demo cheap.
#trivy:ignore:AWS-0104 Tasks need HTTPS to AWS APIs and the LLM endpoint; only port 443 is open.
resource "aws_vpc_security_group_egress_rule" "tasks_https" {
  for_each = local.task_security_groups

  security_group_id = each.value
  description       = "HTTPS to AWS APIs and the LLM endpoint"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "backend_to_db" {
  for_each = local.backend_security_groups

  security_group_id            = each.value
  description                  = "PostgreSQL"
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_egress_rule" "backend_to_cache" {
  for_each = var.enable_cache ? local.backend_security_groups : {}

  security_group_id            = each.value
  description                  = "Valkey"
  referenced_security_group_id = aws_security_group.cache[0].id
  ip_protocol                  = "tcp"
  from_port                    = 6379
  to_port                      = 6379
}

# ---- data stores

resource "aws_security_group" "db" {
  name        = "${local.name}-db"
  description = "PostgreSQL"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-db" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_tasks" {
  for_each = {
    api_internal = aws_security_group.api_internal.id
    api_external = aws_security_group.api_external.id
    worker       = aws_security_group.worker.id
  }

  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_security_group" "cache" {
  count = var.enable_cache ? 1 : 0

  name        = "${local.name}-cache"
  description = "Valkey"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-cache" }
}

resource "aws_vpc_security_group_ingress_rule" "cache_from_apis" {
  for_each = var.enable_cache ? {
    api_internal = aws_security_group.api_internal.id
    api_external = aws_security_group.api_external.id
  } : {}

  security_group_id            = aws_security_group.cache[0].id
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 6379
  to_port                      = 6379
}
