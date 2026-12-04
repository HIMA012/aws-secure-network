# ---------------------------------------------------------------------------
# Security Groups: one per tier. Rules are SEPARATE resources (not inline), because
# ALB egress references the app SG and app ingress references the ALB SG:
# inline rules would create a circular dependency.
# ---------------------------------------------------------------------------

# ----- ALB tier -----
resource "aws_security_group" "alb" {
  name_prefix = "${local.name}-alb-"
  description = "ALB: HTTP from the internet, forwards only to the app tier"
  vpc_id      = module.vpc.vpc_id

  tags = {
    Name = "${local.name}-alb-sg"

    # Public-facing by design: the auto-remediation Lambda skips security groups with this tag
    (local.public_ingress_exempt_tag) = "true"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward to app instances only"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

# ----- App tier (private subnets) -----
resource "aws_security_group" "app" {
  name_prefix = "${local.name}-app-"
  description = "App servers: HTTP only from the ALB"
  vpc_id      = module.vpc.vpc_id

  tags = { Name = "${local.name}-app-sg" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "HTTP from the ALB security group only"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

resource "aws_vpc_security_group_egress_rule" "app_https_out" {
  security_group_id = aws_security_group.app.id
  description       = "HTTPS out via NAT (package repos now, SSM later)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "app_to_shared_services" {
  security_group_id = aws_security_group.app.id
  description       = "TCP 8080 to the Shared Services VPC over peering"
  cidr_ipv4         = var.shared_vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
}
