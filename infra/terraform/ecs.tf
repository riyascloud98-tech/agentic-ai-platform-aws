# One backend image runs as three services (SERVICE_ROLE), plus the web app.
#
#   web           ALB "/"         nginx :3000
#   api-internal  ALB "/api/*"    Django :8001 (runs migrations + demo seed)
#   api-external  API Gateway     Django :8000 (registered in Cloud Map)
#   worker        -               background jobs and schedules

resource "aws_ecs_cluster" "this" {
  name = local.name

  setting {
    name  = "containerInsights"
    value = var.low_cost ? "disabled" : "enabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = local.capacity_provider
    weight            = 1
  }
}

resource "aws_cloudwatch_log_group" "service" {
  for_each = toset(["web", "api-internal", "api-external", "worker"])

  name              = "/ecs/${local.name}/${each.key}"
  retention_in_days = var.log_retention_days
}

locals {
  backend_image  = "${aws_ecr_repository.this["backend"].repository_url}:${var.image_tag}"
  frontend_image = "${aws_ecr_repository.this["frontend"].repository_url}:${var.image_tag}"
  db_secret_arn  = aws_db_instance.this.master_user_secret[0].secret_arn

  backend_env = merge(
    {
      DB_HOST                     = aws_db_instance.this.address
      DB_PORT                     = tostring(aws_db_instance.this.port)
      DB_NAME                     = aws_db_instance.this.db_name
      DB_USER                     = aws_db_instance.this.username
      DB_SSLMODE                  = "require"
      AWS_REGION                  = var.region
      S3_BUCKET                   = aws_s3_bucket.documents.bucket
      LLM_PROVIDER                = var.llm_provider
      LLM_MODEL                   = var.anthropic_model
      LLM_BEDROCK_MODEL           = var.bedrock_model_id
      LLM_BEDROCK_FALLBACK_MODEL  = var.bedrock_fallback_model_id
      LLM_EFFORT                  = var.llm_effort
      DJANGO_CSRF_TRUSTED_ORIGINS = local.app_url
    },
    var.enable_cache ? {
      REDIS_URL = "rediss://${aws_elasticache_replication_group.this[0].primary_endpoint_address}:6379/0"
    } : {}
  )

  backend_secrets = concat(
    [
      { name = "DJANGO_SECRET_KEY", valueFrom = aws_secretsmanager_secret.django_secret_key.arn },
      # RDS keeps the password as JSON {"username", "password"}; take one key.
      { name = "DB_PASSWORD", valueFrom = "${local.db_secret_arn}:password::" },
    ],
    var.llm_provider == "anthropic" ? [
      { name = "ANTHROPIC_API_KEY", valueFrom = aws_secretsmanager_secret.anthropic_api_key[0].arn },
    ] : []
  )

  log_options = {
    for svc in ["web", "api-internal", "api-external", "worker"] : svc => {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.service[svc].name
        awslogs-region        = var.region
        awslogs-stream-prefix = svc
      }
    }
  }

  # ECS does not use the image's HEALTHCHECK; define it per container.
  backend_health = {
    for svc, port in { "api-internal" = 8001, "api-external" = 8000 } : svc => {
      command                         = ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:${port}/health/live', timeout=2)"]
      interval                        = 15
      timeout                         = 5
      retries                         = 3
      startPeriod                     = 60
    }
  }
}

# ---------------------------------------------------------------- task definitions

resource "aws_ecs_task_definition" "web" {
  family                   = "${local.name}-web"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_sizes["web"].cpu
  memory                   = var.task_sizes["web"].memory
  execution_role_arn       = aws_iam_role.execution.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name             = "web"
    image            = local.frontend_image
    essential        = true
    portMappings     = [{ containerPort = 3000, protocol = "tcp" }]
    logConfiguration = local.log_options["web"]
  }])
}

resource "aws_ecs_task_definition" "api_internal" {
  family                   = "${local.name}-api-internal"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_sizes["api-internal"].cpu
  memory                   = var.task_sizes["api-internal"].memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.app.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "api"
    image        = local.backend_image
    essential    = true
    portMappings = [{ containerPort = 8001, protocol = "tcp" }]
    environment = [for k, v in merge(local.backend_env, {
      SERVICE_ROLE         = "internal"
      PORT                 = "8001"
      SEED_DEMO            = tostring(var.seed_demo_data)
      DJANGO_ALLOWED_HOSTS = local.use_domain ? var.domain_name : aws_lb.public.dns_name
    }) : { name = k, value = v }]
    secrets = concat(local.backend_secrets, [
      { name = "DEMO_USER_PASSWORD", valueFrom = aws_secretsmanager_secret.demo_user_password.arn },
    ])
    healthCheck      = local.backend_health["api-internal"]
    logConfiguration = local.log_options["api-internal"]
  }])

  depends_on = [aws_secretsmanager_secret_version.django_secret_key, aws_secretsmanager_secret_version.demo_user_password]
}

resource "aws_ecs_task_definition" "api_external" {
  family                   = "${local.name}-api-external"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_sizes["api-external"].cpu
  memory                   = var.task_sizes["api-external"].memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.external.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = "api"
    image        = local.backend_image
    essential    = true
    portMappings = [{ containerPort = 8000, protocol = "tcp" }]
    environment = [for k, v in merge(local.backend_env, {
      SERVICE_ROLE = "external"
      PORT         = "8000"
      # Reached only through the VPC link (its security group is the only
      # inbound source); API Gateway forwards the task address as Host.
      DJANGO_ALLOWED_HOSTS = "*"
    }) : { name = k, value = v }]
    secrets          = local.backend_secrets
    healthCheck      = local.backend_health["api-external"]
    logConfiguration = local.log_options["api-external"]
  }])

  depends_on = [aws_secretsmanager_secret_version.django_secret_key]
}

resource "aws_ecs_task_definition" "worker" {
  family                   = "${local.name}-worker"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_sizes["worker"].cpu
  memory                   = var.task_sizes["worker"].memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.app.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "worker"
    image     = local.backend_image
    essential = true
    environment = [for k, v in merge(local.backend_env, {
      SERVICE_ROLE         = "worker"
      DJANGO_ALLOWED_HOSTS = "localhost"
    }) : { name = k, value = v }]
    secrets          = local.backend_secrets
    stopTimeout      = 60 # the worker finishes its current job on SIGTERM
    logConfiguration = local.log_options["worker"]
  }])

  depends_on = [aws_secretsmanager_secret_version.django_secret_key]
}

# ---------------------------------------------------------------- services

resource "aws_ecs_service" "web" {
  name            = "web"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.web.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = local.capacity_provider
    weight            = 1
  }

  network_configuration {
    subnets          = local.task_subnet_ids
    security_groups  = [aws_security_group.web.id]
    assign_public_ip = local.assign_public_ip
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.web.arn
    container_name   = "web"
    container_port   = 3000
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  health_check_grace_period_seconds = 30
  propagate_tags                    = "SERVICE"

  depends_on = [aws_lb_listener.http]
}

resource "aws_ecs_service" "api_internal" {
  name            = "api-internal"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.api_internal.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = local.capacity_provider
    weight            = 1
  }

  network_configuration {
    subnets          = local.task_subnet_ids
    security_groups  = [aws_security_group.api_internal.id]
    assign_public_ip = local.assign_public_ip
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.api.arn
    container_name   = "api"
    container_port   = 8001
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # Migrations run before gunicorn starts.
  health_check_grace_period_seconds = 120
  propagate_tags                    = "SERVICE"

  lifecycle {
    ignore_changes = [desired_count] # owned by autoscaling when enabled
  }

  depends_on = [aws_lb_listener_rule.api]
}

resource "aws_ecs_service" "api_external" {
  name            = "api-external"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.api_external.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = local.capacity_provider
    weight            = 1
  }

  network_configuration {
    subnets          = local.task_subnet_ids
    security_groups  = [aws_security_group.api_external.id]
    assign_public_ip = local.assign_public_ip
  }

  service_registries {
    registry_arn   = aws_service_discovery_service.api_external.arn
    container_name = "api"
    container_port = 8000
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  propagate_tags = "SERVICE"
}

resource "aws_ecs_service" "worker" {
  name            = "worker"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.worker.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = local.capacity_provider
    weight            = 1
  }

  network_configuration {
    subnets          = local.task_subnet_ids
    security_groups  = [aws_security_group.worker.id]
    assign_public_ip = local.assign_public_ip
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  propagate_tags = "SERVICE"
}

# ---------------------------------------------------------------- autoscaling (optional)

resource "aws_appautoscaling_target" "api_internal" {
  count = var.api_internal_max_count > 1 ? 1 : 0

  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.this.name}/${aws_ecs_service.api_internal.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = 1
  max_capacity       = var.api_internal_max_count
}

resource "aws_appautoscaling_policy" "api_internal_cpu" {
  count = var.api_internal_max_count > 1 ? 1 : 0

  name               = "${local.name}-api-internal-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.api_internal[0].service_namespace
  resource_id        = aws_appautoscaling_target.api_internal[0].resource_id
  scalable_dimension = aws_appautoscaling_target.api_internal[0].scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = 60
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
