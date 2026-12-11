#!/usr/bin/env bash
# Spiky load test (variant traffic_pattern = spiky): 3 bursts of 90 s / 150 clients with 90 s quiet gaps.
# `hey` runs on a temporary load-generator VM in a public subnet (outside the cluster, through the ALB),
# so the generator's CPU does not distort node CPU. HPA state is sampled every 15 s.
source "$(dirname "$0")/lib.sh"
URL=$(alb_url)
SUBNET=$(aws ec2 describe-subnets --filters "Name=tag:Name,Values=${PREFIX}-public-b" --query 'Subnets[0].SubnetId' --output text)
VPC=$(aws ec2 describe-vpcs --filters "Name=tag:Name,Values=${PREFIX}-vpc" --query 'Vpcs[0].VpcId' --output text)
SG=$(aws ec2 create-security-group --group-name "${PREFIX}-sg-loadgen-$$" --description "temporary load generator, egress only" --vpc-id "$VPC" \
  --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=${PREFIX}}]" --query GroupId --output text)
AMI=$(aws ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id --query Parameter.Value --output text)
GEN=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.small --subnet-id "$SUBNET" --security-group-ids "$SG" \
  --associate-public-ip-address --iam-instance-profile Name=LabInstanceProfile --metadata-options HttpTokens=required \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=${PREFIX}-loadgen},{Key=Project,Value=${PREFIX}}]" \
  --query 'Instances[0].InstanceId' --output text)
cleanup() { aws ec2 terminate-instances --instance-ids "$GEN" >/dev/null; aws ec2 wait instance-terminated --instance-ids "$GEN"; aws ec2 delete-security-group --group-id "$SG"; }
trap cleanup EXIT
until [ "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=${GEN}" --query 'length(InstanceInformationList)' --output text)" = "1" ]; do sleep 10; done
ssm_run "$GEN" "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq hey >/dev/null && which hey"

watch_hpa() { while :; do echo "$(ts) $(kube '-n hostel get hpa campus-app --no-headers' 2>/dev/null | awk '{print "cpu="$3, "replicas="$6}') pods=$(kube '-n hostel get pods -l app.kubernetes.io/name=campus-app --no-headers' 2>/dev/null | grep -c Running)"; sleep 15; done; }
watch_hpa > /tmp/hpa-watch.log 2>&1 &
W=$!
for burst in 1 2 3; do
  echo "===== $(ts) burst ${burst}: 90 s, 150 concurrent clients -> ${URL}/api/items?limit=50"
  ssm_run "$GEN" "hey -z 90s -c 150 '${URL}/api/items?limit=50' 2>&1 | sed -n '/Summary/,/Requests\/sec/p;/Latency distribution/,/99%/p;/Status code/,\$p'"
  echo "===== $(ts) quiet 90 s"; sleep 90
done
sleep 180 # scale-in (stabilization window 120 s)
kill $W
echo "===== HPA / pods every 15 s"; cat /tmp/hpa-watch.log
