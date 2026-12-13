# Hostel guests platform — production-grade AWS platform for campus-app

**CSS4005 Cloud Infrastructure Construction — final project · Ruslanbek Tolametov**

A small FastAPI service ("campus-app", theme **Hostel guests**: every item is a guest stay) running on a platform I designed and built on AWS: a 3-tier VPC over two availability zones, a 3-node k3s cluster behind an Application Load Balancer, a self-hosted PostgreSQL 18 primary + streaming replica on their own VMs, secrets in SSM Parameter Store, CloudWatch dashboards/alarms/logs, and a GitHub Actions pipeline that scans, pushes and deploys with rollback. Everything is Terraform and can be rebuilt from scratch with one `terraform apply`.

![architecture](docs/img/architecture.png)

**Report:** [REPORT.md](REPORT.md) (evidence screenshots in [docs/report/](docs/report/)).

**Demo video:** <https://youtu.be/MVEIUXgF67o> (13 Dec 2026, fresh rebuild: app, cluster, zero-downtime rollback, dashboard, alarms, instances).

## Results from the Learner Lab (11 Dec 2026)

| Test | Result |
|---|---|
| Spiky load test (3 × 90 s, 150 clients) | ~480 req/s, median 13 ms, HPA 2 → 8 → 2 |
| Rolling update / rollback under a 0.5 s probe | 651 / 152 requests, 0 failed |
| Node VM terminated | replaced by `terraform apply`, joined in 72 s |
| Zone us-east-1b down | pods moved to 1a, 4 of 447 requests timed out |
| PostgreSQL failover (stop primary, promote replica) | RTO 59 s, 0 rows lost |
| Restore from the latest 15-min dump | 1.93 s |
| `terraform destroy` → `apply` → CI deploy | about 10 min from an empty account |
| CI blocks a weakened password policy | [run #8](https://github.com/Ruslanbek970/ci-ruslanbek-tolameto-6346-hostel-platform/actions/runs/48870031852) failed, build/deploy skipped |

Known limitations (each has an ADR): one k3s server and one NAT gateway, both in us-east-1a; manual database failover; self-signed certificate; one broad `LabRole` instead of the least-privilege roles in `docs/iam/`; running 24/7 would cost about $145/month, so the platform runs only when used (~$0.20/hour).

## Personal variant

| Field | Value | Where it is applied |
|---|---|---|
| theme | Hostel guests | `APP_NAME` in [k8s/app/configmap.yaml](k8s/app/configmap.yaml), items = guest stays |
| resource_prefix | `ci-ruslanbek-tolameto-6346` | every resource name + `Project` default tag ([infra/versions.tf](infra/versions.tf)) |
| vpc_cidr | 10.16.0.0/16 | [infra/modules/network](infra/modules/network/main.tf): 6 × /24 subnets |
| traffic_pattern | spiky | HPA fast scale-up / slow scale-down ([k8s/app/hpa.yaml](k8s/app/hpa.yaml)), burst load test ([scripts/ops/load-test.sh](scripts/ops/load-test.sh)) |
| rpo | 15 min | `pg_dump` timer every 15 min + streaming replication ([scripts/node/db-node.sh](scripts/node/db-node.sh)) |
| rto | 4 h | timed restore + failover drills ([scripts/ops/restore-test.sh](scripts/ops/restore-test.sh), [db-failover.sh](scripts/ops/db-failover.sh)) |
| monthly_budget_usd | 15 | `aws_budgets_budget` 15 USD/month with e-mail at 80 % actual / 100 % forecast; single NAT, t3.small/t3.micro; platform destroyed when idle |
| db_engine | postgresql | PostgreSQL 18 primary + replica on VMs ([infra/modules/database](infra/modules/database/main.tf)) |
| clickhouse_required | no | — |
| cluster | k3s-fixed-3-nodes | [infra/modules/cluster](infra/modules/cluster/main.tf): server + 2 agents, 2 AZs |
| hpa_cpu_target | 60 | [k8s/app/hpa.yaml](k8s/app/hpa.yaml) |
| password_min_length | 16 | `passwordcheck.min_password_length = 16`, `PASSWORD_MIN_LENGTH`, [tests/test_variant_policy.py](tests/test_variant_policy.py) |
| password_require_symbol | no | `random_password special = false`, `PASSWORD_REQUIRE_SYMBOL=no`, same test |
| alert_cpu_pct | 60 | CloudWatch alarm on the k3s nodes' average CPU ([infra/modules/monitoring](infra/modules/monitoring/main.tf)) |
| alert_5xx_per_min | 5 | ALB 5xx alarm, threshold 5 per minute |
| backup_retention_days | 7 | S3 lifecycle on `backups/`, EBS snapshot pruning, log retention |

All variant values live in one file: [infra/terraform.tfvars](infra/terraform.tfvars).

## What is in the platform

| Area | How |
|---|---|
| Network | VPC 10.16.0.0/16; public / app / db subnets in us-east-1a and 1b; one NAT gateway; S3 gateway endpoint; SG chaining ALB → nodes → DB by SG reference; NACL on db subnets; VPC flow logs (REJECT) |
| Compute | Two launch templates (k3s node, DB node), Ubuntu 24.04, IMDSv2 only, encrypted gp3, no SSH keys, SSM Session Manager/Run Command only, unattended security upgrades |
| Kubernetes | k3s (channel v1.34): 1 server + 2 agents; Deployment ≥2 replicas, requests/limits, liveness `/healthz`, readiness `/readyz`, non-root + read-only root FS, zone spread, PDB, HPA 60 %, Traefik ingress |
| Load balancing | ALB in 2 AZs, HTTP→HTTPS redirect, TLS 1.2/1.3 with a self-signed cert in ACM, health check `/readyz` through the ingress, access logs to S3 |
| Database | PostgreSQL 18 (PGDG) on t3.micro VMs, data on a separate encrypted EBS volume, async streaming replication over TLS with a slot, roles `admin` / `app_rw` / `app_ro` / `replicator`, `passwordcheck` min 16 |
| Backups | `pg_dump` every 15 min → S3 (lifecycle 7 days), hourly EBS snapshots pruned after 7 days, timed restore test |
| Storage | S3 bucket with versioning, lifecycle (IA → Glacier IR, backups 7 d, non-current 30 d), Block Public Access, SSE-KMS, TLS-only policy, presigned download URLs (60 s) |
| Secrets | Terraform `random_password` → SSM SecureString; nodes read them at boot with the instance role; Kubernetes Secret built at deploy time; nothing in git/images/user data/outputs |
| Observability | CloudWatch dashboard (ALB, app RED from `/metrics`, nodes, pods/HPA, PostgreSQL), 9 alarms → SNS e-mail, Fluent Bit → CloudWatch Logs (JSON with `request_id`), PostgreSQL logs, saved Logs Insights queries |
| CI/CD | GitHub Actions: ruff → pytest (incl. password-policy test) → terraform fmt/validate → Trivy config → gitleaks (full history) → docker build → Trivy image (fail on CRITICAL) → ECR push (git-SHA tag, scan on push) → deploy through SSM with `rollout status` gate; `rollback` workflow |

## Repository layout

```
app/                 the service (FastAPI) + cw_exporter.py (pod metrics -> CloudWatch)
tests/               pytest: app, presigned URLs (moto), password policy vs variant, exporter
Dockerfile           multi-stage, non-root (uid 10001)
infra/               Terraform root (variant in terraform.tfvars, S3 backend with lockfile)
  modules/           network · security · secrets · storage · registry · database · cluster · loadbalancer · monitoring
  bootstrap/         one-time state bucket script
  templates/         launch-template user data (no secrets)
scripts/node/        boot scripts uploaded to S3: k3s node, PostgreSQL node, backup/snapshot/metrics timers, deploy-on-node
scripts/ops/         operator scripts (SSM, no SSH): deploy, rollback, probe, drills, evidence, teardown
k8s/app/             Deployment, Service, Ingress, HPA, PDB, ConfigMap
k8s/platform/        Fluent Bit DaemonSet, metrics exporter
docs/adr/            8 architecture decision records
docs/iam/            least-privilege policies for a real account (Learner Lab forces LabRole)
docs/runbook.md      how to build, operate and tear down
.github/workflows/   ci.yml (build/scan/push/deploy), rollback.yml
```

## Deploy it

Full steps: [docs/runbook.md](docs/runbook.md). Short version (AWS CloudShell):

```bash
infra/bootstrap/create-state-bucket.sh
terraform -chdir=infra init && terraform -chdir=infra apply
# set AWS_* lab secrets in GitHub, run the "ci" workflow on main -> it builds, scans, pushes and deploys
scripts/ops/k.sh -n hostel get pods -o wide
```

Run it locally without AWS: `cp .env.example .env && docker compose up --build`.

## What I learned

- Designing around a budget changes the architecture: one NAT gateway, burstable instances and an S3 gateway endpoint cut the bill, but 24/7 it would still be about $145/month. Running it only when needed (10-minute rebuild) is what keeps it inside $15.
- Running a database yourself means owning everything RDS hides: disks, replication slots, `pg_hba`, backups, restore tests and the failover runbook.
- `kubectl rollout undo` only restores the pod template. When the version label came from a ConfigMap, a rollback brought back the old image but still showed the new version; the version now lives in the pod template, so both roll back together.
- A private Kubernetes API still needs a deploy path; SSM Run Command gave me that without exposing port 6443 or keeping SSH keys.
- Writing everything as code paid off every time the lab session expired: `terraform apply` brought it back.
