terraform {
  # 1.11+ for write-only arguments: generated secrets go to Secrets Manager
  # without ever being written to the Terraform state.
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # State is local by default. For a team, copy backend.tf.example to
  # backend.tf and use an S3 bucket.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Repo        = "agentic-ai-platform-aws"
    }
  }
}
