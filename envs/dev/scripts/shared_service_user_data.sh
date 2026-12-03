#!/bin/bash
# No internet in this VPC, so no package installs: Python 3 ships with Amazon Linux 2023.
set -euxo pipefail

TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
INSTANCE_ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/placement/availability-zone)

mkdir -p /opt/shared-service
cat > /opt/shared-service/index.html <<HTML
<h1>Shared Services VPC</h1>
<p>You reached me over VPC peering.</p>
<p>Instance: ${INSTANCE_ID}</p>
<p>AZ: ${AZ}</p>
HTML

cat > /etc/systemd/system/shared-service.service <<'UNIT'
[Unit]
Description=Demo shared service
After=network.target

[Service]
User=nobody
WorkingDirectory=/opt/shared-service
ExecStart=/usr/bin/python3 -m http.server 8080
Restart=always

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now shared-service
