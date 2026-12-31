output "app_url" {
  description = "Open this in a browser."
  value       = local.app_url
}

output "partner_api_url" {
  description = "Base URL of the partner API (append /v1/...)."
  value       = local.use_domain ? "https://${local.api_domain}" : aws_apigatewayv2_api.partner.api_endpoint
}

output "ecr_backend_repository" {
  value = aws_ecr_repository.this["backend"].repository_url
}

output "ecr_frontend_repository" {
  value = aws_ecr_repository.this["frontend"].repository_url
}

output "ecs_cluster" {
  value = aws_ecs_cluster.this.name
}

output "ecs_services" {
  value = [aws_ecs_service.web.name, aws_ecs_service.api_internal.name, aws_ecs_service.api_external.name, aws_ecs_service.worker.name]
}

output "demo_password_command" {
  description = "Prints the password of the demo users (lead, agent)."
  value       = "aws secretsmanager get-secret-value --region ${var.region} --secret-id ${aws_secretsmanager_secret.demo_user_password.name} --query SecretString --output text"
}

output "anthropic_key_command" {
  description = "llm_provider = anthropic only: prompts for your Claude API key (hidden) and stores it."
  value       = var.llm_provider == "anthropic" ? "read -rsp 'Claude API key: ' KEY && aws secretsmanager put-secret-value --region ${var.region} --secret-id ${aws_secretsmanager_secret.anthropic_api_key[0].name} --secret-string \"$KEY\" >/dev/null; unset KEY" : null
}

output "region" {
  value = var.region
}
