#!/bin/bash
# Logical backup every RPO minutes (systemd timer, user postgres): pg_dump -> S3 backups/ prefix.
# Retention = S3 lifecycle rule on backups/ (variant backup_retention_days). Only the current primary dumps.
set -euo pipefail
export AWS_DEFAULT_REGION="$REGION"
[ "$(psql -XAtqc 'select pg_is_in_recovery()')" = "f" ] || exit 0
TS=$(date -u +%Y%m%dT%H%M%SZ)
KEY="backups/postgres/campus-${TS}.dump"
START=$(date +%s.%N)
pg_dump -Fc -d campus | aws s3 cp - "s3://${BUCKET}/${KEY}" --only-show-errors
DUR=$(echo "$(date +%s.%N) - $START" | bc)
aws cloudwatch put-metric-data --namespace "${PREFIX}/Postgres" --metric-data \
  "MetricName=BackupSuccess,Dimensions=[{Name=DbRole,Value=primary}],Value=1" \
  "MetricName=BackupSeconds,Dimensions=[{Name=DbRole,Value=primary}],Value=${DUR},Unit=Seconds"
echo "backup s3://${BUCKET}/${KEY} in ${DUR}s"
