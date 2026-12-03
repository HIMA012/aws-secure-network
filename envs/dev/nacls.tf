# ---------------------------------------------------------------------------
# Network ACLs: stateless, subnet-level firewall = second layer behind the Security Groups.
#
# Stateless means RETURN traffic needs its own rule, so every flow below has:
#   - a rule for the request, and
#   - a rule for the response on ephemeral ports (1024-65535).
#
# Anything not explicitly allowed is denied (implicit final DENY rule).
# Internal sources use the VPC CIDR: the NACL is the coarse backstop, precision
# (SG-to-SG references) is already enforced by the Security Groups.
# ---------------------------------------------------------------------------

locals {
  # Public subnets: ALB + NAT Gateway
  public_nacl_rules = {
    # --- inbound ---
    "in-100-http-from-internet" = { egress = false, number = 100, from_port = 80, to_port = 80, cidr = "0.0.0.0/0" }      # users -> ALB
    "in-110-https-from-vpc"     = { egress = false, number = 110, from_port = 443, to_port = 443, cidr = var.vpc_cidr }   # private instances -> NAT Gateway
    "in-120-ephemeral-return"   = { egress = false, number = 120, from_port = 1024, to_port = 65535, cidr = "0.0.0.0/0" } # responses from internet and from app instances
    # --- outbound ---
    "out-100-http-to-app"         = { egress = true, number = 100, from_port = 80, to_port = 80, cidr = var.vpc_cidr }     # ALB -> app instances
    "out-110-https-to-internet"   = { egress = true, number = 110, from_port = 443, to_port = 443, cidr = "0.0.0.0/0" }    # NAT Gateway -> internet
    "out-120-ephemeral-responses" = { egress = true, number = 120, from_port = 1024, to_port = 65535, cidr = "0.0.0.0/0" } # responses to users and to private instances
  }

  # Private subnets: app instances
  private_nacl_rules = {
    # --- inbound ---
    "in-100-http-from-vpc"    = { egress = false, number = 100, from_port = 80, to_port = 80, cidr = var.vpc_cidr }     # ALB -> app
    "in-110-ephemeral-return" = { egress = false, number = 110, from_port = 1024, to_port = 65535, cidr = "0.0.0.0/0" } # responses coming back through the NAT Gateway
    # --- outbound ---
    "out-100-https-to-internet" = { egress = true, number = 100, from_port = 443, to_port = 443, cidr = "0.0.0.0/0" }           # packages + SSM through the NAT Gateway
    "out-110-ephemeral-to-vpc"  = { egress = true, number = 110, from_port = 1024, to_port = 65535, cidr = var.vpc_cidr }       # responses to the ALB
    "out-120-tcp8080-to-shared" = { egress = true, number = 120, from_port = 8080, to_port = 8080, cidr = var.shared_vpc_cidr } # app -> shared service over peering
  }
}

# ----- Public NACL -----
resource "aws_network_acl" "public" {
  vpc_id = module.vpc.vpc_id

  tags = { Name = "${local.name}-public-nacl" }
}

resource "aws_network_acl_rule" "public" {
  for_each = local.public_nacl_rules

  network_acl_id = aws_network_acl.public.id
  rule_number    = each.value.number
  egress         = each.value.egress
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value.cidr
  from_port      = each.value.from_port
  to_port        = each.value.to_port
}

# Associations are separate resources that wait for the rules: if the NACL were attached
# while still empty, it would deny everything for a few seconds (brief outage).
resource "aws_network_acl_association" "public" {
  count = length(module.vpc.public_subnet_ids)

  network_acl_id = aws_network_acl.public.id
  subnet_id      = module.vpc.public_subnet_ids[count.index]

  depends_on = [aws_network_acl_rule.public]
}

# ----- Private NACL -----
resource "aws_network_acl" "private" {
  vpc_id = module.vpc.vpc_id

  tags = { Name = "${local.name}-private-nacl" }
}

resource "aws_network_acl_rule" "private" {
  for_each = local.private_nacl_rules

  network_acl_id = aws_network_acl.private.id
  rule_number    = each.value.number
  egress         = each.value.egress
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value.cidr
  from_port      = each.value.from_port
  to_port        = each.value.to_port
}

resource "aws_network_acl_association" "private" {
  count = length(module.vpc.private_subnet_ids)

  network_acl_id = aws_network_acl.private.id
  subnet_id      = module.vpc.private_subnet_ids[count.index]

  depends_on = [aws_network_acl_rule.private]
}

# ---------------------------------------------------------------------------
# Shared Services VPC: private subnets only accept the demo service port from the workload VPC
# ---------------------------------------------------------------------------
locals {
  shared_nacl_rules = {
    "in-100-tcp8080-from-workload"  = { egress = false, number = 100, from_port = 8080, to_port = 8080, cidr = var.vpc_cidr }
    "out-100-ephemeral-to-workload" = { egress = true, number = 100, from_port = 1024, to_port = 65535, cidr = var.vpc_cidr }
  }
}

resource "aws_network_acl" "shared_private" {
  vpc_id = module.vpc_shared.vpc_id

  tags = { Name = "${local.name}-shared-private-nacl" }
}

resource "aws_network_acl_rule" "shared_private" {
  for_each = local.shared_nacl_rules

  network_acl_id = aws_network_acl.shared_private.id
  rule_number    = each.value.number
  egress         = each.value.egress
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value.cidr
  from_port      = each.value.from_port
  to_port        = each.value.to_port
}

resource "aws_network_acl_association" "shared_private" {
  count = length(module.vpc_shared.private_subnet_ids)

  network_acl_id = aws_network_acl.shared_private.id
  subnet_id      = module.vpc_shared.private_subnet_ids[count.index]

  depends_on = [aws_network_acl_rule.shared_private]
}
