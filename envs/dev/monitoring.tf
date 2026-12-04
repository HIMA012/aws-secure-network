# ---------------------------------------------------------------------------
# SNS topic + email subscription (the subscriber must click the confirmation email)
# Not KMS-encrypted on purpose: CloudWatch alarms cannot publish to a topic that uses the
# AWS-managed key, and a customer-managed key adds cost for a lab.
# ---------------------------------------------------------------------------
resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alerts"

  tags = { Name = "${local.name}-alerts" }
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---------------------------------------------------------------------------
# CloudWatch alarms (one table, one resource)
# ---------------------------------------------------------------------------
locals {
  alarms = {
    "unhealthy-hosts" = {
      description        = "At least one web instance is failing the ALB health check"
      namespace          = "AWS/ApplicationELB"
      metric_name        = "UnHealthyHostCount"
      statistic          = "Maximum"
      period             = 60
      evaluation_periods = 2
      threshold          = 0
      dimensions = tomap({
        LoadBalancer = aws_lb.app.arn_suffix
        TargetGroup  = aws_lb_target_group.app.arn_suffix
      })
    }

    "alb-5xx" = {
      description        = "The ALB itself returned more than 5 5xx errors in 5 minutes"
      namespace          = "AWS/ApplicationELB"
      metric_name        = "HTTPCode_ELB_5XX_Count"
      statistic          = "Sum"
      period             = 300
      evaluation_periods = 1
      threshold          = 5
      dimensions         = tomap({ LoadBalancer = aws_lb.app.arn_suffix })
    }

    "asg-cpu-high" = {
      description        = "Average CPU above 80% for 15 minutes: scaling is not keeping up"
      namespace          = "AWS/EC2"
      metric_name        = "CPUUtilization"
      statistic          = "Average"
      period             = 300
      evaluation_periods = 3
      threshold          = 80
      dimensions         = tomap({ AutoScalingGroupName = aws_autoscaling_group.app.name })
    }

    "nat-port-allocation" = {
      description        = "NAT Gateway ran out of ports (SNAT exhaustion): outbound connections are failing"
      namespace          = "AWS/NATGateway"
      metric_name        = "ErrorPortAllocation"
      statistic          = "Sum"
      period             = 300
      evaluation_periods = 1
      threshold          = 0
      dimensions         = tomap({ NatGatewayId = module.vpc.nat_gateway_ids[0] })
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric_name
  statistic           = each.value.statistic
  period              = each.value.period
  evaluation_periods  = each.value.evaluation_periods
  threshold           = each.value.threshold
  comparison_operator = "GreaterThanThreshold"
  dimensions          = each.value.dimensions
  treat_missing_data  = "notBreaching" # no traffic = no data = not an incident

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}

# ---------------------------------------------------------------------------
# CloudWatch dashboard
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${local.name}-overview"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title  = "ALB: requests and 5xx errors"
          region = var.aws_region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", aws_lb.app.arn_suffix],
            ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", aws_lb.app.arn_suffix],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", aws_lb.app.arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title  = "Target health"
          region = var.aws_region
          stat   = "Average"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", aws_lb_target_group.app.arn_suffix, "LoadBalancer", aws_lb.app.arn_suffix],
            ["AWS/ApplicationELB", "UnHealthyHostCount", "TargetGroup", aws_lb_target_group.app.arn_suffix, "LoadBalancer", aws_lb.app.arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 12, height = 6
        properties = {
          title  = "ASG: average CPU"
          region = var.aws_region
          stat   = "Average"
          period = 300
          metrics = [
            ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", aws_autoscaling_group.app.name],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 6, width = 12, height = 6
        properties = {
          title  = "NAT Gateway: bytes out and port allocation errors"
          region = var.aws_region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/NATGateway", "BytesOutToDestination", "NatGatewayId", module.vpc.nat_gateway_ids[0]],
            ["AWS/NATGateway", "ErrorPortAllocation", "NatGatewayId", module.vpc.nat_gateway_ids[0]],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 12, width = 12, height = 6
        properties = {
          title  = "VPC Flow Logs: rejected flows (blocked by SG or NACL)"
          region = var.aws_region
          stat   = "Sum"
          period = 300
          metrics = [
            ["SecureNet/VPC", "RejectedFlows"],
          ]
        }
      },
      {
        type = "alarm", x = 12, y = 12, width = 12, height = 6
        properties = {
          title  = "Alarm status"
          alarms = [for alarm in aws_cloudwatch_metric_alarm.this : alarm.arn]
        }
      },
    ]
  })
}
