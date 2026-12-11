#!/bin/bash
# Rebuild the ECR image-pull secret from the node's instance role (nothing committed to git).
set -euo pipefail
source /etc/platform/platform.env
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml AWS_DEFAULT_REGION="$REGION"
for ns in "$APP_NS"; do
  kubectl -n "$ns" create secret docker-registry ecr-pull \
    --docker-server="$ECR_REGISTRY" --docker-username=AWS \
    --docker-password="$(aws ecr get-login-password)" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
done
echo "ecr-pull secret refreshed $(date -Is)"
