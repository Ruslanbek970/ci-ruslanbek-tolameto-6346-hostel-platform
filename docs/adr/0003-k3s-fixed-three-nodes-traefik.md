# ADR-0003: k3s on three fixed VMs, ALB -> Traefik ingress on every node

**Status:** accepted (variant `cluster = k3s-fixed-3-nodes`)

## Context
The variant fixes the cluster type: three k3s VMs over two AZs, scaling at pod level (HPA), node replacement by re-applying Terraform. EKS ($0.10/h control plane) would also break the budget.

## Decision
- One launch template `ci-ruslanbek-tolameto-6346-lt-k3s-node`, three `aws_instance`s: `server` (us-east-1a, fixed IP 10.16.10.10), `agent-1` (us-east-1a), `agent-2` (us-east-1b), `t3.small`.
- Role and zone come from instance tags/IMDS at boot; the join token comes from SSM Parameter Store.
- Nodes are labelled `topology.kubernetes.io/zone=<az>` so `topologySpreadConstraints` work without a cloud controller.
- Ingress path: **ALB (443) -> target group (instances, port 80) -> Traefik (k3s ServiceLB on every node) -> Service -> pods.** The ALB health check is `/readyz` through this whole path.

## Alternatives considered
- k3s HA (3 servers, embedded etcd): no single control-plane VM, but 3x the control-plane memory on 2 GB nodes.
- NodePort service directly in the target group: skips the ingress the assignment asks for.
- AWS Load Balancer Controller: needs IAM roles for service accounts, not possible in the lab.

## Consequences
- + Cheap ($0.0208/h per node), simple, matches the variant.
- − Single k3s server: if `us-east-1a` with the server dies, running pods keep serving but the cluster can't reschedule until the server returns. The zone drill therefore takes out `us-east-1b`. Production fix: 3-server HA.
- − No node autoscaling; capacity plan in `docs/capacity-plan.md`.
