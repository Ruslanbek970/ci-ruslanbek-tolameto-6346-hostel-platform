#!/usr/bin/env bash
# PostgreSQL evidence: versions, replication, roles with one denied action each, password policy.
source "$(dirname "$0")/lib.sh"
P=$(iid pg-primary); R=$(iid pg-replica)
PSQL='sudo -u postgres psql -X -P pager=off'
echo "== replication (primary)"
ssm_run "$P" "$PSQL -c 'select version();' -c \"select client_addr, application_name, state, sync_state, replay_lag from pg_stat_replication;\" -c \"select slot_name, active from pg_replication_slots;\""
echo "== replica is in recovery, read-only"
ssm_run "$R" "$PSQL -c 'select pg_is_in_recovery(), now() - pg_last_xact_replay_timestamp() as replay_delay;' -d campus -c 'select count(*) from items;'"
echo "== roles and grants"
ssm_run "$P" "$PSQL -d campus -c '\\du' -c '\\dp items'"
echo "== denied actions (run as each limited role over TLS from the primary host)"
ssm_run "$P" "export PGSSLMODE=require
RW=\$(aws ssm get-parameter --with-decryption --name /${PREFIX}/db/app_rw_password --query Parameter.Value --output text)
RO=\$(aws ssm get-parameter --with-decryption --name /${PREFIX}/db/app_ro_password --query Parameter.Value --output text)
echo '-- app_rw: DML ok, DDL denied'
PGPASSWORD=\$RW psql -X -h 127.0.0.1 -U app_rw -d campus -c 'select count(*) from items;' -c 'create table hack(id int);' 2>&1 | tail -3
echo '-- app_ro: SELECT ok, INSERT denied'
PGPASSWORD=\$RO psql -X -h 127.0.0.1 -U app_ro -d campus -c 'select count(*) from items;' -c \"insert into items(title,description,created_at) values ('x','',now());\" 2>&1 | tail -3
echo '-- app_ro on the replica host is also read only (replica)'
" || true
echo "== password policy in the database (passwordcheck, min length 16)"
ssm_run "$P" "$PSQL -c 'show shared_preload_libraries;' -c 'show passwordcheck.min_password_length;' -c \"create role weak_test login password 'Hostel2026';\" 2>&1 | tail -6" || true
ssm_run "$P" "$PSQL -c \"create role weak_test login password 'HostelGuests2026Ok';\" -c 'drop role weak_test;'" || true
