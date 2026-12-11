#!/bin/bash
# Every minute: PostgreSQL metrics -> CloudWatch (connections, disk, replication lag, replicas streaming).
set -euo pipefail
export AWS_DEFAULT_REGION="$REGION"
q() { psql -XAtqc "$1"; }
NS="${PREFIX}/Postgres"
CONNS=$(q "select count(*) from pg_stat_activity where backend_type = 'client backend'")
DISK=$(df --output=pcent /var/lib/postgresql | tail -1 | tr -dc 0-9)
DATA=("MetricName=Connections,Dimensions=[{Name=DbRole,Value=${DB_ROLE}}],Value=${CONNS}"
      "MetricName=DataDiskUsedPercent,Dimensions=[{Name=DbRole,Value=${DB_ROLE}}],Value=${DISK},Unit=Percent")
if [ "$(q 'select pg_is_in_recovery()')" = "f" ]; then
  STREAMING=$(q "select count(*) from pg_stat_replication where state = 'streaming'")
  LAG_B=$(q "select coalesce(max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)), 0)::bigint from pg_stat_replication")
  LAG_S=$(q "select coalesce(max(extract(epoch from replay_lag)), 0)::numeric(10,3) from pg_stat_replication")
  DATA+=("MetricName=ReplicasStreaming,Dimensions=[{Name=DbRole,Value=primary}],Value=${STREAMING}"
         "MetricName=ReplicationLagBytes,Dimensions=[{Name=DbRole,Value=primary}],Value=${LAG_B},Unit=Bytes"
         "MetricName=ReplicationLagSeconds,Dimensions=[{Name=DbRole,Value=primary}],Value=${LAG_S},Unit=Seconds")
fi
aws cloudwatch put-metric-data --namespace "$NS" --metric-data "${DATA[@]}"
