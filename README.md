# Secure Multi-Tier Network on AWS (Terraform)

Multi-tier AWS network built as code: VPC, public/private subnets across 2 AZs,
ALB + Auto Scaling, SSM-only access, VPC peering, automated monitoring and
remediation, and CI/CD with GitHub Actions.

## Progress
- [x] Step 1: VPC, subnets, route tables, IGW, NAT (Terraform module)
- [x] Step 2: ALB + Auto Scaling Group
- [x] Step 3: Security Groups, NACLs, SSM, least-privilege IAM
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


## Security design

Defense in depth: no single control is trusted on its own.

| Layer | Implementation | Why |
|---|---|---|
| Subnets | App instances live in private subnets with no public IP | Not reachable from the internet |
| Security Groups | ALB accepts HTTP from the internet; app accepts HTTP **only from the ALB security group**; app egress limited to 443 | Identity-based least privilege (SG-to-SG reference, no CIDRs) |
| Network ACLs | Custom stateless NACLs on public and private subnets, explicit rules for requests and ephemeral return traffic | Second layer at the subnet boundary, implicit default deny |
| Access | AWS Systems Manager Session Manager: no port 22, no key pairs, no bastion host | Nothing to expose, sessions are logged in CloudTrail |
| IAM | Instance role trusted only by `ec2.amazonaws.com`, with only `AmazonSSMManagedInstanceCore` | Agent permissions only: no S3, EC2 or IAM access |
| Metadata | IMDSv2 required (`http_tokens = required`) | Mitigates SSRF-based credential theft |
| Storage | Encrypted gp3 root volumes | Encryption at rest |
| Default SG | Default security group stripped of all rules | Nothing can use it by accident |


### Design decisions

- **NAT Gateway:** one shared gateway by default (`single_nat_gateway = true`) to save cost; set it to `false` for one per AZ (resilient, about 2x NAT cost).
- **SSM VPC endpoints:** not used. Three interface endpoints across two AZs cost more than the NAT Gateway in this lab; SSM already works through the NAT. Worth adding in production to remove the internet dependency.
- **Reusable VPC module:** reused later for the Shared Services VPC.


## Screenshots

![VPC resource map](docs/images/01-vpc-resource-map.png)
![Healthy targets across 2 AZs](docs/images/02-target-group-healthy.png)
![Load balancing across AZs](docs/images/03-alb-load-balancing.png)
![ASG self-healing](docs/images/04-asg-self-healing.png)
![SSM Session Manager session, IMDSv2 returns 401 without a token](docs/images/05-ssm-session-manager.png)
![App security group: HTTP only from the ALB SG](docs/images/06-app-sg-inbound.png)
![Network ACL inbound rules](docs/images/07-nacl-inbound-rules.png)


## Troubleshooting

**ASG creation failed on the first apply** with `Access denied when attempting to assume role ...AWSServiceRoleForAutoScaling`.
Cause: the first Auto Scaling Group in an account makes AWS create the service-linked role, and IAM changes take a moment to propagate.
Fix: confirm the role exists (`aws iam get-role --role-name AWSServiceRoleForAutoScaling`), wait a couple of minutes, and re-run `terraform apply` (the tainted ASG is replaced).
