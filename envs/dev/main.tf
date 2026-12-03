locals {
  name = "${var.project_name}-${var.environment}"
}

# Only AZs that are enabled by default (excludes Local Zones / opt-in zones)
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

module "vpc" {
  source = "../../modules/vpc"

  name               = local.name
  cidr_block         = var.vpc_cidr
  azs                = slice(data.aws_availability_zones.available.names, 0, 2)
  single_nat_gateway = var.single_nat_gateway
}

# Shared Services VPC: private-only (no NAT Gateway, so no route to the internet).
module "vpc_shared" {
  source = "../../modules/vpc"

  name               = "${local.name}-shared"
  cidr_block         = var.shared_vpc_cidr
  azs                = slice(data.aws_availability_zones.available.names, 0, 2)
  enable_nat_gateway = false
}
