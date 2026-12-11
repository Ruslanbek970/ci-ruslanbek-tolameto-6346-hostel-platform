#!/usr/bin/env bash
# DB failover drill: stop the primary VM, promote the replica, repoint the app, measure.
#   RTO = from "primary stopped" until the app answers /readyz 200 again (variant RTO 4 h)
#   RPO = rows written before the stop that are missing after the failover (variant RPO 15 min)
source "$(dirname "$0")/lib.sh"
P=$(iid pg-primary); R=$(iid pg-replica)
URL=$(alb_url)
REPLICA_IP=$(aws ec2 describe-instances --instance-ids "$R" --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)

MARK="failover-marker-$(date +%s)"
curl -sk -X POST "$URL/api/items" -H 'content-type: application/json' -d "{\"title\":\"$MARK\",\"description\":\"written just before the primary stops\"}"; echo
BEFORE=$(curl -sk "$URL/api/items?limit=100" | jq length)
sleep 2 # replication is asynchronous; marker should already be on the replica

T0=$(date +%s); echo "$(ts) T0 stopping primary $P"
aws ec2 stop-instances --instance-ids "$P" --force >/dev/null
aws ec2 wait instance-stopped --instance-ids "$P"
echo "$(ts) primary stopped"

ssm_run "$R" "sudo -u postgres psql -X -Atc 'select pg_promote(wait => true);' && sudo -u postgres psql -X -Atc 'select pg_is_in_recovery();'"
echo "$(ts) replica promoted"
kube "-n hostel patch configmap campus-app-config --type merge -p '{\"data\":{\"DB_HOST\":\"${REPLICA_IP}\"}}' && kubectl -n hostel rollout restart deployment/campus-app && kubectl -n hostel rollout status deployment/campus-app --timeout=240s"

until [ "$(curl -sk -o /dev/null -w '%{http_code}' "$URL/readyz")" = 200 ]; do sleep 1; done
T1=$(date +%s)
AFTER=$(curl -sk "$URL/api/items?limit=100" | jq length)
FOUND=$(curl -sk "$URL/api/items?limit=100" | jq --arg m "$MARK" '[.[] | select(.title == $m)] | length')
echo "$(ts) app ready on the new primary ${REPLICA_IP}"
echo "RTO measured: $((T1 - T0)) s (variant 4 h = 14400 s)"
echo "rows before=${BEFORE} after=${AFTER}, marker found=${FOUND} -> data loss: $((BEFORE - AFTER)) rows (variant RPO 15 min)"
curl -sk -X POST "$URL/api/items" -H 'content-type: application/json' -d '{"title":"written after failover"}' | jq -c .
