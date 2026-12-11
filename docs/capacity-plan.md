# Capacity plan (k3s-fixed-3-nodes, traffic pattern: spiky)

Nodes don't autoscale in this variant, so the node count is planned.

| Item | Value |
|---|---|
| Nodes | 3 x t3.small (2 vCPU burstable, 2 GiB) = 6 vCPU, 6 GiB |
| System pods (k3s, Traefik, CoreDNS, metrics-server, Fluent Bit x3, exporter) | ~0.6 vCPU, ~1.3 GiB requested |
| App pod | requests 100m / 160Mi, limits 500m / 320Mi |
| HPA | min 2, max 8, target **60 %** CPU of requests |
| Max app footprint | 8 x 100m = 0.8 vCPU requested, 8 x 320Mi = 2.5 GiB at limit |
| Headroom with one node lost | 2 nodes = 4 vCPU / 4 GiB still fit 8 app pods + system pods |

Why it fits "spiky": the HPA scales **up** with no stabilization window (100 % or +4 pods every 15 s) and scales **down** slowly (120 s window, -1 pod / 30 s) so a second spike right after the first doesn't find a cold cluster. Node CPU alarm at **60 %** (variant) is the signal that the 3 nodes are no longer enough: the plan is to change `node_instance_type` to `t3.medium` or add a 4th node in Terraform (`terraform apply`, ~3 min). t3 credits: sustained load above the 20 % baseline drains CPU credits; `unlimited` mode is the default for t3 so bursts are billed, not throttled.
