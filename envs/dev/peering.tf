# ---------------------------------------------------------------------------
# VPC Peering: workload VPC <-> Shared Services VPC
#
# Peering needs THREE things to work, and all must be right on BOTH sides:
#   1. the peering connection itself
#   2. a route in each VPC pointing at the other VPC's CIDR
#   3. Security Group + NACL rules that allow the traffic
# Peering is NOT transitive: a third VPC peered to the Shared VPC could not reach the workload VPC.
# ---------------------------------------------------------------------------
resource "aws_vpc_peering_connection" "workload_to_shared" {
  vpc_id      = module.vpc.vpc_id        # requester
  peer_vpc_id = module.vpc_shared.vpc_id # accepter
  auto_accept = true                     # same account + same region: no manual acceptance step

  tags = { Name = "${local.name}-workload-to-shared" }
}

# Routes only in the PRIVATE route tables: the ALB and NAT (public subnets) have no business
# talking to the shared VPC, so they get no route to it.
resource "aws_route" "workload_to_shared" {
  count = length(module.vpc.private_route_table_ids)

  route_table_id            = module.vpc.private_route_table_ids[count.index]
  destination_cidr_block    = var.shared_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.workload_to_shared.id
}

resource "aws_route" "shared_to_workload" {
  count = length(module.vpc_shared.private_route_table_ids)

  route_table_id            = module.vpc_shared.private_route_table_ids[count.index]
  destination_cidr_block    = var.vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.workload_to_shared.id
}
