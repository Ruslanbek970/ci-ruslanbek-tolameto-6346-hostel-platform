#!/usr/bin/env bash
# Restore test: newest logical backup from S3 -> a FRESH database, prove the data, time it vs RTO (4 h).
source "$(dirname "$0")/lib.sh"
BUCKET="${PREFIX}-files"
LATEST=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix backups/postgres/ \
  --query 'sort_by(Contents,&LastModified)[-1].[Key,LastModified,Size]' --output text)
echo "latest backup: $LATEST"
KEY=$(echo "$LATEST" | cut -f1)
ssm_run "$(iid pg-primary)" "set -e
export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION}
START=\$(date +%s.%N)
sudo -u postgres dropdb --if-exists restore_test
sudo -u postgres createdb restore_test
aws s3 cp --only-show-errors s3://${BUCKET}/${KEY} /tmp/restore.dump && chmod 0644 /tmp/restore.dump
sudo -u postgres pg_restore --no-owner --no-privileges -d restore_test /tmp/restore.dump
END=\$(date +%s.%N)
echo '-- live database:'; sudo -u postgres psql -X -d campus -Atc 'select count(*), max(id) from items'
echo '-- restored copy:'; sudo -u postgres psql -X -d restore_test -Atc 'select count(*), max(id) from items'
sudo -u postgres psql -X -d restore_test -c 'select id, title, created_at from items order by id desc limit 3'
echo \"restore duration: \$(echo \"\$END - \$START\" | bc) s (RTO 4 h = 14400 s)\"
rm -f /tmp/restore.dump; sudo -u postgres dropdb restore_test"
