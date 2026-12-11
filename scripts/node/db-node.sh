#!/bin/bash
# PostgreSQL VM boot script: primary or streaming replica (DbRole instance tag).
# shellcheck disable=SC1091
source /opt/platform/common.sh
harden_common

DB_ROLE=$(imds tags/instance/DbRole)
echo "DB_ROLE=${DB_ROLE}" >> /etc/platform/platform.env
V=$PG_VERSION
DATA=/var/lib/postgresql/$V/main
APT="apt-get install -y -o Dpkg::Options::=--force-confold"
log "postgres role=$DB_ROLE version=$V"

# ---- 1. separate EBS data volume -> /var/lib/postgresql (OS disk stays separate)
ROOT_DISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
for _ in $(seq 1 60); do
  DEV=$(lsblk -dpno NAME,TYPE | awk -v r="/dev/$ROOT_DISK" '$2=="disk" && $1!=r {print $1; exit}')
  [ -n "$DEV" ] && break
  log "waiting for the data volume"; sleep 5
done
[ -n "$DEV" ] || { log "data volume not attached"; exit 1; }
blkid "$DEV" >/dev/null || mkfs.ext4 -q -L pgdata "$DEV"
install -d /var/lib/postgresql
grep -q 'LABEL=pgdata' /etc/fstab || echo 'LABEL=pgdata /var/lib/postgresql ext4 defaults,noatime,nofail 0 2' >> /etc/fstab
mount -a

# ---- 2. PostgreSQL from the PGDG repository (no automatic cluster)
$APT postgresql-common gnupg bc
sed -i 's/^#\?\s*create_main_cluster.*/create_main_cluster = false/' /etc/postgresql-common/createcluster.conf
/usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
$APT "postgresql-$V"
chown postgres:postgres /var/lib/postgresql

write_config() {
  local conf=/etc/postgresql/$V/main/conf.d/10-platform.conf
  cat > "$conf" <<CONF
listen_addresses = '*'
ssl = on
password_encryption = 'scram-sha-256'
# variant password policy enforced by the server (PostgreSQL 18 passwordcheck)
shared_preload_libraries = 'passwordcheck'
passwordcheck.min_password_length = ${PASSWORD_MIN_LENGTH}
# streaming replication
wal_level = replica
max_wal_senders = 5
max_replication_slots = 5
wal_keep_size = '512MB'
hot_standby = on
hot_standby_feedback = on
# logging (shipped to CloudWatch Logs by the CloudWatch agent)
log_connections = on
log_disconnections = on
log_line_prefix = '%m [%p] %q%u@%d '
log_min_duration_statement = 500
log_statement = 'ddl'
CONF
  local hba=/etc/postgresql/$V/main/pg_hba.conf
  sed -i '/# platform-begin/,/# platform-end/d' "$hba"
  {
    echo "# platform-begin"
    IFS=, read -ra app <<< "$APP_CIDRS"
    for c in "${app[@]}"; do echo "hostssl campus app_rw,app_ro $c scram-sha-256"; done
    IFS=, read -ra db <<< "$DB_CIDRS"
    for c in "${db[@]}"; do
      echo "hostssl replication replicator $c scram-sha-256"
      echo "hostssl campus app_ro $c scram-sha-256"
    done
    echo "host all all 0.0.0.0/0 reject"
    echo "# platform-end"
  } >> "$hba"
}

if [ "$DB_ROLE" = "primary" ]; then
  if [ ! -f "$DATA/PG_VERSION" ]; then
    pg_createcluster "$V" main -- --data-checksums
    write_config
    pg_ctlcluster "$V" main start
    # roles + schema with passwords from SSM (passwordcheck validates them)
    sudo -u postgres psql -X -q \
      -v admin_pw="$(secret db/admin_password)" -v rw_pw="$(secret db/app_rw_password)" \
      -v ro_pw="$(secret db/app_ro_password)" -v repl_pw="$(secret db/replicator_password)" \
      -f /opt/platform/pg-roles.sql
  else
    write_config
  fi
else
  # replica: clone the primary with pg_basebackup over TLS, then stream
  install -d -o postgres -g postgres -m 0700 /var/lib/postgresql
  umask 077
  echo "*:5432:replication:replicator:$(secret db/replicator_password)" > /var/lib/postgresql/.pgpass
  chown postgres:postgres /var/lib/postgresql/.pgpass && chmod 0400 /var/lib/postgresql/.pgpass
  umask 022
  until pg_isready -q -h "$PRIMARY_IP" -p 5432; do log "waiting for primary $PRIMARY_IP"; sleep 10; done
  sleep 20 # let the primary finish creating roles and the replication slot
  if [ ! -f "$DATA/PG_VERSION" ]; then
    pg_createcluster "$V" main
    rm -rf "${DATA:?}"/*
    until sudo -u postgres pg_basebackup -h "$PRIMARY_IP" -U replicator -D "$DATA" \
      -X stream -S replica_1 -R -c fast -d "sslmode=require"; do
      log "pg_basebackup failed, retrying"; rm -rf "${DATA:?}"/*; sleep 15
    done
  fi
  write_config
fi
systemctl enable "postgresql@$V-main"
systemctl restart "postgresql@$V-main"

# ---- 3. backups, snapshots, metrics (systemd timers, non-root users)
id pgops >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin pgops
install -m 0755 /opt/platform/pg-backup.sh /usr/local/sbin/pg-backup.sh
install -m 0755 /opt/platform/pg-snapshot.sh /usr/local/sbin/pg-snapshot.sh
install -m 0755 /opt/platform/pg-metrics.sh /usr/local/sbin/pg-metrics.sh
add_timer pg-backup "*:0/${BACKUP_MINUTES}:00" postgres /usr/local/sbin/pg-backup.sh
add_timer pg-snapshot "hourly" pgops /usr/local/sbin/pg-snapshot.sh
add_timer pg-metrics "*:*:00" postgres /usr/local/sbin/pg-metrics.sh

install_cwagent cwagent-db.json
log "postgres $DB_ROLE ready"
