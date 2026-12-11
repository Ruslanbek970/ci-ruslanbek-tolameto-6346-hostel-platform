#!/usr/bin/env bash
# Zone failure drill: take AZ us-east-1b out (cordon + drain + stop its k3s node),
# keep a probe running through the ALB, show pods rescheduled in us-east-1a, then bring it back.
source "$(dirname "$0")/lib.sh"
ZONE=${1:-us-east-1b}
NODES=$(kube "get nodes -l topology.kubernetes.io/zone=${ZONE} -o jsonpath='{.items[*].metadata.name}'")
IDS=$(aws ec2 describe-instances --filters "Name=tag:Project,Values=${PREFIX}" "Name=tag:Tier,Values=app" \
  "Name=availability-zone,Values=${ZONE}" "Name=instance-state-name,Values=running" --query 'Reservations[].Instances[].InstanceId' --output text)
echo "zone ${ZONE}: nodes=[${NODES}] instances=[${IDS}]"
kube "get nodes -L topology.kubernetes.io/zone; kubectl -n hostel get pods -o wide"

"$(dirname "$0")/probe.sh" 300 > /tmp/zone-probe.log 2>&1 &
PROBE=$!
sleep 5
echo "$(ts) cordon + drain ${NODES}"
kube "cordon ${NODES} && kubectl drain ${NODES} --ignore-daemonsets --delete-emptydir-data --timeout=180s"
echo "$(ts) stopping instances ${IDS}"
aws ec2 stop-instances --instance-ids $IDS >/dev/null
aws ec2 wait instance-stopped --instance-ids $IDS
echo "$(ts) zone ${ZONE} is down"
sleep 45
kube "get nodes -L topology.kubernetes.io/zone; kubectl -n hostel get pods -o wide"
aws elbv2 describe-target-health --target-group-arn "$(aws elbv2 describe-target-groups --names "${PREFIX}-tg" --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table
wait $PROBE || true
echo "---- user-visible impact (probe every 0.5 s through the ALB)"
tail -1 /tmp/zone-probe.log; grep -c 'HTTP' /tmp/zone-probe.log | xargs echo "error lines:"

echo "$(ts) restoring zone ${ZONE}"
aws ec2 start-instances --instance-ids $IDS >/dev/null
aws ec2 wait instance-running --instance-ids $IDS
until kube "wait --for=condition=Ready node ${NODES} --timeout=10s" >/dev/null 2>&1; do sleep 10; done
kube "uncordon ${NODES}; kubectl get nodes -L topology.kubernetes.io/zone"
