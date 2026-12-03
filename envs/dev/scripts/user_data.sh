#!/bin/bash
set -euxo pipefail

dnf install -y httpd

# IMDSv2: get a session token first, then read metadata with it
TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
INSTANCE_ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/placement/availability-zone)

cat > /var/www/html/index.html <<HTML
<h1>Secure Multi-Tier Network on AWS</h1>
<p>Instance: ${INSTANCE_ID}</p>
<p>AZ: ${AZ}</p>
HTML

systemctl enable --now httpd
