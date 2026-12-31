variable "region" {
  description = "Same Region as the main stack."
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Same as the main stack's project."
  type        = string
  default     = "supportpilot"
}

variable "environment" {
  description = "Same as the main stack's environment."
  type        = string
  default     = "demo"
}

variable "github_repository" {
  description = "owner/name of the GitHub repo whose Actions may deploy, e.g. octocat/agentic-ai-platform-aws."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use owner/name."
  }
}

variable "github_oidc_sub_prefix" {
  description = <<-EOT
    Start of the OIDC "sub" claim GitHub sends for the repo. Empty = repo:<github_repository>.
    Repos with immutable subjects (owner and repo IDs in the claim) need the exact value:
      gh api repos/<owner>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix
  EOT
  type        = string
  default     = ""

  validation {
    condition     = var.github_oidc_sub_prefix == "" || startswith(var.github_oidc_sub_prefix, "repo:")
    error_message = "Starts with repo:, e.g. repo:octocat@123/hello@456."
  }
}

variable "github_environment" {
  description = "GitHub Environment the deploy jobs run in. Only jobs in it can assume the deploy role; give it required reviewers."
  type        = string
  default     = "aws-demo"
}

variable "create_github_oidc_provider" {
  description = "false if the account already has the token.actions.githubusercontent.com OIDC provider (there can be only one)."
  type        = bool
  default     = true
}

variable "route53_zone_id" {
  description = "The hosted zone the main stack writes DNS records to, if you use a custom domain. Empty = no DNS permissions."
  type        = string
  default     = ""
}
