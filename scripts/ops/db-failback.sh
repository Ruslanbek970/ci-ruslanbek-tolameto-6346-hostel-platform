#!/usr/bin/env bash
# After the drill: rebuild the old primary as the new replica is the "real" procedure; for the lab
# we simply recreate both DB VMs from Terraform (fresh primary + replica) and point the app back.
source "$(dirname "$0")/lib.sh"
echo "1) terraform -chdir=infra apply -replace='module.database.aws_instance.db[\"primary\"]' -replace='module.database.aws_instance.db[\"replica\"]'"
echo "   (data volumes are kept; the old primary volume still holds the pre-failover data -> restore the latest dump if needed)"
echo "2) scripts/ops/k.sh -n hostel patch configmap campus-app-config --type merge -p '{\"data\":{\"DB_HOST\":\"10.16.20.10\"}}'"
echo "3) scripts/ops/k.sh -n hostel rollout restart deployment/campus-app"
