terraform {
  backend "s3" {
    # The bucket name is NOT written here: it is passed at init time so the account ID is never committed:
    #   terraform init -backend-config="bucket=<state bucket>"
    key          = "secure-net/dev/terraform.tfstate" # must match local.state_key in bootstrap/main.tf
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # native S3 locking (Terraform >= 1.10), no DynamoDB table needed
  }
}
