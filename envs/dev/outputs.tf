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
