#!/bin/bash
# k3s node boot script (server or agent, chosen by the K3sRole instance tag).
# shellcheck disable=SC1091
source /opt/platform/common.sh
harden_common

K3S_ROLE=$(imds tags/instance/K3sRole)
AZ=$(imds placement/availability-zone)
IP=$(imds local-ipv4)
log "k3s role=$K3S_ROLE az=$AZ ip=$IP"

# join token from SSM; passed through the environment only, never written to user data
K3S_TOKEN=$(secret k3s/token)
export K3S_TOKEN INSTALL_K3S_CHANNEL="$K3S_CHANNEL"

COMMON_ARGS="--node-ip $IP --node-label topology.kubernetes.io/zone=$AZ --node-label platform/tier=app"
if [ "$K3S_ROLE" = "server" ]; then
  curl -sfL https://get.k3s.io | sh -s - server $COMMON_ARGS \
    --write-kubeconfig-mode 0600 --secrets-encryption --tls-san "$IP"
  export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
  until kubectl get nodes >/dev/null 2>&1; do sleep 5; done
  kubectl create namespace "$APP_NS" --dry-run=client -o yaml | kubectl apply -f -
  kubectl create namespace logging --dry-run=client -o yaml | kubectl apply -f -
  # image-pull secret for ECR, rebuilt from the node role every 6 h (ECR tokens live 12 h)
  install -m 0750 /opt/platform/ecr-pull-secret.sh /usr/local/sbin/ecr-pull-secret.sh
  /usr/local/sbin/ecr-pull-secret.sh
  add_timer ecr-pull-secret "*-*-* 00/6:00:00" root /usr/local/sbin/ecr-pull-secret.sh
  # the CI deploy step runs this through SSM Run Command
  install -m 0750 /opt/platform/deploy-on-node.sh /usr/local/sbin/deploy-on-node.sh
else
  until curl -ks "https://${SERVER_IP}:6443/ping" | grep -q pong; do log "waiting for k3s server"; sleep 10; done
  curl -sfL https://get.k3s.io | K3S_URL="https://${SERVER_IP}:6443" sh -s - agent $COMMON_ARGS
fi
unset K3S_TOKEN

install_cwagent cwagent-k3s.json
log "k3s node ready"
