variable "name" {
  description = "Prefix used in the Name tag of every resource (e.g. secure-net-dev)."
  type        = string
}

variable "cidr_block" {
  description = "VPC CIDR. Must be a /16, because subnets are carved out of it as /24s."
  type        = string

  validation {
    condition     = can(cidrhost(var.cidr_block, 0)) && tonumber(split("/", var.cidr_block)[1]) == 16
    error_message = "cidr_block must be a valid IPv4 CIDR with a /16 prefix, e.g. 10.0.0.0/16."
  }
}

variable "azs" {
  description = "Availability Zones to spread subnets across (minimum 2 for resilience)."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2
    error_message = "Use at least 2 Availability Zones."
  }
}

variable "single_nat_gateway" {
  description = "true = one shared NAT Gateway (cheap, single point of failure). false = one NAT Gateway per AZ (resilient, ~2x cost)."
  type        = bool
  default     = true
}

variable "enable_nat_gateway" {
  description = "false = no NAT Gateway and no default route in the private route tables (private-only, isolated VPC)."
  type        = bool
  default     = true
}
