#!/usr/bin/env bash
# Shared helpers for the operator scripts (run from AWS CloudShell / CI with lab credentials).
# Remote commands go through SSM Run Command: no SSH, no open ports, no keys.
set -euo pipefail
PREFIX=${PREFIX:-ci-ruslanbek-tolameto-6346}
export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-us-east-1}

iid() { # iid <Name-suffix>  e.g. iid k3s-server, iid pg-primary
  aws ec2 describe-instances --filters "Name=tag:Name,Values=${PREFIX}-$1" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text
}

ssm_run() { # ssm_run <instance-id> <script...>  -> prints stdout, returns the remote exit code
  local id=$1; shift
  local cmd_id status
  cmd_id=$(aws ssm send-command --instance-ids "$id" --document-name AWS-RunShellScript \
    --comment "${PREFIX} ops" --parameters "$(jq -n --arg c "$*" '{commands: [$c], executionTimeout: ["900"]}')" \
    --query Command.CommandId --output text)
  while :; do
    sleep 2
    status=$(aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query Status --output text 2>/dev/null || echo Pending)
    case $status in Pending|InProgress|Delayed) ;; *) break ;; esac
  done
  aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query StandardOutputContent --output text
  local err; err=$(aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query StandardErrorContent --output text)
  [ -n "$err" ] && [ "$err" != "None" ] && echo "$err" >&2
  [ "$status" = "Success" ]
}

kube() { # kube <kubectl args...> on the k3s server
  ssm_run "$(iid k3s-server)" "export KUBECONFIG=/etc/rancher/k3s/k3s.yaml; kubectl $*"
}

alb_url() {
  echo "https://$(aws elbv2 describe-load-balancers --names "${PREFIX}-alb" --query 'LoadBalancers[0].DNSName' --output text)"
}

ts() { date -u +%H:%M:%S; }
