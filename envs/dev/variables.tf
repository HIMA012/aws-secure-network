variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project name, used as a prefix and as a tag."
  type        = string
  default     = "secure-net"
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "dev"
}

variable "vpc_cidr" {
  description = "CIDR of the main (workload) VPC. Must not overlap with the Shared Services VPC added later."
  type        = string
  default     = "10.0.0.0/16"
}

variable "single_nat_gateway" {
  description = "true = 1 NAT Gateway (cheaper). false = 1 per AZ (highly available)."
  type        = bool
  default     = true
}

variable "instance_type" {
  description = "EC2 instance type for the web tier."
  type        = string
  default     = "t3.micro"
}

variable "asg_min_size" {
  description = "Minimum number of web instances (2 = one per AZ)."
  type        = number
  default     = 2
}

variable "asg_max_size" {
  description = "Maximum number of web instances the ASG may scale out to."
  type        = number
  default     = 4
}

variable "shared_vpc_cidr" {
  description = "CIDR of the Shared Services VPC. Must NOT overlap with vpc_cidr (VPC peering requirement)."
  type        = string
  default     = "10.1.0.0/16"
}
