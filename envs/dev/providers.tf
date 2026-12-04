terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }

    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }

  # Step 1 uses local state. We move to an S3 backend in the CI/CD step,
  # because GitHub Actions needs shared remote state to run `terraform plan`.
}

provider "aws" {
  region = var.aws_region

  # Applied automatically to every taggable resource
  default_tags {
    tags = {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
