# ---------------------------------------------------------------------------
# Auto-remediation: when someone opens a Security Group to 0.0.0.0/0 (or ::/0),
#   EventBridge (CloudTrail API event) -> Lambda -> revokes the rule -> SNS email.
# ---------------------------------------------------------------------------
locals {
  # Security groups that are public by design carry this tag and are skipped (our ALB SG)
  public_ingress_exempt_tag = "AllowPublicIngress"
}

data "aws_caller_identity" "current" {}

data "archive_file" "sg_remediation" {
  type        = "zip"
  source_file = "${path.module}/lambda/sg_remediation.py"
  output_path = "${path.module}/.terraform/sg_remediation.zip"

  # Same file mode on every OS => same zip checksum on a Windows laptop and on the Linux CI runner
  output_file_mode = "0666"
}

resource "aws_cloudwatch_log_group" "sg_remediation" {
  name              = "/aws/lambda/${local.name}-sg-remediation"
  retention_in_days = 14

  tags = { Name = "${local.name}-sg-remediation-logs" }
}

# ----- Least-privilege role for the Lambda -----
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "sg_remediation" {
  statement {
    sid       = "ReadSecurityGroups"
    actions   = ["ec2:DescribeSecurityGroups", "ec2:DescribeSecurityGroupRules"]
    resources = ["*"] # Describe* actions do not support resource-level restrictions
  }

  statement {
    sid     = "RevokeIngressOnly" # no Authorize, no Delete, no egress changes
    actions = ["ec2:RevokeSecurityGroupIngress"]
    resources = [
      "arn:aws:ec2:${var.aws_region}:${data.aws_caller_identity.current.account_id}:security-group/*",
      "arn:aws:ec2:${var.aws_region}:${data.aws_caller_identity.current.account_id}:security-group-rule/*",
    ]
  }

  statement {
    sid       = "PublishAlerts"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.sg_remediation.arn}:*"]
  }
}

resource "aws_iam_role" "sg_remediation" {
  name               = "${local.name}-sg-remediation-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "sg_remediation" {
  name   = "sg-remediation"
  role   = aws_iam_role.sg_remediation.id
  policy = data.aws_iam_policy_document.sg_remediation.json
}

# ----- The function -----
resource "aws_lambda_function" "sg_remediation" {
  function_name = "${local.name}-sg-remediation"
  description   = "Revokes security group ingress rules open to 0.0.0.0/0 or ::/0"
  role          = aws_iam_role.sg_remediation.arn

  runtime       = "python3.12"
  architectures = ["arm64"] # cheaper than x86_64, nothing here is architecture specific
  handler       = "sg_remediation.lambda_handler"
  timeout       = 30
  memory_size   = 128

  filename         = data.archive_file.sg_remediation.output_path
  source_code_hash = data.archive_file.sg_remediation.output_base64sha256

  environment {
    variables = {
      SNS_TOPIC_ARN = aws_sns_topic.alerts.arn
      # Scope: only the VPCs of this project. Empty string = every security group in the region.
      PROTECTED_VPC_IDS = join(",", [module.vpc.vpc_id, module.vpc_shared.vpc_id])
      EXEMPT_TAG_KEY    = local.public_ingress_exempt_tag
      DRY_RUN           = tostring(var.remediation_dry_run)
    }
  }

  depends_on = [aws_cloudwatch_log_group.sg_remediation, aws_iam_role_policy.sg_remediation]
}

# ----- Trigger: successful SG ingress changes -----
resource "aws_cloudwatch_event_rule" "sg_ingress_changes" {
  name        = "${local.name}-sg-ingress-changes"
  description = "A security group ingress rule was added or modified"

  event_pattern = jsonencode({
    source      = ["aws.ec2"]
    detail-type = ["AWS API Call via CloudTrail"]
    detail = {
      eventSource = ["ec2.amazonaws.com"]
      eventName   = ["AuthorizeSecurityGroupIngress", "ModifySecurityGroupRules"]
      errorCode   = [{ exists = false }] # ignore failed API calls: nothing changed
    }
  })
}

resource "aws_cloudwatch_event_target" "sg_remediation" {
  rule = aws_cloudwatch_event_rule.sg_ingress_changes.name
  arn  = aws_lambda_function.sg_remediation.arn
}

resource "aws_lambda_permission" "allow_eventbridge" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.sg_remediation.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.sg_ingress_changes.arn
}
