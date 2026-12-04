# Bootstrap: created ONCE, with LOCAL state, before the main configuration can use remote state.
# It holds what the main configuration depends on but cannot create itself:
#   - the S3 bucket that stores its Terraform state
#   - the GitHub OIDC provider and the read-only role used by the CI workflow
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.project_name
      ManagedBy = "terraform"
      Component = "bootstrap"
    }
  }
}
