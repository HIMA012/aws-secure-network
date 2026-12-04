output "state_bucket_name" {
  description = "Pass to terraform init: -backend-config=\"bucket=<this value>\" (also the GitHub variable TF_STATE_BUCKET)."
  value       = aws_s3_bucket.state.id
}

output "state_key" {
  value = local.state_key
}

output "github_plan_role_arn" {
  description = "GitHub variable AWS_ROLE_ARN."
  value       = aws_iam_role.github_plan.arn
}
