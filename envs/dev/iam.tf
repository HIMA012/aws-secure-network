# ---------------------------------------------------------------------------
# IAM role for the app instances: the ONLY thing it allows is being managed by
# Systems Manager (Session Manager shell access). No S3, no EC2, no IAM permissions.
# ---------------------------------------------------------------------------

# Trust policy: who may assume this role -> only the EC2 service
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app" {
  name               = "${local.name}-app-ec2-role"
  description        = "App instances: SSM Session Manager access only"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json

  tags = { Name = "${local.name}-app-ec2-role" }
}

# AWS-managed policy containing exactly what the SSM agent needs (ssm, ssmmessages, ec2messages)
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# An EC2 instance cannot use a role directly: it gets it through an instance profile
resource "aws_iam_instance_profile" "app" {
  name = "${local.name}-app-profile"
  role = aws_iam_role.app.name

  tags = { Name = "${local.name}-app-profile" }
}
