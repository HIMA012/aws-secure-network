# Secure Multi-Tier Network on AWS (Terraform)

A multi-tier AWS network built entirely as code: a VPC with public and private subnets across two Availability Zones, a load-balanced and auto-scaling web tier, defense-in-depth security (Security Groups, NACLs, SSM-only access, least-privilege IAM), a second VPC connected by VPC peering, and automated monitoring with auto-remediation of risky security group changes.

Built step by step, each step applied, tested and documented with screenshots.

## Architecture

![Architecture Diagram](docs/images/00-architecture.png.jpg)

<details>
<summary>View text-based architecture diagram (ASCII)</summary>

```text
                         Internet
                            |
                        [ Internet Gateway ]
                            |
  +------------------- Workload VPC  10.0.0.0/16 -------------------+
  |  Public subnets (AZ a, AZ b)                                     |
  |     Application Load Balancer (HTTP 80)    NAT Gateway           |
  |                |                                  ^              |
  |  Private subnets (AZ a, AZ b)                     |              |
  |     Auto Scaling Group (Apache), no public IP, SSM-only access   |
  +----------------|-----------------------------------------------+
                   |  VPC peering (TCP 8080 only)
  +----------------v-- Shared Services VPC  10.1.0.0/16 (no internet) -+
  |  Private subnets: demo shared service                              |
  +--------------------------------------------------------------------+

  Monitoring: VPC Flow Logs -> CloudWatch Logs -> dashboard + alarms -> SNS email
  Remediation: CloudTrail trail -> EventBridge -> Lambda -> revokes 0.0.0.0/0 ingress rules
</details>
## Progress

- [x] Step 1: VPC, subnets, route tables, IGW, NAT (reusable Terraform module)
- [x] Step 2: ALB + Auto Scaling Group
- [x] Step 3: NACLs, SSM Session Manager, least-privilege IAM
- [x] Step 4: Shared Services VPC + VPC peering
- [x] Step 5: Flow Logs, CloudWatch dashboard and alarms, SNS, Lambda auto-remediation
- [x] Step 6: GitHub Actions (`terraform plan` on every pull request, remote state in S3)

## Repository layout

```
modules/vpc/                  Reusable VPC module (workload VPC and Shared Services VPC)
envs/dev/
  main.tf                     The two VPCs
  security_groups.tf          ALB and app security groups
  alb.tf                      Load balancer, target group, listener
  asg.tf                      Launch template, Auto Scaling Group, scaling policy
  iam.tf                      Instance role and profile (SSM)
  nacls.tf                    Network ACLs as rule tables
  peering.tf                  VPC peering and routes
  shared_services.tf          Demo shared service in the Shared VPC
  flow_logs.tf                VPC Flow Logs and REJECT metric filter
  monitoring.tf               SNS, CloudWatch alarms, dashboard
  remediation.tf              Lambda, EventBridge rule, IAM role
  cloudtrail.tf               CloudTrail trail + S3 bucket (needed by the EventBridge rule)
  lambda/sg_remediation.py    Auto-remediation code
  scripts/                    EC2 user data scripts
docs/images/                  Screenshots used in this README
```

## Usage

Requirements: Terraform >= 1.6, AWS CLI with credentials configured.

```
cd envs/dev
cp example.tfvars terraform.tfvars    # then set alert_email (the file is git-ignored)
terraform init
terraform plan
terraform apply
terraform destroy                     # NAT Gateway, ALB and EC2 bill hourly: destroy when done
```

Cost while running (us-east-1): roughly 2 to 3 USD per day (NAT Gateway + ALB + EC2). Monitoring and Lambda cost cents.

---

## Step 1: VPC foundation

A reusable module (`modules/vpc`) creates the VPC, an Internet Gateway, two public and two private subnets (one per AZ), NAT Gateway(s) with Elastic IPs, and the route tables.

| Resource | Design |
|---|---|
| VPC | `10.0.0.0/16`, DNS support and hostnames enabled |
| Public subnets | `10.0.0.0/24`, `10.0.1.0/24` (AZ a, AZ b), route `0.0.0.0/0` to the IGW |
| Private subnets | `10.0.10.0/24`, `10.0.11.0/24`, route `0.0.0.0/0` to the NAT Gateway |
| Route tables | One public table, **one private table per AZ** |
| Default security group | All rules removed, nothing can use it by accident |

### Design decisions

- **Module instead of a flat file:** the VPC is instantiated twice (workload and Shared Services). Subnet CIDRs are computed with `cidrsubnet()` instead of being typed by hand. Input validation enforces a `/16` and at least two AZs.
- **A subnet lives in exactly one AZ in AWS**, hence one public and one private subnet per AZ.
- **NAT cost vs resilience:** `single_nat_gateway = true` (default) uses one NAT Gateway to save cost; `false` creates one per AZ. Private route tables are per AZ so each AZ can use its own NAT without changing the module.
- **NAT Gateway vs NAT instance:** the managed gateway needs no patching or scaling.
- **`map_public_ip_on_launch = false`:** public IPs are never assigned by default.
- **Non-overlapping CIDRs from day one** (`10.0.0.0/16` and `10.1.0.0/16`), required later for peering.

![VPC resource map](docs/images/01-vpc-resource-map.png)

---

## Step 2: ALB and Auto Scaling Group

| Component | Design |
|---|---|
| Application Load Balancer | Internet-facing, in the public subnets, HTTP 80, invalid headers dropped |
| Target group | HTTP health check on `/` expecting 200 |
| Launch template | Amazon Linux 2023 (latest AMI from the public SSM parameter), `t3.micro`, encrypted gp3 root volume, IMDSv2 only |
| Auto Scaling Group | 2 to 4 instances in the **private** subnets, ELB health checks, rolling instance refresh, target tracking on 50% CPU |
| Security groups | ALB: HTTP from the internet. App: HTTP **only from the ALB security group**, egress 443 only |

### Design decisions

- **Security group rules as separate resources:** ALB egress references the app SG and app ingress references the ALB SG, so inline rules would create a circular dependency.
- **SG-to-SG reference instead of CIDR:** only the ALB can reach the instances, not any other resource in the VPC.
- **ALB vs NLB:** the ALB works at Layer 7 (HTTP routing, WAF integration); an NLB suits raw TCP/UDP or static IPs.
- **Launch template vs launch configuration:** launch configurations are deprecated.
- **ELB health check type:** replaces an instance when the application stops answering, not only when the VM dies.
- **`depends_on = [module.vpc]` on the ASG:** subnet IDs do not depend on the NAT route, so without it instances could boot before the route exists and fail to install packages.
- **Instance refresh:** any launch template change triggers a rolling replacement.
- **Known limitation:** the listener is HTTP only. HTTPS needs a domain and an ACM certificate.

![Healthy targets across 2 AZs](docs/images/02-target-group-healthy.png)
![Load balancing across AZs](docs/images/03-alb-load-balancing.png)
![ASG self-healing after terminating an instance](docs/images/04-asg-self-healing.png)

---

## Step 3: Security hardening

Defense in depth: no single control is trusted on its own.

| Layer | Implementation | Why |
|---|---|---|
| Subnets | App instances live in private subnets with no public IP | Not reachable from the internet |
| Security Groups | ALB accepts HTTP from the internet; app accepts HTTP only from the ALB SG; app egress limited to 443 | Identity-based least privilege |
| Network ACLs | Custom stateless NACLs on public and private subnets, explicit rules for requests and ephemeral return traffic | Second layer at the subnet boundary, implicit default deny |
| Access | AWS Systems Manager Session Manager: no port 22, no key pairs, no bastion host | Nothing to expose, sessions are logged in CloudTrail |
| IAM | Instance role trusted only by `ec2.amazonaws.com`, with only `AmazonSSMManagedInstanceCore` | Agent permissions only: no S3, EC2 or IAM access |
| Metadata | IMDSv2 required (`http_tokens = required`) | Mitigates SSRF-based credential theft |
| Storage | Encrypted gp3 root volumes | Encryption at rest |

### Network ACL rules

NACLs are stateless, so every flow needs a rule for the request and one for the response (ephemeral ports).

**Public subnets (ALB and NAT Gateway)**

| Direction | Rule | Protocol / port | Source or destination | Purpose |
|---|---|---|---|---|
| Inbound | 100 | TCP 80 | 0.0.0.0/0 | Users to ALB |
| Inbound | 110 | TCP 443 | VPC CIDR | Private instances to NAT Gateway |
| Inbound | 120 | TCP 1024-65535 | 0.0.0.0/0 | Return traffic |
| Outbound | 100 | TCP 80 | VPC CIDR | ALB to app instances |
| Outbound | 110 | TCP 443 | 0.0.0.0/0 | NAT Gateway to internet |
| Outbound | 120 | TCP 1024-65535 | 0.0.0.0/0 | Responses to users and instances |

**Private subnets (app instances)**

| Direction | Rule | Protocol / port | Source or destination | Purpose |
|---|---|---|---|---|
| Inbound | 100 | TCP 80 | VPC CIDR | ALB to app |
| Inbound | 110 | TCP 1024-65535 | 0.0.0.0/0 | Return traffic through the NAT Gateway |
| Outbound | 100 | TCP 443 | 0.0.0.0/0 | Packages and SSM through the NAT Gateway |
| Outbound | 110 | TCP 1024-65535 | VPC CIDR | Responses to the ALB |
| Outbound | 120 | TCP 8080 | Shared VPC CIDR | Shared service over peering (step 4) |

### Design decisions

- **SSM Session Manager vs SSH or a bastion host:** no inbound port, no keys to manage, no extra server to patch, and every session is logged.
- **AWS-managed policy `AmazonSSMManagedInstanceCore`:** the SSM actions do not support resource-level restrictions, so a custom policy would still need `Resource: "*"` while losing AWS updates.
- **NACL associations wait for the rules (`depends_on`):** attaching an empty NACL would deny all traffic for a few seconds.
- **SSM VPC endpoints not used:** three interface endpoints across two AZs cost more than the NAT Gateway in this lab. Worth adding in production to remove the internet dependency.

![SSM Session Manager session, IMDSv2 returns 401 without a token](docs/images/05-ssm-session-manager.png)
![App security group: HTTP only from the ALB SG](docs/images/06-app-sg-inbound.png)
![Network ACL inbound rules](docs/images/07-nacl-inbound-rules.png)


---

## Step 4: Shared Services VPC and VPC peering

A second, private-only VPC (`10.1.0.0/16`) hosts a demo shared service and is connected to the workload VPC with a peering connection.

| Route table | Destination | Target |
|---|---|---|
| Workload private (x2) | `10.1.0.0/16` | Peering connection |
| Shared private (x2) | `10.0.0.0/16` | Peering connection |

Only the private route tables get peering routes: the ALB and NAT Gateway (public subnets) cannot reach the Shared VPC.

### A flow only works if all four layers agree, on both sides

1. Peering connection is `active`
2. Route to the other VPC's CIDR in the source and destination route tables
3. Security group: the shared service accepts TCP 8080 only from the workload **private subnets** (and has no egress rules at all)
4. Network ACLs: the Shared VPC private subnets accept only TCP 8080 from the workload VPC and answer on ephemeral ports

### Design decisions

- **Peering vs Transit Gateway:** peering is free and simple for two VPCs; Transit Gateway costs per attachment and per GB but scales better (peering needs one connection per VPC pair).
- **Peering is not transitive:** a third VPC peered to the Shared VPC could not reach the workload VPC.
- **Private-only Shared VPC:** `enable_nat_gateway = false` in the VPC module, so it has no route to the internet. The demo service uses Python's built-in HTTP server, so it needs no package installs.
- **Known limitation:** the module still creates an unused IGW and public subnets in the Shared VPC; a future flag could remove the public tier.

### Verification

From an app instance (via Session Manager):

```
curl -s --max-time 5 http://<shared-service-private-ip>:8080   # returns the Shared Services page
curl -s --max-time 5 http://<shared-service-private-ip>:80     # times out (blocked by SG and NACL)
```

![Peering connection active](docs/images/08-peering-active.png)
![Peering route in the private route table](docs/images/09-route-table-peering.png)
![Cross-VPC request succeeds](docs/images/10-cross-vpc-curl.png)


---

## Step 5: Monitoring and auto-remediation

### Observability

| Component | Design |
|---|---|
| VPC Flow Logs | Both VPCs, all traffic (accepted and rejected), 1-minute aggregation, one CloudWatch log group with 7-day retention |
| Metric filter | Counts `REJECT` records (traffic blocked by an SG or NACL) as the custom metric `SecureNet/VPC RejectedFlows` |
| SNS topic | Email subscription for alarms and remediation alerts |
| CloudTrail trail | Single-region, write-only management events delivered to an encrypted S3 bucket (30-day expiry, log file validation). Required so that EventBridge receives API-call events |
| Dashboard | ALB requests and 5xx, target health, ASG CPU, NAT Gateway traffic and port errors, rejected flows, alarm status |

| Alarm | Condition | Why |
|---|---|---|
| `unhealthy-hosts` | UnHealthyHostCount > 0 for 2 minutes | An instance fails the ALB health check |
| `alb-5xx` | ELB 5xx > 5 in 5 minutes | The load balancer is returning errors |
| `asg-cpu-high` | Average CPU > 80% for 15 minutes | Scaling is not keeping up |
| `nat-port-allocation` | ErrorPortAllocation > 0 | NAT Gateway port exhaustion (SNAT) |

Missing data is treated as "not breaching", so no traffic does not raise an alarm.

### Automatic remediation of open security groups

```
Someone opens a security group to 0.0.0.0/0
   -> CloudTrail trail records the API call (AuthorizeSecurityGroupIngress / ModifySecurityGroupRules)
   -> EventBridge rule (successful calls only)
   -> Lambda (Python 3.12) finds ingress rules open to 0.0.0.0/0 or ::/0 and revokes them
   -> SNS email: who changed what, and which rules were removed
```

- **Exemption by tag:** public-by-design groups (the ALB security group) carry `AllowPublicIngress = true` and are skipped.
- **Scoped to this project's VPCs** (`PROTECTED_VPC_IDS`) so it cannot break unrelated resources in the account; set it to an empty string to cover every security group in the region.
- **Least-privilege role:** read security groups, `RevokeSecurityGroupIngress` only (no authorize, delete or egress changes), publish to one SNS topic, write its own log group.
- **Dry-run mode:** `remediation_dry_run = true` reports offending rules without revoking them.
- **Drift note:** if the Lambda revokes a rule that Terraform created without the exemption tag, the next `terraform plan` shows the rule as missing.

### Design decisions

- **Flow Logs in CloudWatch Logs vs S3:** CloudWatch gives Logs Insights queries and metric filters but costs more per GB; S3 with Athena is cheaper at volume.
- **Event-driven Lambda vs AWS Config rule:** reacts within seconds and costs almost nothing; Config adds compliance history but evaluates per resource and later.
- **CloudTrail is a prerequisite, not an option:** EventBridge only receives "AWS API Call via CloudTrail" events when a trail with logging enabled exists. The trail is write-only because the rule only needs calls that change things; the first copy of management events to S3 is free.
- **SNS topic not KMS-encrypted:** CloudWatch alarms cannot publish to a topic encrypted with the AWS-managed key, and a customer-managed key adds cost for a lab.

### Verification

```
# Create a test group and open SSH to the world
aws ec2 create-security-group --group-name lambda-test --description "remediation test" --vpc-id <vpc-id>
aws ec2 authorize-security-group-ingress --group-id <sg-id> --protocol tcp --port 22 --cidr 0.0.0.0/0

# A minute or two later the rule is gone and an email arrives
aws ec2 describe-security-groups --group-ids <sg-id> --query "SecurityGroups[0].IpPermissions"
aws logs tail /aws/lambda/secure-net-dev-sg-remediation --since 10m
```

Logs Insights query for blocked traffic:

```
fields @timestamp, srcAddr, dstAddr, dstPort, action
| filter action = "REJECT"
| sort @timestamp desc
| limit 20
```


![CloudWatch dashboard](docs/images/11-cloudwatch-dashboard.png)
![Flow Logs in Logs Insights](docs/images/12-flow-logs-insights.png)



---

## Step 6: CI/CD with GitHub Actions

```
Pull request
   -> GitHub Actions requests an OIDC token
   -> AWS STS exchanges it for short-lived credentials of a READ-ONLY role (no access keys stored anywhere)
   -> terraform fmt check, init (S3 backend), validate, plan
   -> the plan is posted as a comment on the pull request
```

Apply stays manual: the pipeline can show what would change, but it can never change the infrastructure.

| Component | Design |
|---|---|
| Remote state | S3 bucket with versioning, encryption, public access blocked, TLS-only policy and 90-day expiry of old versions. Native S3 locking (`use_lockfile`), no DynamoDB table |
| Bootstrap | `bootstrap/` is a separate configuration with local state that creates the bucket, the GitHub OIDC provider and the CI role |
| GitHub to AWS trust | OIDC provider; the role trust policy only accepts audience `sts.amazonaws.com` and subject `repo:<owner>/<repo>:pull_request` |
| Role permissions | `ReadOnlyAccess` plus read of the state file and write of the state **lock file only** |
| Workflow | `.github/workflows/terraform-plan.yml`, triggered by pull requests that touch `envs/`, `modules/` or the workflow itself |
| Configuration | Repository variables `AWS_ROLE_ARN` and `TF_STATE_BUCKET`, repository secret `ALERT_EMAIL` |

### Design decisions

- **OIDC vs stored access keys:** no long-lived credentials exist to leak or rotate. The role can only be assumed by runs triggered by a pull request of this repository; pull requests from forks get no OIDC token at all.
- **Bootstrap as a separate configuration:** the state bucket cannot be created by the configuration that stores its state in it. Alternatives are creating the bucket by hand (not reproducible) or migrating a bucket created by the main configuration (fragile). The bootstrap keeps its own small local state.
- **S3 native locking vs DynamoDB:** concurrent runs are blocked by a lock object in the same bucket. DynamoDB-based locking is deprecated in favour of this (needs Terraform 1.10 or later).
- **Plan-only role:** a compromised or buggy workflow can read but not modify anything. Its only write permission is the lock object next to the state file.
- **Trade-off, `ReadOnlyAccess`:** Terraform refreshes every resource type with Describe, Get and List calls, so a tight custom policy would have to be maintained service by service. The managed policy is broader than strictly needed (it can read data in S3 buckets); the role still cannot create, change or delete anything.
- **Nothing sensitive in the public repository:** the account ID is never committed (the bucket is passed with `-backend-config`, the role ARN is a repository variable) and the plan comment masks it. The alert email is a `sensitive` variable, so it does not appear in plans.
- **Deterministic Lambda package:** `archive_file` uses `output_file_mode = "0666"`, otherwise the zip checksum differs between a Windows laptop and the Linux runner and every CI plan would show a false change.
- **Lock file for both platforms:** `terraform providers lock -platform=linux_amd64 -platform=windows_amd64` so the runner accepts the committed `.terraform.lock.hcl`.

### One-time setup

1. `cd bootstrap && terraform init && terraform apply` (creates the bucket, OIDC provider and role; local state).
2. `cd envs/dev && terraform init -migrate-state -backend-config="bucket=<state bucket>"` moves the existing state to S3. `terraform plan` must report no changes.
3. In the GitHub repository, Settings > Secrets and variables > Actions: variables `AWS_ROLE_ARN` and `TF_STATE_BUCKET` (from the bootstrap outputs), secret `ALERT_EMAIL`.
4. Set `TF_VERSION` in the workflow to the local Terraform version.

### Verification

Open a pull request that changes `envs/dev` (for example `asg_max_size` from 4 to 6): the `plan (envs/dev)` check runs and the plan appears as a comment, showing one in-place update. Close the pull request without merging.

<!-- Add after taking the screenshots, then remove these comment markers:
![GitHub Actions run, all steps green](docs/images/17-actions-run.png)
![Terraform plan posted on the pull request](docs/images/18-pr-plan-comment.png)
![Remote state in the S3 bucket](docs/images/19-s3-state-bucket.png)
-->

---

## Troubleshooting

**ASG creation failed on the first apply** with `Access denied when attempting to assume role ...AWSServiceRoleForAutoScaling`.
Cause: the first Auto Scaling Group in an account makes AWS create the service-linked role, and IAM changes take a moment to propagate.
Fix: confirm the role exists (`aws iam get-role --role-name AWSServiceRoleForAutoScaling`), wait a couple of minutes, and re-run `terraform apply` (the tainted ASG is replaced).

**The remediation Lambda never ran** (the open security group rule stayed in place and the Lambda log group was empty).
Cause: the EventBridge rule matches CloudTrail API-call events, and EventBridge only receives those when a CloudTrail trail with logging enabled exists in the account. The first version of this project had no trail.
Fix: add a trail (`cloudtrail.tf`). Check with `aws cloudtrail describe-trails` and `aws cloudtrail get-trail-status --name secure-net-dev-trail`. Delivery is not instant: allow a few minutes before concluding that it failed.

**CI plan fails at `Configure AWS credentials` with `Not authorized to perform sts:AssumeRoleWithWebIdentity`.**
Cause: the role trust policy only accepts runs triggered by a pull request of the configured repository, so the workflow does not work on a push, in a fork, or if `github_repository` in `bootstrap/` does not match the real `owner/name`.
Fix: open the pull request from a branch of the same repository, and check the `github_repository` variable.


