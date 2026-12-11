#!/usr/bin/env bash
# Evidence that PostgreSQL (5432) is reachable ONLY from the app tier:
#  1) internet  : DB VMs have no public IP; CloudShell -> 5432 times out
#  2) public tier: temporary probe VM in a public subnet -> 5432 times out (SG + NACL)
#  3) app tier  : k3s node -> 5432 succeeds (positive control)
source "$(dirname "$0")/lib.sh"
DB_IP=$(aws ec2 describe-instances --instance-ids "$(iid pg-primary)" --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)
echo "== 1. from the internet"
aws ec2 describe-instances --filters "Name=tag:Tier,Values=db" "Name=tag:Project,Values=${PREFIX}" \
  --query 'Reservations[].Instances[].{name:Tags[?Key==`Name`]|[0].Value,private:PrivateIpAddress,public:PublicIpAddress}' --output table
timeout 6 bash -c "</dev/tcp/${DB_IP}/5432" 2>/dev/null && echo "OPEN (bad)" || echo "operator machine on the internet -> ${DB_IP}:5432 : unreachable (expected)"

echo "== 2. from the public tier (temporary probe VM)"
VPC=$(aws ec2 describe-vpcs --filters "Name=tag:Name,Values=${PREFIX}-vpc" --query 'Vpcs[0].VpcId' --output text)
SUBNET=$(aws ec2 describe-subnets --filters "Name=tag:Name,Values=${PREFIX}-public-a" --query 'Subnets[0].SubnetId' --output text)
SG=$(aws ec2 create-security-group --group-name "${PREFIX}-sg-probe-$$" --description "temporary probe, egress only" --vpc-id "$VPC" \
  --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=${PREFIX}}]" --query GroupId --output text)
aws ec2 revoke-security-group-ingress --group-id "$SG" --ip-permissions "$(aws ec2 describe-security-groups --group-ids "$SG" --query 'SecurityGroups[0].IpPermissions' --output json)" >/dev/null 2>&1 || true
AMI=$(aws ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id --query Parameter.Value --output text)
PROBE=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.micro --subnet-id "$SUBNET" --security-group-ids "$SG" \
  --associate-public-ip-address --iam-instance-profile Name=LabInstanceProfile --metadata-options HttpTokens=required \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=${PREFIX}-probe-public},{Key=Project,Value=${PREFIX}}]" \
  --query 'Instances[0].InstanceId' --output text)
echo "probe $PROBE in public subnet, waiting for SSM..."
until [ "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=${PROBE}" --query 'length(InstanceInformationList)' --output text)" = "1" ]; do sleep 10; done
ssm_run "$PROBE" "hostname -I; timeout 6 nc -zv ${DB_IP} 5432 && echo OPEN-BAD || echo 'public tier -> ${DB_IP}:5432 : unreachable (expected)'" || true
aws ec2 terminate-instances --instance-ids "$PROBE" >/dev/null
aws ec2 wait instance-terminated --instance-ids "$PROBE"
aws ec2 delete-security-group --group-id "$SG"

echo "== 3. from the app tier (positive control)"
ssm_run "$(iid k3s-server)" "hostname -I | cut -d' ' -f1; timeout 6 nc -zv ${DB_IP} 5432"
