variable "aws_region" {
  description = "Region for the state bucket (use the same region as envs/dev)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project name, used in resource names and in the state key."
  type        = string
  default     = "secure-net"
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the CI role, as owner/name."
  type        = string
  default     = "HIMA012/aws-secure-network"

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}
