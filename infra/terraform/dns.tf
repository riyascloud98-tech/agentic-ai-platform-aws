# Only when domain_name and route53_zone_id are set:
#   https://<domain>      -> public ALB
#   https://api.<domain>  -> partner API (API Gateway custom domain)

resource "aws_acm_certificate" "this" {
  count = local.use_domain ? 1 : 0

  domain_name               = var.domain_name
  subject_alternative_names = [local.api_domain]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = local.use_domain ? {
    for o in aws_acm_certificate.this[0].domain_validation_options : o.domain_name => o
  } : {}

  zone_id         = var.route53_zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "this" {
  count = local.use_domain ? 1 : 0

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]
}

resource "aws_route53_record" "app" {
  count = local.use_domain ? 1 : 0

  zone_id = var.route53_zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = true
  }
}

resource "aws_apigatewayv2_domain_name" "partner" {
  count = local.use_domain ? 1 : 0

  domain_name = local.api_domain

  domain_name_configuration {
    certificate_arn = aws_acm_certificate_validation.this[0].certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
}

resource "aws_apigatewayv2_api_mapping" "partner" {
  count = local.use_domain ? 1 : 0

  api_id      = aws_apigatewayv2_api.partner.id
  domain_name = aws_apigatewayv2_domain_name.partner[0].id
  stage       = aws_apigatewayv2_stage.default.id
}

resource "aws_route53_record" "partner_api" {
  count = local.use_domain ? 1 : 0

  zone_id = var.route53_zone_id
  name    = local.api_domain
  type    = "A"

  alias {
    name                   = aws_apigatewayv2_domain_name.partner[0].domain_name_configuration[0].target_domain_name
    zone_id                = aws_apigatewayv2_domain_name.partner[0].domain_name_configuration[0].hosted_zone_id
    evaluate_target_health = false
  }
}
