#!/bin/bash
# Runs ON the k3s server via SSM Run Command (called by CI and by scripts/rollback.sh).
#   deploy-on-node.sh <bundle-s3-uri> <image>      apply manifests with a new image tag
#   deploy-on-node.sh --undo                       kubectl rollout undo
# Fails (non-zero) if the rollout does not become Ready -> the CI job fails.
set -euo pipefail
source /etc/platform/platform.env
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml AWS_DEFAULT_REGION="$REGION"
NS=$APP_NS

if [ "${1:-}" = "--undo" ]; then
  kubectl -n "$NS" rollout undo deployment/campus-app
  kubectl -n "$NS" rollout status deployment/campus-app --timeout=240s
  kubectl -n "$NS" rollout history deployment/campus-app | tail -5
  exit 0
fi

BUNDLE=$1 IMAGE=$2
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
aws s3 cp --only-show-errors "$BUNDLE" "$WORK/bundle.tgz"
tar -xzf "$WORK/bundle.tgz" -C "$WORK"

# Kubernetes Secret built at deploy time from SSM Parameter Store (never in git)
umask 077
aws ssm get-parameter --with-decryption --name "/${PREFIX}/db/app_rw_password" --query Parameter.Value --output text > "$WORK/db_password"
aws ssm get-parameter --with-decryption --name "/${PREFIX}/app/secret_key" --query Parameter.Value --output text > "$WORK/secret_key"
kubectl -n "$NS" create secret generic app-secrets \
  --from-file=db_password="$WORK/db_password" --from-file=secret_key="$WORK/secret_key" \
  --dry-run=client -o yaml | kubectl apply -f -
shred -u "$WORK/db_password" "$WORK/secret_key"

/usr/local/sbin/ecr-pull-secret.sh
TAG=${IMAGE##*:}
find "$WORK/k8s" -name '*.yaml' -exec sed -i "s|IMAGE_PLACEHOLDER|${IMAGE}|g; s|TAG_PLACEHOLDER|${TAG}|g" {} +
kubectl apply -f "$WORK/k8s/platform/"
# k3s ships CoreDNS with one replica: two, so DNS survives a node loss
kubectl -n kube-system scale deployment coredns --replicas=2
kubectl apply -f "$WORK/k8s/app/"
kubectl -n "$NS" annotate deployment/campus-app kubernetes.io/change-cause="deploy ${TAG}" --overwrite
kubectl -n "$NS" rollout status deployment/campus-app --timeout=240s
kubectl -n "$NS" get deploy,hpa,pods -o wide
