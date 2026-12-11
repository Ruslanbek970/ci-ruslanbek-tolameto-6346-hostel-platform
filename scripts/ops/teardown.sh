#!/usr/bin/env bash
# Teardown proof: terraform destroy, delete script-made snapshots, list anything left with our Project tag.
source "$(dirname "$0")/lib.sh"
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
time terraform -chdir="$ROOT/infra" destroy -auto-approve
for s in $(aws ec2 describe-snapshots --owner-ids self --filters "Name=tag:Project,Values=${PREFIX}" --query 'Snapshots[].SnapshotId' --output text); do
  aws ec2 delete-snapshot --snapshot-id "$s" && echo "deleted $s"
done
echo "== resources still tagged Project=${PREFIX}:"
aws resourcegroupstaggingapi get-resources --tag-filters "Key=Project,Values=${PREFIX}" --query 'ResourceTagMappingList[].ResourceARN' --output table
aws ec2 describe-instances --filters "Name=tag:Project,Values=${PREFIX}" "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'length(Reservations)'
