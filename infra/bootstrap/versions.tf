terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Local state on purpose: this small stack creates the S3 bucket that the
  # main stack keeps its state in. Keep terraform.tfstate somewhere safe, or
  # re-import the resources if you lose it.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Repo        = "agentic-ai-platform-aws"
      Stack       = "bootstrap"
    }
  }
}
