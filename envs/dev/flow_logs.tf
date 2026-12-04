# ---------------------------------------------------------------------------
# VPC Flow Logs -> CloudWatch Logs (both VPCs share one log group)
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "flow_logs" {
  name              = "/vpc/${local.name}/flow-logs"
  retention_in_days = 7 # short retention keeps the lab cheap

  tags = { Name = "${local.name}-flow-logs" }
}

# Role that the Flow Logs service assumes to write into the log group
data "aws_iam_policy_document" "flow_logs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "flow_logs" {
  statement {
    sid       = "WriteToThisLogGroupOnly"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = ["${aws_cloudwatch_log_group.flow_logs.arn}:*"]
  }

  statement {
    sid       = "DescribeLogGroups"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"] # this action does not support resource-level restrictions
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "${local.name}-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume.json
}

resource "aws_iam_role_policy" "flow_logs" {
  name   = "write-flow-logs"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs.json
}

resource "aws_flow_log" "workload" {
  vpc_id                   = module.vpc.vpc_id
  traffic_type             = "ALL" # accepted AND rejected traffic
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_logs.arn
  iam_role_arn             = aws_iam_role.flow_logs.arn
  max_aggregation_interval = 60 # 1-minute records instead of the 10-minute default

  tags = { Name = "${local.name}-flow-log" }
}

resource "aws_flow_log" "shared" {
  vpc_id                   = module.vpc_shared.vpc_id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_logs.arn
  iam_role_arn             = aws_iam_role.flow_logs.arn
  max_aggregation_interval = 60

  tags = { Name = "${local.name}-shared-flow-log" }
}

# Turns every REJECT record (dropped by an SG or NACL) into a custom metric for the dashboard
resource "aws_cloudwatch_log_metric_filter" "rejected" {
  name           = "${local.name}-rejected-flows"
  log_group_name = aws_cloudwatch_log_group.flow_logs.name

  # Default flow log format (14 space-separated fields), keep only action = REJECT
  pattern = "[version, account_id, interface_id, srcaddr, dstaddr, srcport, dstport, protocol, packets, bytes, start, end, action=\"REJECT\", log_status]"

  metric_transformation {
    name      = "RejectedFlows"
    namespace = "SecureNet/VPC"
    value     = "1"
    unit      = "Count"
  }
}
