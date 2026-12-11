#!/bin/bash
# Hourly EBS snapshot of this host's PostgreSQL data volume + pruning older than the retention.
# (Real account: Data Lifecycle Manager policy; Learner Lab: this script, see ADR-0004.)
set -euo pipefail
export AWS_DEFAULT_REGION="$REGION"
T=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
IID=$(curl -fsS -H "X-aws-ec2-metadata-token: $T" http://169.254.169.254/latest/meta-data/instance-id)
VOL=$(aws ec2 describe-volumes --filters "Name=attachment.instance-id,Values=${IID}" "Name=tag:Role,Values=pgdata" \
  --query 'Volumes[0].VolumeId' --output text)
SNAP=$(aws ec2 create-snapshot --volume-id "$VOL" --description "${PREFIX} pgdata ${DB_ROLE} $(date -u +%FT%TZ)" \
  --tag-specifications "ResourceType=snapshot,Tags=[{Key=Project,Value=${PREFIX}},{Key=Name,Value=${PREFIX}-pgdata-${DB_ROLE}},{Key=Retention,Value=${RETENTION_DAYS}d}]" \
  --query SnapshotId --output text)
echo "created $SNAP of $VOL"
CUTOFF=$(date -u -d "-${RETENTION_DAYS} days" +%Y-%m-%dT%H:%M:%S)
for old in $(aws ec2 describe-snapshots --owner-ids self --filters "Name=volume-id,Values=${VOL}" \
  --query "Snapshots[?StartTime<'${CUTOFF}'].SnapshotId" --output text); do
  aws ec2 delete-snapshot --snapshot-id "$old" && echo "pruned $old (older than ${RETENTION_DAYS} days)"
done
