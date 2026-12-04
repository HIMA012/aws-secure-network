output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  value = module.vpc.private_subnet_ids
}

output "nat_public_ips" {
  value = module.vpc.nat_public_ips
}

output "alb_dns_name" {
  description = "Public DNS name of the ALB (open it in the browser)."
  value       = aws_lb.app.dns_name
}

output "asg_name" {
  value = aws_autoscaling_group.app.name
}

output "app_security_group_id" {
  value = aws_security_group.app.id
}

output "shared_vpc_id" {
  value = module.vpc_shared.vpc_id
}

output "peering_connection_id" {
  value = aws_vpc_peering_connection.workload_to_shared.id
}

output "shared_service_private_ip" {
  description = "Private IP of the shared service (curl it on port 8080 from an app instance)."
  value       = aws_instance.shared_service.private_ip
}

output "dashboard_url" {
  description = "CloudWatch dashboard"
  value       = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards:name=${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "sg_remediation_function" {
  value = aws_lambda_function.sg_remediation.function_name
}
