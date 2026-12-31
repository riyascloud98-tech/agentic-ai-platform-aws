# ---------------------------------------------------------------- basics

variable "region" {
  description = "AWS Region to deploy into."
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Short name used in every resource name."
  type        = string
  default     = "supportpilot"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.project))
    error_message = "Lowercase letters, digits and dashes, 3-21 characters."
  }
}

variable "environment" {
  description = "Environment name, e.g. demo, staging, prod."
  type        = string
  default     = "demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.environment))
    error_message = "Lowercase letters and digits, 2-10 characters."
  }
}

variable "low_cost" {
  description = <<-EOT
    true  = demo mode: no NAT gateway (tasks get public IPs, inbound still only
            from the load balancer / VPC link), Fargate Spot, single-AZ database.
    false = production layout: tasks in private subnets behind a NAT gateway,
            on-demand Fargate, Multi-AZ database.
  EOT
  type        = bool
  default     = true
}

variable "vpc_cidr" {
  description = "CIDR block of the VPC (a /16 is split into /20 subnets)."
  type        = string
  default     = "10.20.0.0/16"
}

# ---------------------------------------------------------------- domain (optional)

variable "domain_name" {
  description = "Optional domain for the web app, e.g. supportpilot.example.com. Empty = use the load balancer's DNS name over HTTP."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  description = "Route 53 public hosted zone that owns domain_name. Needed when domain_name is set."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------- application

variable "image_tag" {
  description = "Image tag (git commit) to run for the backend and frontend images. scripts/deploy.sh sets it."
  type        = string
  default     = "none"
}

variable "llm_provider" {
  description = "fake (offline, no cost), bedrock (Claude on Amazon Bedrock, signed with the task role) or anthropic (Claude API key in Secrets Manager)."
  type        = string
  default     = "fake"

  validation {
    condition     = contains(["fake", "bedrock", "anthropic"], var.llm_provider)
    error_message = "llm_provider must be fake, bedrock or anthropic."
  }
}

variable "bedrock_model_id" {
  description = "Bedrock inference profile ID of the main model."
  type        = string
  default     = "global.anthropic.claude-opus-5-6"
}

variable "bedrock_fallback_model_id" {
  description = "Bedrock inference profile ID used when the main model declines a request."
  type        = string
  default     = "global.anthropic.claude-opus-4-8"
}

variable "anthropic_model" {
  description = "Claude API model ID (llm_provider = anthropic)."
  type        = string
  default     = "claude-opus-5-6"
}

variable "llm_effort" {
  description = "Claude effort level: low, medium, high, xhigh or max."
  type        = string
  default     = "medium"
}

variable "seed_demo_data" {
  description = "Create the demo tenant, users, help articles and orders on start (idempotent)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------- sizing

variable "task_sizes" {
  description = "Fargate CPU units / memory MiB per service."
  type = map(object({
    cpu    = number
    memory = number
  }))
  default = {
    web          = { cpu = 256, memory = 512 }
    api-internal = { cpu = 512, memory = 1024 }
    api-external = { cpu = 256, memory = 512 }
    worker       = { cpu = 256, memory = 512 }
  }
}

variable "api_internal_max_count" {
  description = "Max tasks for the internal API. Above 1 turns on CPU target-tracking autoscaling."
  type        = number
  default     = 1
}

variable "db_instance_class" {
  description = "RDS PostgreSQL instance class."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_allocated_storage" {
  description = "Database storage in GiB (gp3)."
  type        = number
  default     = 20
}

variable "enable_cache" {
  description = "Create an ElastiCache for Valkey node (shared rate limits). Off by default to save cost; the app works without it."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- partner API

variable "partner_api_rate_limit" {
  description = "API Gateway steady-state requests per second for the partner API."
  type        = number
  default     = 20
}

variable "partner_api_burst_limit" {
  description = "API Gateway burst limit for the partner API."
  type        = number
  default     = 40
}

# ---------------------------------------------------------------- operations

variable "alert_email" {
  description = "Email that receives CloudWatch alarm notifications (confirm the AWS mail). Empty = no subscription."
  type        = string
  default     = ""
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention."
  type        = number
  default     = 14
}

variable "easy_destroy" {
  description = "Demo convenience: no final DB snapshot, no deletion protection, S3/ECR emptied on destroy, secrets deleted immediately. Set false for anything you want to keep."
  type        = bool
  default     = true
}

variable "iam_permissions_boundary_arn" {
  description = "Permissions boundary for the ECS roles. The GitHub deploy sets it (infra/bootstrap); leave empty for a local deploy."
  type        = string
  default     = ""
}
