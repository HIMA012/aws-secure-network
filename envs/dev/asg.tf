# Latest Amazon Linux 2023 AMI, published by AWS in a public SSM parameter
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_launch_template" "app" {
  name_prefix   = "${local.name}-app-"
  image_id      = data.aws_ssm_parameter.al2023.insecure_value
  instance_type = var.instance_type

  vpc_security_group_ids = [aws_security_group.app.id]
  user_data              = base64encode(file("${path.module}/scripts/user_data.sh"))

  # Role that lets the SSM agent register the instance (Session Manager, no SSH needed)
  iam_instance_profile {
    name = aws_iam_instance_profile.app.name
  }

  # IMDSv2 only: blocks SSRF-style credential theft through the metadata service
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = 8
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # default_tags of the provider do NOT reach instances launched by an ASG, so tag here
  tag_specifications {
    resource_type = "instance"
    tags = {
      Name        = "${local.name}-app"
      Tier        = "app"
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }

  tag_specifications {
    resource_type = "volume"
    tags = {
      Name      = "${local.name}-app"
      Project   = var.project_name
      ManagedBy = "terraform"
    }
  }

  update_default_version = true

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "app" {
  name                = "${local.name}-app-asg"
  min_size            = var.asg_min_size
  max_size            = var.asg_max_size
  vpc_zone_identifier = module.vpc.private_subnet_ids # instances live ONLY in private subnets
  target_group_arns   = [aws_lb_target_group.app.arn]

  # ELB health check: replaces an instance when the APP stops answering,
  # not only when the EC2 instance itself dies (the "EC2" type would miss that)
  health_check_type         = "ELB"
  health_check_grace_period = 120 # time for user_data to install and start httpd

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }

  # Changing the launch template (new AMI, user_data...) triggers a rolling replacement
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
    }
  }

  tag {
    key                 = "Name"
    value               = "${local.name}-app"
    propagate_at_launch = true
  }

  # The subnets ids do not depend on the private routes (0.0.0.0/0 -> NAT), so without this
  # instances could boot before the NAT route exists and fail to install packages.
  depends_on = [module.vpc]
}

# Target tracking: AWS adds/removes instances to keep average CPU near the target
resource "aws_autoscaling_policy" "cpu" {
  name                   = "${local.name}-cpu-target-tracking"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = 50
  }
}
