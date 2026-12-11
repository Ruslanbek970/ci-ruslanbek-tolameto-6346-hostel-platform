#!/usr/bin/env bash
# Run kubectl on the k3s server through SSM:  scripts/ops/k.sh get pods -n hostel -o wide
source "$(dirname "$0")/lib.sh"
kube "$@"
