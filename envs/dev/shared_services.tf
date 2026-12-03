# ---------------------------------------------------------------------------
# A demo "shared service" living in the Shared Services VPC (private subnet, no internet).
# It serves a small page on TCP 8080 so we can prove traffic crosses the peering connection.
# ---------------------------------------------------------------------------

resource "aws_security_group" "shared_service" {
  name_prefix = "${local.name}-shared-svc-"
  description = "Shared service: TCP 8080 only from the workload private subnets"
  vpc_id      = module.vpc_shared.vpc_id

  tags = { Name = "${local.name}-shared-svc-sg" }

  lifecycle {
    create_before_destroy = true
  }
}

# One rule per workload PRIVATE subnet (not the whole VPC CIDR): the ALB/NAT subnets are excluded.
# No egress rules at all: replies are allowed automatically (stateful), the service never initiates traffic.
resource "aws_vpc_security_group_ingress_rule" "shared_from_app" {
  count = length(module.vpc.private_subnet_ids)

  security_group_id = aws_security_group.shared_service.id
  description       = "TCP 8080 from workload private subnet ${count.index + 1}"
  cidr_ipv4         = module.vpc.private_subnet_cidrs[count.index]
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
}

resource "aws_instance" "shared_service" {
  ami           = data.aws_ssm_parameter.al2023.insecure_value
  instance_type = var.instance_type
  subnet_id     = module.vpc_shared.private_subnet_ids[0]

  vpc_security_group_ids      = [aws_security_group.shared_service.id]
  user_data                   = file("${path.module}/scripts/shared_service_user_data.sh")
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  tags = {
    Name = "${local.name}-shared-service"
    Tier = "shared"
  }
}
