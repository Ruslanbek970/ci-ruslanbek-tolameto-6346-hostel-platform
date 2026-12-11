#!/usr/bin/env bash
# Self-healing demo: (1) kill a pod -> ReplicaSet replaces it; (2) terminate a k3s agent VM ->
# the ALB keeps serving from the other nodes, pods reschedule; the node is replaced by
# re-applying Terraform (k3s-fixed-3-nodes has no ASG, see ADR-0003).
source "$(dirname "$0")/lib.sh"
"$(dirname "$0")/probe.sh" 240 > /tmp/heal-probe.log 2>&1 &
PROBE=$!
echo "== 1. kill a pod"
POD=$(kube "-n hostel get pods -l app.kubernetes.io/name=campus-app -o jsonpath='{.items[0].metadata.name}'")
kube "-n hostel delete pod ${POD} --wait=false; sleep 20; kubectl -n hostel get pods -o wide"
echo "== 2. terminate the agent VM in us-east-1a"
VM=$(iid k3s-agent-1)
aws ec2 terminate-instances --instance-ids "$VM" --query 'TerminatingInstances[0].[InstanceId,CurrentState.Name]' --output text
sleep 90
kube "get nodes -L topology.kubernetes.io/zone; kubectl -n hostel get pods -o wide"
wait $PROBE || true
tail -1 /tmp/heal-probe.log
echo "== 3. replace the node: terraform -chdir=infra apply  (recreates module.cluster.aws_instance.node[\"agent-1\"])"
echo "   then remove the dead node object:  scripts/ops/k.sh delete node <old-node-name>"
