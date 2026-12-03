# Secure Multi-Tier Network on AWS (Terraform)

Multi-tier AWS network built as code: VPC, public/private subnets across 2 AZs,
ALB + Auto Scaling, SSM-only access, VPC peering, automated monitoring and
remediation, and CI/CD with GitHub Actions.

## Progress
- [x] Step 1: VPC, subnets, route tables, IGW, NAT (Terraform module)
- [x] Step 2: ALB + Auto Scaling Group
- [ ] Step 3: Security Groups, NACLs, SSM, least-privilege IAM
- [ ] Step 4: Shared Services VPC + VPC Peering
- [ ] Step 5: Flow Logs, CloudWatch, SNS, Lambda auto-remediation
- [ ] Step 6: GitHub Actions (`terraform plan` on every PR)

## Layout
    modules/vpc/   reusable VPC module (used for the workload VPC and later the Shared Services VPC)
    envs/dev/      root configuration for the dev environment

## Usage
    cd envs/dev
    terraform init
    terraform plan
    terraform apply
    terraform destroy   # NAT Gateways bill hourly: destroy when you are done

## Screenshots

![VPC resource map](docs/images/01-vpc-resource-map.png)
![Healthy targets across 2 AZs](docs/images/02-target-group-healthy.png)
![Load balancing across AZs](docs/images/03-alb-load-balancing.png)
![ASG self-healing](docs/images/04-asg-self-healing.png)
