data "aws_caller_identity" "current" {}
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  name       = "${var.project}-${var.environment}"
  account_id = data.aws_caller_identity.current.account_id
  azs        = slice(data.aws_availability_zones.available.names, 0, 2)

  use_domain = var.domain_name != "" && var.route53_zone_id != ""
  api_domain = local.use_domain ? "api.${var.domain_name}" : ""

  # Where tasks run: public subnets with a public IP (low cost, no NAT) or
  # private subnets behind the NAT gateway.
  task_subnet_ids  = var.low_cost ? aws_subnet.public[*].id : aws_subnet.private[*].id
  assign_public_ip = var.low_cost

  capacity_provider = var.low_cost ? "FARGATE_SPOT" : "FARGATE"

  app_url = local.use_domain ? "https://${var.domain_name}" : "http://${aws_lb.public.dns_name}"
}
