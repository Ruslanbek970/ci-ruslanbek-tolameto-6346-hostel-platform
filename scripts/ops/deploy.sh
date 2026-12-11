#!/usr/bin/env bash
# Deploy an image tag to the cluster (used by CI on main, also usable from CloudShell).
#   scripts/ops/deploy.sh <ecr-image-uri:tag>
# Packs k8s/ into a bundle in S3, then runs deploy-on-node.sh on the k3s server via SSM;
# that script waits for `kubectl rollout status` and fails if pods don't become Ready.
source "$(dirname "$0")/lib.sh"
IMAGE=$1
TAG=${IMAGE##*:}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
BUCKET="${PREFIX}-files"
tar -czf /tmp/bundle.tgz -C "$ROOT" k8s
aws s3 cp --only-show-errors /tmp/bundle.tgz "s3://${BUCKET}/deploy/${TAG}.tgz"
echo "$(ts) deploying ${IMAGE}"
ssm_run "$(iid k3s-server)" "aws s3 cp --only-show-errors s3://${PREFIX}-files/bootstrap/deploy-on-node.sh /usr/local/sbin/deploy-on-node.sh && chmod 0750 /usr/local/sbin/deploy-on-node.sh && /usr/local/sbin/deploy-on-node.sh s3://${BUCKET}/deploy/${TAG}.tgz ${IMAGE}"
echo "$(ts) rollout complete"
