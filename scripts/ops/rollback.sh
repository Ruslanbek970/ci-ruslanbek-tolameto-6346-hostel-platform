#!/usr/bin/env bash
# Roll back the app: `kubectl rollout undo` (default) or redeploy a previous tag.
#   scripts/ops/rollback.sh                  # undo to the previous ReplicaSet
#   scripts/ops/rollback.sh <image:tag>      # redeploy an older immutable tag
source "$(dirname "$0")/lib.sh"
if [ $# -eq 1 ]; then exec "$(dirname "$0")/deploy.sh" "$1"; fi
ssm_run "$(iid k3s-server)" "aws s3 cp --only-show-errors s3://${PREFIX}-files/bootstrap/deploy-on-node.sh /usr/local/sbin/deploy-on-node.sh && chmod 0750 /usr/local/sbin/deploy-on-node.sh && /usr/local/sbin/deploy-on-node.sh --undo"
