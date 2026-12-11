#!/bin/bash
# Shared helpers for the node boot scripts (sourced, not executed).
set -euo pipefail
# shellcheck disable=SC1091
source /etc/platform/platform.env
export AWS_DEFAULT_REGION="$REGION"

imds() {
  local t
  t=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
  curl -fsS -H "X-aws-ec2-metadata-token: $t" "http://169.254.169.254/latest/meta-data/$1"
}

# read one SecureString from SSM with the instance role (never logged)
secret() {
  aws ssm get-parameter --with-decryption --name "/${PREFIX}/$1" --query Parameter.Value --output text
}

log() { echo "[$(date -Is)] $*"; }

harden_common() {
  # automatic security updates (Ubuntu unattended-upgrades, security pocket only)
  cat > /etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT
  # even if sshd is re-enabled later: no password logins, no root login
  sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/; s/^#\?PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
  # no SSH daemon at all: access is SSM Session Manager / Run Command only
  systemctl disable --now ssh.socket ssh.service 2>/dev/null || true
  # SSM agent ships as a snap on the Canonical AMI
  snap start amazon-ssm-agent 2>/dev/null || true
}

install_cwagent() {
  local cfg=$1
  if [ ! -x /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl ]; then
    curl -fsSL https://amazoncloudwatch-agent.s3.amazonaws.com/ubuntu/amd64/latest/amazon-cloudwatch-agent.deb -o /tmp/cwagent.deb
    dpkg -i -E /tmp/cwagent.deb && rm -f /tmp/cwagent.deb
  fi
  sed "s|__PREFIX__|${PREFIX}|g" "/opt/platform/${cfg}" > /opt/aws/amazon-cloudwatch-agent/etc/platform.json
  /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s \
    -c file:/opt/aws/amazon-cloudwatch-agent/etc/platform.json
}

# install a systemd service+timer that runs a script as a given user
add_timer() {
  local name=$1 calendar=$2 user=$3 cmd=$4
  cat > "/etc/systemd/system/${name}.service" <<UNIT
[Unit]
Description=${name}
After=network-online.target
[Service]
Type=oneshot
User=${user}
EnvironmentFile=/etc/platform/platform.env
ExecStart=${cmd}
NoNewPrivileges=true
PrivateTmp=true
UNIT
  cat > "/etc/systemd/system/${name}.timer" <<UNIT
[Unit]
Description=${name} schedule
[Timer]
OnCalendar=${calendar}
Persistent=true
RandomizedDelaySec=20
[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now "${name}.timer"
}
