---
title: "CSS4005 Final Project Report: Hostel guests platform"
subtitle: "Ruslanbek Tolametov"
---

Every claim below points to evidence: a screenshot in `docs/report/`, a command log, or a file in the repository. All screenshots and outputs come from my AWS Academy Learner Lab account (us-east-1) on 11 December 2026, and every resource name carries my prefix `ci-ruslanbek-tolameto-6346`. Repository: <https://github.com/Ruslanbek970/ci-ruslanbek-tolameto-6346-hostel-platform>. Paths in this report are relative to the repository root.

# 0. Cover

| | |
|---|---|
| Student | Ruslanbek Tolametov |
| Course / stream | CSS4005 |
| Track | AWS, Learner Lab (account 821502929837) |
| Region / zones | `us-east-1`, zones `us-east-1a` and `us-east-1b` |
| Repository | <https://github.com/Ruslanbek970/ci-ruslanbek-tolameto-6346-hostel-platform> (public) |
| Demo (platform is torn down) | live at the defence: `terraform apply` + CI rebuild the platform in about 10 minutes (§11) |

# 1. Variant applied

All variant values live in one file, `infra/terraform.tfvars`, and the CI test `tests/test_variant_policy.py` fails the pipeline if someone changes the password policy (§9, Figure 9.2).

| Field | My value | Where it is applied (file / evidence) |
|---|---|---|
| theme | Hostel guests | `APP_NAME: Hostel guests` in `k8s/app/configmap.yaml`; every item is a guest stay (Figure 1.1) |
| resource_prefix | `ci-ruslanbek-tolameto-6346` | every resource name and the `Project` tag (`infra/versions.tf` default_tags); visible in every screenshot |
| vpc_cidr | 10.16.0.0/16 | `infra/modules/network/main.tf`, six /24 subnets (§3, Figure 3.1) |
| traffic_pattern | spiky | HPA scales up with no stabilization window and down slowly (`k8s/app/hpa.yaml`); load test = three 90 s bursts (§5) |
| rpo | 15 min | `pg_dump` timer every 15 min (`scripts/node/db-node.sh:113`) + streaming replication (lag ~2 ms) |
| rto | 4 h | restore test 1.9 s, DB failover 59 s (§7) |
| monthly_budget_usd | 15 | AWS Budgets budget `ci-ruslanbek-tolameto-6346-monthly`, 15 USD, alerts at 80 % actual / 100 % forecast (§13, Figure 13.3) |
| db_engine | postgresql | PostgreSQL 18.7 primary + replica on VMs (`infra/modules/database`) |
| clickhouse_required | no | not deployed |
| cluster | k3s-fixed-3-nodes | 1 server + 2 agents, t3.small, 2 zones (`infra/modules/cluster`, Figure 4.2) |
| hpa_cpu_target | 60 | `averageUtilization: 60` in `k8s/app/hpa.yaml:15` |
| password_min_length | 16 | `passwordcheck.min_password_length = 16` in PostgreSQL (`scripts/node/db-node.sh:42`), `PASSWORD_MIN_LENGTH: "16"` in the app, CI test |
| password_require_symbol | no | `random_password special = false` (`infra/modules/secrets`), `PASSWORD_REQUIRE_SYMBOL: "no"`, same CI test |
| alert_cpu_pct | 60 | alarm `ci-ruslanbek-tolameto-6346-k3s-cpu-above-60pct` (`infra/modules/monitoring/main.tf:86`) |
| alert_5xx_per_min | 5 | alarm `ci-ruslanbek-tolameto-6346-5xx-above-5-per-min` (`infra/modules/monitoring/main.tf:119`), fired and resolved (§12) |
| backup_retention_days | 7 | S3 lifecycle `backups/` expires after 7 days, EBS snapshots pruned after 7 days (`scripts/node/pg-snapshot.sh`), log retention 7 days |

![Figure 1.1. The app through the ALB: theme "Hostel guests", owner, version and the pod that served the page; guest stays from the API.](docs/report/app.png)

# 2. Architecture

## 2.1 Diagram

![Figure 2.1. What was built (source: docs/img/architecture.svg).](docs/img/architecture.png)

Users reach an Application Load Balancer in the two public subnets. It ends TLS and forwards to Traefik on port 80 of all three k3s nodes in the app subnets. Traefik routes to the `campus-app` Service and pods. The pods talk to PostgreSQL on its own VMs in the db subnets: the primary in `us-east-1a` and a streaming replica in `us-east-1b`. Private subnets reach the internet through one NAT gateway, and S3 traffic goes through a free gateway endpoint. Images are in ECR, secrets in SSM Parameter Store, files and backups in S3. Metrics, logs and alarms are in CloudWatch, and alarm e-mails go through SNS. GitHub Actions builds, scans, pushes and deploys through SSM Run Command, so the Kubernetes API is never public.

## 2.2 Shared responsibility

| AWS is responsible for | I am responsible for |
|---|---|
| Physical data centres, hypervisor, network between AZs | VPC design, subnets, routes, security groups, NACLs |
| EC2 hardware, EBS durability, S3 durability (11 nines) | OS patching (unattended-upgrades), SSH off, open ports, IMDSv2 |
| ALB, NAT gateway, ACM, SSM, CloudWatch as managed services | ALB listeners and TLS policy, certificate, health checks |
| KMS key storage and encryption primitives | turning encryption on (EBS, S3, SSM SecureString, state bucket) |
| — | **the whole database**: install, configuration, roles, password policy, replication, backups, restore tests, failover, monitoring, upgrades |
| — | Kubernetes (k3s) control plane, its upgrades and its single point of failure |

With RDS, AWS would take the database row: patching, backups, point-in-time restore, Multi-AZ failover and storage monitoring. Self-hosting moved all of that to me, which is why §7 is the biggest part of this report.

## 2.3 Architecture Decision Records

Eight ADRs are in `docs/adr/`. Short form (context, decision, alternatives, consequences):

| ADR | Context | Decision | Alternatives considered | Consequences |
|---|---|---|---|---|
| 0001 AWS Learner Lab | no personal card, labs done on AWS | AWS track in Learner Lab, us-east-1a/1b, all Terraform | own account; GCP trial | + no personal spend, rebuild after session expiry is one `apply`; − one broad `LabRole` for every VM |
| 0002 One NAT gateway | NAT ≈ $33/month vs $15 budget | one NAT in `public-a` + S3 gateway endpoint | NAT per AZ; NAT instance; public IPs on nodes | + saves ~$33/month; − if `us-east-1a` fails, `us-east-1b` loses egress (inbound still works) |
| 0003 k3s on 3 fixed VMs | variant `k3s-fixed-3-nodes`, 2 GB nodes | 1 server + 2 agents, ALB → Traefik on every node | k3s HA with 3 servers; NodePort in the target group; AWS LB Controller (needs IRSA) | + cheap, matches the variant; − single control plane in `us-east-1a`, so the zone drill takes out `us-east-1b` |
| 0004 PostgreSQL 18 streaming replica | RPO 15 min, RTO 4 h, no RDS, not in k8s | async streaming with a slot, dumps every 15 min, hourly EBS snapshots, scripted promotion | synchronous replication; Patroni + etcd; DLM (needs a service role) | + lag < 1 s, far below the RPO; − manual failover, old primary must be rebuilt |
| 0005 Self-signed TLS on the ALB | no domain name | `tls` provider key + cert, imported to ACM, TLS 1.3 policy, 80 → 443 | ACM public cert + Route 53; Let's Encrypt in Traefik | + encrypted, modern TLS only; − browsers warn, private key sits in Terraform state |
| 0006 Secrets in SSM Parameter Store | 6 secrets, Secrets Manager costs $0.40 each | `random_password` → SecureString, read at boot/deploy | Secrets Manager; Kubernetes Secrets in git (SOPS) | + nothing in git/images/user data/outputs; − values are in Terraform state |
| 0007 CI credentials and deploy path | lab cannot create an OIDC role; API is private | lab session keys in GitHub Secrets, deploy = SSM Run Command + `rollout status` | expose 6443 to GitHub IPs; self-hosted runner in the cluster | + API never exposed, every deploy audited in SSM; − keys pasted each lab session |
| 0008 S3 via CloudFormation | Learner Lab SCP denies `s3:GetBucketObjectLockConfiguration`, so `aws_s3_bucket` fails | buckets in one CloudFormation stack applied by Terraform | native `aws_s3_bucket_*` (fails in the lab) | + still one `apply`/`destroy`; − Trivy cannot see inside the template, storage review is manual (§6) |

# 3. Networking

**Subnet plan** (VPC `10.16.0.0/16`, Figure 3.1):

| Tier | us-east-1a | us-east-1b | Route table |
|---|---|---|---|
| public | 10.16.0.0/24 | 10.16.1.0/24 | `rt-public`: 0.0.0.0/0 → internet gateway |
| app (k3s) | 10.16.10.0/24 | 10.16.11.0/24 | `rt-app`: 0.0.0.0/0 → NAT, S3 prefix list → gateway endpoint |
| db | 10.16.20.0/24 | 10.16.21.0/24 | `rt-db`: 0.0.0.0/0 → NAT, S3 prefix list → gateway endpoint |

Only the public subnets have a route to the internet gateway, and no instance has a public IP.

**Security groups**, chained by SG reference rather than CIDR (`infra/modules/security/main.tf`):

| Rule | Source | Port | Why |
|---|---|---|---|
| sg-alb inbound | 0.0.0.0/0 | 443, 80 | the only public entry point; 80 only redirects to 443 |
| sg-alb outbound | sg-k3s-nodes | 80 | ALB → Traefik |
| sg-k3s-nodes inbound | sg-alb | 80 | Traefik only from the ALB |
| sg-k3s-nodes inbound | sg-k3s-nodes | all | k3s API 6443, kubelet 10250, flannel VXLAN 8472/udp between nodes |
| sg-db inbound | sg-k3s-nodes | 5432 | PostgreSQL only from the app tier |
| sg-db inbound | sg-db | 5432 | streaming replication between primary and replica |
| sg-k3s-nodes / sg-db outbound | 0.0.0.0/0 | all | through NAT: ECR, SSM, CloudWatch, apt/PGDG (accepted finding AWS-0104, §10) |

![Figure 3.1. VPC, subnets per zone, route tables, NAT, security group rules and the db NACL, read back from AWS.](docs/report/term/t22-network.png)

**Second layer:** a network ACL on both db subnets. Inbound it allows 5432 only from the four app and db CIDRs, then explicitly denies 5432 from 0.0.0.0/0 (rule 150), allows return traffic on 1024-65535 and denies the rest. NACLs are stateless and attached to subnets, so even a wrong security group change (for example `5432 from 0.0.0.0/0`) would still be blocked at the subnet edge. VPC flow logs record REJECTed packets to S3.

**DB unreachable test** (`scripts/ops/network-test.sh`, Figure 3.2). The DB VMs have no public IP, so from the internet the port is unreachable. A temporary probe VM in the public subnet **cannot** reach 10.16.20.10:5432 (no SG rule). A k3s node in the app tier **can** (positive control).

![Figure 3.2. PostgreSQL port: unreachable from the internet and from the public tier, reachable from the app tier.](docs/report/term/t03-net.png)

# 4. Compute, Linux and the Kubernetes cluster

**Launch templates.** Two templates: `ci-ruslanbek-tolameto-6346-lt-k3s-node` (Ubuntu 24.04, t3.small) and `…-lt-db-node` (t3.micro). Both have IMDSv2 required, encrypted gp3 root volumes, `LabInstanceProfile` and no key pair. The user data (`infra/templates/user-data.sh.tftpl`) only writes names and IPs to `/etc/platform/platform.env`, installs the AWS CLI, syncs the role scripts from `s3://…-files/bootstrap/` and runs `k3s-node.sh` or `db-node.sh`. There are no secrets in user data: the scripts read the k3s token and DB passwords from SSM with the instance role (Figure 8.1 shows the decoded user data).

**Hardening** (`scripts/node/common.sh`): unattended security upgrades on, `ssh.socket` and `ssh.service` disabled (the first apply showed sshd still listening on 22, so I added this to `common.sh` and re-checked), `PermitRootLogin no`, `PasswordAuthentication no`. PostgreSQL runs as `postgres`, k3s pods run as non-root (uid 10001, read-only root filesystem). Remote access is only SSM Session Manager / Run Command; port 22 is not open in any security group.

![Figure 4.1. Listening sockets after hardening (no :22), SSH settings, automatic upgrades, and the separate PostgreSQL data disk.](docs/report/term/t07-harden.png)

**Cluster.** k3s from the `v1.34` channel. The server has a fixed IP 10.16.10.10 in `us-east-1a`; agent-1 is in `us-east-1a`, agent-2 in `us-east-1b`. A node learns its role and zone from instance tags/IMDS and labels itself `topology.kubernetes.io/zone`, because k3s has no cloud controller here.

![Figure 4.2. Three nodes Ready in two zones; HPA, pods on different nodes and zones, Service and Ingress.](docs/report/term/t01-cluster.png)

**Workload** (`k8s/app/`):

- Deployment `campus-app`: 2 replicas to start (the HPA owns the count), requests 100m/160Mi, limits 500m/320Mi, liveness `/healthz`, readiness `/readyz`, `runAsNonRoot`, `readOnlyRootFilesystem`, no privilege escalation.
- Two `topologySpreadConstraints` (zone, then hostname, `maxSkew: 1`, soft) and 30 s tolerations for `not-ready`/`unreachable`, so pods leave a dead node in 30 s instead of the default 5 minutes. A PodDisruptionBudget keeps `minAvailable: 1`.
- Service `campus-app` (ClusterIP) → Ingress (class `traefik`) → Traefik on every node (k3s ServiceLB) → ALB target group, port 80.
- ConfigMap `campus-app-config` holds the non-secret settings (theme, DB host, pool size, password policy, presign TTL).
- Secret `app-secrets` is created **at deploy time** by `scripts/node/deploy-on-node.sh` on the server from SSM (`db/app_rw_password`, `app/secret_key`). Pods mount it as files (`/run/secrets/app/*`, read-only) and the app reads `DB_PASSWORD_FILE` / `SECRET_KEY_FILE`.
- HPA: CPU 60 % of requests, min 2, max 8 (§5).
- `k8s/platform/traefik-ha.yaml` runs Traefik with 3 replicas spread over nodes and zones and a PDB, and CoreDNS is scaled to 2. I added this after the self-heal drill found that the single default Traefik pod was a single point of failure (Figure 5.7).

**Rolling update and rollback.** Each CI deploy sets a new image tag (12-character git SHA). I ran a probe every 0.5 s through the ALB during a rolling update: 651 requests, 0 failed. The `rollback` workflow (`kubectl rollout undo`) went back one revision: 152 requests, 0 failed. Then I rolled forward again.

![Figure 4.3. Rolling update and rollback under a probe through the ALB, and the rollout history with one revision per git SHA.](docs/report/term/t16-rollout.png)

**Node and zone failure drill.** Details are in §5 (self-healing) and §13 (zone drill). In short: when `us-east-1b` went down, the pod there was rescheduled to `us-east-1a` within seconds, and users saw 4 timed-out requests out of 447.

# 5. Load balancing and auto scaling

**ALB** `ci-ruslanbek-tolameto-6346-alb` in both public subnets. HTTPS:443 uses policy `ELBSecurityPolicy-TLS13-1-2-2021-06` and forwards to target group `…-tg` (the three k3s instances, port 80). HTTP:80 returns 301 to HTTPS. The health check is `GET /readyz` through Traefik and the pod, so a target is only healthy when the whole path works (interval 10 s, 2 healthy / 2 unhealthy). Access logs go to the `…-alb-logs` bucket.

![Figure 5.1. HTTP→HTTPS redirect, TLS 1.3 with the self-signed certificate (subject and issuer carry my prefix), and the two listeners.](docs/report/term/t09-tls.png)

**HTTPS / certificate.** Terraform's `tls` provider creates the key and a self-signed certificate (`CN=hostel.example.internal`, `O=ci-ruslanbek-tolameto-6346`), which is imported into ACM (ADR-0005). With certificate checking on, curl refuses it as self-signed, which is expected; with `-k` the connection is TLS 1.3.

**Scaling policies and why they fit "spiky".**

- Pods: HPA at 60 % CPU. Scale-up has **no** stabilization window and may add 100 % or 4 pods every 15 s; scale-down waits 120 s and removes 1 pod per 30 s. A spike is met fast, and a second spike shortly after the first finds pods still warm.
- Nodes: the variant is `k3s-fixed-3-nodes`, so node count does not scale. Instead I planned capacity (`docs/capacity-plan.md`): 3 × t3.small = 6 vCPU / 6 GiB. Eight app pods at their requests (0.8 vCPU) plus system pods (~0.6 vCPU) still fit on two nodes if one is lost. The node CPU alarm at 60 % tells me when three nodes are not enough; then I change `node_instance_type` or add a node in Terraform.

**Load test** (`scripts/ops/load-test.sh`): `hey` on a temporary t3.small in `public-b`, three bursts of 90 s with 150 concurrent clients against `/api/items?limit=50`, separated by 90 s of quiet.

![Figure 5.2. Load test results: about 320-480 requests/s per burst, median latency 13 ms; HPA back at 2 replicas afterwards.](docs/report/term/t08-load.png)

![Figure 5.3. HPA replicas and ready pods: 2 → 8 within about a minute of the first burst, back to 2 after the last one.](docs/report/cw/load-hpa-pods.png)

![Figure 5.4. ALB requests and 5xx per minute during the test.](docs/report/cw/load-alb-requests-5xx.png)

![Figure 5.5. ALB p50/p95 latency during the test.](docs/report/cw/load-alb-latency.png)

![Figure 5.6. Node CPU during the session (alarm line at 60 %).](docs/report/cw/load-node-cpu.png)

What the test showed: the median stayed at 13 ms, but p95 was about 2.4 s and there were 206 HTTP 500s (1 + 175 + 30). The app log said `too many connections for role "app_rw"`. Eight pods × (pool 5 + overflow 10) = 120 possible connections, and `app_rw` has a limit of 50. I sized the pool to the limit (`DB_POOL_SIZE=4`, `DB_MAX_OVERFLOW=2`, 8 × 6 = 48 < 50; commit `11e8477`). I did not repeat the full three-burst test after this fix. Later drills through the ALB had no 500s outside the failover window. The high p95 comes from three t3.small nodes running eight pods at 150 concurrent clients; that is the capacity limit the CPU alarm is for.

**Self-healing** (`scripts/ops/self-heal.sh`):

1. Pod kill: `kubectl delete pod` → the ReplicaSet made a new pod in about 20 s, and the other replica kept serving.
2. Node VM terminate: I terminated agent-1 (`us-east-1a`). The node went NotReady, and `terraform apply` recreated the instance from the same launch template; it joined as a new node in 72 s. I deleted the dead node object.

![Figure 5.7. Pod kill, node termination and replacement.](docs/report/term/t17-selfheal.png)

This drill found a real problem: 68 of 114 probes failed between 19:48:42 and 19:52:09. The only Traefik pod was on the terminated node, so all three ALB targets went unhealthy until Kubernetes evicted it (5-minute default). The fix (commit `cfa1e26`): 3 Traefik replicas spread over nodes and zones with a PDB, 2 CoreDNS replicas, and 30 s tolerations on the app pods. After the fix, the zone drill (§13) cost only 4 timed-out requests.

# 6. Storage

Buckets `ci-ruslanbek-tolameto-6346-files` (attachments, backups, bootstrap scripts, deploy bundles) and `…-alb-logs` are created by a CloudFormation stack from Terraform (ADR-0008). Settings as read back from S3 (log `06-storage.txt`):

| Setting | Value |
|---|---|
| Versioning | Enabled |
| Block Public Access | all four flags `true` |
| Encryption | SSE-KMS (`aws:kms`, bucket key on), SSE-C blocked |
| Bucket policy | deny any request with `aws:SecureTransport = false` |
| Lifecycle | `items/` → STANDARD_IA after 30 d → GLACIER_IR after 90 d; `backups/` expire after **7 d** (variant), non-current after 1 d; everything else: non-current versions after 30 d, abort incomplete uploads after 7 d |

**Presigned URLs.** `GET /api/items/{id}/attachment/url` returns a SigV4 URL valid for 60 s (`PRESIGN_TTL_SECONDS`). The same object without a signature returns 403. The same URL after 65 s returns 403 `Request has expired`.

![Figure 6.1. Attachment uploaded to S3, presigned URL works (200), unsigned request is denied (403), the URL expires after 60 s (403).](docs/report/term/t04-presign.png)

**Database disks.** Each DB VM has its data on a separate 10 GB encrypted gp3 volume (label `pgdata`, mounted at `/var/lib/postgresql`); the OS is on the 8 GB root volume (Figure 4.1, `lsblk`). A systemd timer `pg-snapshot` snapshots the data volume every hour and deletes this project's snapshots older than 7 days. Snapshots carry `Retention=7d` and `Project` tags.

![Figure 6.2. Hourly EBS snapshots of both data volumes (19:15 and 20:00) and the two encrypted data volumes.](docs/report/term/t06-snap.png)

# 7. Self-hosted database

**Engine and placement.** PostgreSQL 18.7 from the PGDG apt repository on Ubuntu 24.04, t3.micro. The primary 10.16.20.10 is in `db-a` (`us-east-1a`); the replica 10.16.21.10 is in `db-b` (`us-east-1b`). Neither has a public IP. Replication is asynchronous streaming over TLS (`hostssl`, SCRAM) with the physical slot `replica_1`, so the primary keeps WAL until the replica has it.

**Roles** (`scripts/node/pg-roles.sql`):

| Role | Grants | Denied action shown |
|---|---|---|
| `admin` | owns database and table, CREATEROLE, not superuser | — |
| `app_rw` | SELECT/INSERT/UPDATE/DELETE on `items`, connection limit 50 | `CREATE TABLE` → `permission denied for schema public` |
| `app_ro` | SELECT only, connection limit 10 | `INSERT` → `permission denied for table items` |
| `replicator` | REPLICATION only, limit 5 | — |

**Password policy.** In the database: `shared_preload_libraries = passwordcheck` and `passwordcheck.min_password_length = 16` (a PostgreSQL 18 setting). `CREATE ROLE … PASSWORD 'Hostel2026'` fails with `password is too short`, while a 16-character password passes. In the app, `POST /api/admin/check-password` uses the same values from the ConfigMap. In CI, `tests/test_variant_policy.py` checks the variant values, the `random_password` rules and the app checker.

![Figure 7.1. Replication streaming with replay lag 2 ms, the slot, replica read-only, roles and grants, denied actions, and the 16-character password policy rejecting a short password.](docs/report/term/t02-db.png)

**Backups and RPO.** `pg_dump -Fc` runs every 15 minutes on the current primary and uploads to `s3://…-files/backups/postgres/` through the S3 gateway endpoint; the lifecycle rule deletes dumps after 7 days. EBS snapshots run hourly. With streaming replication (lag in milliseconds) a lost primary costs well under a second of data, and a logical mistake such as a bad DELETE is covered by the 15-minute dumps. Both meet RPO 15 min. The alarm `pg-backup-missing` fires if no dump arrives in time.

**Restore test** (`scripts/ops/restore-test.sh`): download the newest dump, `pg_restore` into a fresh database `restore_test`, compare row counts and the newest rows with the live database. Result: 5/5 rows, same data, **1.93 s**, against an RTO of 4 h.

![Figure 7.2. Timed restore from the latest S3 dump.](docs/report/term/t05-restore.png)

**Failover drill** (`scripts/ops/db-failover.sh`): write a marker row, stop the primary VM, `pg_promote()` on the replica, switch `DB_HOST` in the ConfigMap, rolling restart, then read back.

![Figure 7.3. DB failover: replica promoted, app ready on the new primary 59 s after the primary was stopped, 0 rows lost.](docs/report/term/t11-failover.png)

| Metric | Result | Target |
|---|---|---|
| RTO (stop primary → app serving on the new primary) | **59 s** | 4 h |
| Data loss | **0 rows** (marker written just before the stop was found) | RPO 15 min |
| User-visible errors | 61 of 361 probes, 20:07:22-20:08:08 (500 until promotion, 503 during the restart) | — |

The next id after the failover was 40, not 8. That is expected: PostgreSQL caches sequence values, and a promoted replica starts after the cached block. After the drill the database pair was rebuilt from scratch by the destroy → apply test (§11). `scripts/ops/db-failback.sh` lists the failback steps: recreate both DB VMs with `terraform apply -replace`, point `DB_HOST` back and restart the app.

**Self-hosted vs managed** (two t3.micro VMs vs RDS PostgreSQL db.t3.micro Multi-AZ, us-east-1 on-demand prices):

| | Self-hosted (this project) | RDS Multi-AZ |
|---|---|---|
| Backups | my `pg_dump` timer + EBS snapshot timer + lifecycle; I wrote and tested the restore | automatic snapshots + PITR to the second, one setting |
| Patching | unattended-upgrades for the OS; minor PostgreSQL updates from PGDG; major upgrade is my project | maintenance window, minor upgrades automatic |
| Failover | scripted, manual: 59 s plus rebuilding the old primary | automatic, typically 60-120 s, DNS name stays the same |
| Monitoring | my `pg-metrics` timer → CloudWatch, my alarms on lag/streaming/disk/backup | Enhanced Monitoring, Performance Insights built in |
| Cost / month | 2 × $7.59 (EC2) + 2 × 18 GB gp3 ≈ **$18** | 2 × $12.41 (instance) + storage ≈ **$27** |
| Effort | high: about half of this project's scripts | low |

Conclusion: self-hosting saved about $9/month and taught me what RDS hides, but the effort and the risk (manual failover, no PITR) would not be worth it in production for a database this size. I would use RDS Multi-AZ and spend the time on the application.

# 8. Identity and secrets

**Roles.** Learner Lab does not let me create IAM roles, so every VM uses `LabInstanceProfile` (Figure 8.1). What I would attach in a real account is in `docs/iam/`:

| Principal | Policy file | Can access |
|---|---|---|
| k3s nodes | `docs/iam/k3s-node-role-policy.json` | read 3 SSM parameters (`k3s/token`, `app/secret_key`, `db/app_rw_password`) + `kms:Decrypt` via SSM only; S3 `items/*` read/write; `bootstrap/*` and `deploy/*` read; ECR pull; CloudWatch put metrics/logs; SSM agent |
| DB nodes | `docs/iam/db-node-role-policy.json` | read the 4 DB passwords; S3 `backups/*` write; `ec2:CreateSnapshot`/`DeleteSnapshot` only on volumes/snapshots tagged with my prefix; CloudWatch; SSM agent |
| CI | `docs/iam/ci-deployer-policy.json` + `github-oidc-trust.json` | ECR push to one repository; `ssm:SendCommand` only to the instance tagged `K3sRole=server`; read the ALB; the OIDC trust accepts only this repository's `production` environment |

**Secrets.** Six SecureString parameters under `/ci-ruslanbek-tolameto-6346/` (KMS `alias/aws/ssm`): four DB passwords, the app `secret_key` and the k3s join token. Terraform generates them with `random_password` (24 characters, no symbols, so they pass both rules of the variant). DB VMs read them at boot; `.pgpass` is mode 0400 owned by `postgres`. The k3s server builds the Kubernetes Secret at deploy time, and pods get read-only files.

![Figure 8.1. SSM parameters (names and types only), LabInstanceProfile on every VM, immutable ECR tags, and the decoded launch-template user data: names and IPs only, no secrets.](docs/report/term/t18-secrets.png)

**Nothing secret in git, images, user data or outputs.** gitleaks scans the whole git history on every CI run ("no leaks found", Figure 10.1). The image holds no secrets (secrets are mounted at runtime). User data is shown above. `terraform output` prints parameter names only. The values do exist in Terraform state, so the state bucket is private, versioned and KMS-encrypted (ADR-0006).

**Rotation plan** (not done, documented): for `app_rw`, create `app_rw_2` with the same grants and a new password in SSM, deploy (the Secret is rebuilt from SSM), wait until no session uses the old role (`pg_stat_activity`), then drop `app_rw`. There is no window where the running pods hold an invalid password. For the k3s token: write a new value to SSM, `k3s token rotate` on the server, and new nodes join with the new token.

# 9. Containers and CI/CD

**Image.** Multi-stage `Dockerfile`: a build stage installs wheels into a venv; the runtime stage is `python:3.12-slim` (from ECR Public) plus `apt-get upgrade` for Debian security fixes, user `10001`, no shell tools added. Registry: ECR repository `ci-ruslanbek-tolameto-6346/campus-app` with **IMMUTABLE** tags and scan on push. Tag = first 12 characters of the git SHA, so a tag always means one commit. Trivy image scan: 0 HIGH/CRITICAL vulnerabilities in Debian 13.8 and the Python packages (Figure 10.1).

**Pipeline** (`.github/workflows/ci.yml`):

1. `lint-test`: ruff + pytest (17 tests, including the password-policy test and presigned URLs against moto)
2. `iac`: `terraform fmt -check`, `terraform validate`, Trivy config (fail on HIGH/CRITICAL)
3. `secrets`: gitleaks over the full history
4. `build` (needs 1-3): docker build → Trivy image (fail on CRITICAL) → push to ECR → ECR scan findings
5. `deploy` (main only): bundle `k8s/` to S3 → SSM Run Command `deploy-on-node.sh` → `kubectl apply` + `rollout status --timeout=240s` (a deploy that never gets Ready fails the job) → smoke test `/readyz` and `/info` through the ALB must show the new SHA

If the platform is torn down or the lab session has expired, `build` still builds and scans but skips push and deploy with a notice.

![Figure 9.1. A green run on main: all five jobs, including deploy.](docs/report/gh/ci-green.png)

![Figure 9.2. A run blocked by a check: on branch `demo/weaken-password-policy` I lowered `password_min_length` to 8; the password-policy test failed and build/deploy were skipped.](docs/report/gh/ci-blocked.png)

![Figure 9.3. The failing assertion from that run.](docs/report/term/t20-blocked.png)

**Rollback.** `.github/workflows/rollback.yml` (manual): with an empty input it runs `kubectl rollout undo`; with a tag it redeploys that immutable image after checking it exists in ECR. Run #1 succeeded in 43 s with 0 failed probes (Figures 4.3 and 9.4).

![Figure 9.4. The rollback workflow run.](docs/report/gh/rollback-run.png)

**How CI authenticates.** In a real account: GitHub OIDC → `ci-deployer` role (`docs/iam/github-oidc-trust.json`), no stored keys. In Learner Lab I cannot create that role, so the three short-lived lab session values are stored as GitHub Actions secrets and replaced each session (ADR-0007). The cluster API is never exposed: deploys go through SSM Run Command, and each one is recorded in SSM command history.

# 10. Security checks — findings table

| Check | Tool | Finding | Severity | Status |
|---|---|---|---|---|
| Secret scan | gitleaks 8.30 (CI, full history) | no leaks found | — | passing on every run |
| Image scan | Trivy 0.77 (CI) + ECR scan on push | 0 HIGH/CRITICAL (Debian 13.8 + Python deps) | — | fixed earlier by `apt-get upgrade` in the runtime stage |
| IaC scan | Trivy config (CI) | 0 HIGH/CRITICAL after fixes; 10 accepted IDs in `.trivyignore.yaml`, each with a reason | — | accepted: egress 0.0.0.0/0 via NAT (AWS-0104), public ALB (AWS-0053), AWS-managed instead of customer KMS keys (AWS-0132/0017/0027/0033/0136), no S3 access logging (AWS-0089), 2 Kubernetes false positives/needs (KSV-0109, KSV-0118) |
| Password policy | PostgreSQL `passwordcheck` + app checker + CI test | short password rejected in DB and app; weakened policy blocked in CI | — | enforced (Figures 7.1, 9.2) |
| Network review | manual (`network-test.sh`) | sshd listened on :22 on all VMs (no SG rule, but still open) | Medium | **fixed**: disabled in `common.sh` (Figure 4.1) |
| Network review | manual | DB port reachable from the internet / public tier? | — | no: SG by reference + NACL deny (Figure 3.1) |
| Network review | manual | one NAT gateway = egress SPOF for `us-east-1b` | Low | accepted for the budget (ADR-0002) |
| Storage review | manual (`aws s3api get-bucket-*`) | BPA, versioning, SSE-KMS, TLS-only, lifecycle all present | — | ok; done by hand because Trivy cannot read the CloudFormation template (ADR-0008) |
| IAM review | manual | every VM has the broad `LabRole` | Medium | accepted (Learner Lab limit); least-privilege policies in `docs/iam/` |
| IAM review | manual | lab keys stored as GitHub secrets | Low | accepted (lab), short-lived; OIDC role in a real account |
| TLS | manual (curl) | self-signed certificate, browsers warn | Low | accepted (no domain, ADR-0005); TLS 1.3 policy, HTTP → HTTPS |
| Availability | self-heal drill | single Traefik pod = ingress SPOF (68 failed probes) | High | **fixed**: 3 replicas + PDB (§5) |
| Availability | load test | DB connection pool > role limit → 206 HTTP 500 | Medium | **fixed**: pool 4 + overflow 2 (§5) |
| Supply chain | CI | Docker Hub returned 500/504 and broke CI | Low | **fixed**: Trivy, gitleaks and the base image come from ECR Public/GHCR |

![Figure 10.1. CI scan output: gitleaks, terraform fmt/validate, Trivy config, Trivy image.](docs/report/term/t21-scans.png)

# 11. Infrastructure as Code

```
infra/
├── versions.tf          providers (aws 6.x, random, tls), S3 backend, default tags
├── variables.tf         all inputs; variant values in terraform.tfvars
├── main.tf              wires the modules
├── outputs.tf           ALB URL, IPs, parameter NAMES only
├── bootstrap/create-state-bucket.sh
├── templates/user-data.sh.tftpl
└── modules/
    ├── network        VPC, 6 subnets, IGW, NAT, routes, S3 endpoint, db NACL, flow logs
    ├── security       security groups chained by reference
    ├── secrets        random_password -> SSM SecureString
    ├── storage        CloudFormation stack (buckets) + bootstrap objects
    ├── registry       ECR (immutable, scan on push)
    ├── database       launch template, primary + replica, data volumes
    ├── cluster        launch template, k3s server + 2 agents
    ├── loadbalancer   ALB, listeners, target group, ACM certificate
    └── monitoring     log groups, metric filters, 9 alarms, dashboard, SNS, budget
```

Kubernetes objects are plain manifests in `k8s/app` and `k8s/platform`, applied by the deploy script.

**State.** S3 backend in the bucket `ci-ruslanbek-tolameto-6346-tfstate`, created once by `infra/bootstrap/create-state-bucket.sh`: versioning on, SSE-KMS, Block Public Access, TLS-only policy. Locking uses the S3 lockfile (`use_lockfile = true`), so no DynamoDB table is needed. The state contains secrets (ADR-0006), which is why this bucket is the most protected thing in the project.

**fmt / validate in CI:** the `iac` job runs `terraform fmt -check -recursive` and `terraform validate` on every push (Figure 10.1).

**Reproducibility: destroy → apply.** I destroyed everything and rebuilt it from zero:

| Step | Time |
|---|---|
| `terraform destroy` (first run) | 205 s, failed on non-empty versioned buckets; fixed with `scripts/ops/empty-bucket.sh` called from a destroy-time provisioner (commit `683d1b3`); the rest took 18 s |
| `terraform apply`, 102 resources | **200 s** (20:17:07 → 20:20:27) |
| k3s nodes Ready | ~20:23 |
| CI build + deploy (the image had to be rebuilt because ECR was destroyed) | green at 20:27:19 (the first attempt was lost to a Docker Hub outage; fix `4eb9cd9`) |
| Total, empty account → app serving through the new ALB | **about 10 minutes** |

![Figure 11.1. Rebuild from zero: apply, CI run, readiness through the new ALB, replication streaming again.](docs/report/term/t15-rebuild.png)

# 12. Monitoring and logging

**Dashboard** `ci-ruslanbek-tolameto-6346` (`infra/modules/monitoring/dashboard.tf`): ALB requests and 5xx, ALB latency p50/p95, healthy hosts; app RED (requests, errors, duration from the pods' `/metrics`, published by `app/cw_exporter.py`); node CPU/memory/disk; HPA replicas and ready pods; PostgreSQL (replication lag, connections, data disk used and backups). The graphs in §5 and below are widgets from this dashboard.

![Figure 12.1. PostgreSQL widget: connections, replication lag, streaming status.](docs/report/cw/load-db.png)

![Figure 12.2. App RED from the pods during the load test.](docs/report/cw/load-app-red.png)

**Alarms** (9, all → SNS topic → my e-mail):

| Alarm | Threshold |
|---|---|
| `k3s-cpu-above-60pct` | average node CPU > **60 %** for 2 × 1 min (variant) |
| `5xx-above-5-per-min` | ALB target + ELB 5xx > **5 per minute** (variant) |
| `alb-p95-latency-above-500ms` | p95 > 0.5 s |
| `alb-unhealthy-targets` | unhealthy hosts > 0 |
| `pg-replica-not-streaming` | streaming < 1 |
| `pg-replication-lag-above-60s` | lag > 60 s |
| `pg-primary-disk-above-80pct`, `pg-replica-disk-above-80pct` | data disk > 80 % |
| `pg-backup-missing` | no dump in the last period |

The 5xx alarm went to ALARM and back to OK during the load test (19:30 and 19:33), during the self-heal drill (19:51 → 19:52) and during the DB failover (20:10 → 20:12). I received the e-mails. The p95 alarm fired during the load test and the replica-not-streaming alarm fired after the failover, both as expected.

![Figure 12.3. All nine alarms and the history of the 5xx alarm firing and resolving.](docs/report/term/t12-alarms.png)

**Centralized logs.** Fluent Bit (DaemonSet) sends container logs to `/ci-ruslanbek-tolameto-6346/app` as JSON; the CloudWatch agent sends PostgreSQL and node logs. The app writes one JSON line per request with `request_id`, which is taken from `X-Request-Id` or else from the ALB's `X-Amzn-Trace-Id` root, and returns it as `x-request-id`. The saved Logs Insights query `ci-ruslanbek-tolameto-6346/follow-one-request_id` finds one request: below, the same id appears in the response header, in the ALB access log in S3 (`trace_id`) and in the pod log, with the pod and node that served it.

![Figure 12.4. One request followed by request_id: ALB response, ALB access log, Logs Insights saved query.](docs/report/term/t13-trace.png)

# 13. High availability, Well-Architected and cost

## 13.1 Zone-failure drill

`scripts/ops/zone-drill.sh us-east-1b`: cordon and drain the node in `us-east-1b`, stop its instance, watch, then start it again. I chose `us-east-1b` because the single k3s server is in `us-east-1a` (ADR-0003); losing `1a` would stop scheduling until the server returns.

![Figure 13.1. Zone drill: node in us-east-1b drained and stopped, pods rescheduled to us-east-1a, ALB marks the target unused, 4 failed requests out of 447.](docs/report/term/t10-zone.png)

![Figure 13.2. Healthy ALB targets and requests during the drills (zone drill at 20:01, DB failover at 20:07).](docs/report/cw/drills-healthy-hosts.png)

Result: the app pod moved to `us-east-1a` within seconds. The probe every 0.5 s saw 4 timeouts between 20:01:50 and 20:02:05, while the ALB was still sending a few requests to the stopping target. The database VMs were not part of this drill (their failure is the failover drill in §7).

## 13.2 Well-Architected review

- **Operational excellence.** Everything is Terraform and manifests in git; one script per operation and per drill (`scripts/ops/`), a runbook, 8 ADRs. A rebuild from zero took about 10 minutes (§11). Weak spot: DB failover is a script I run by hand.
- **Security.** Private app and db tiers, SG chaining plus a NACL, no SSH, IMDSv2, encryption everywhere, secrets only in SSM, four scanners in CI, presigned URLs that expire in 60 s (§3, §6, §8, §10). Weak spot: one broad lab role, a self-signed certificate.
- **Reliability.** Two zones for the ALB, app nodes and database; ≥2 pods with zone spread, PDBs, 3 Traefik replicas; backups every 15 min plus hourly snapshots; restore tested (1.9 s) and failover tested (59 s, 0 rows lost). Weak spots: single k3s server and single NAT gateway, both in `us-east-1a`.
- **Performance efficiency.** HPA at 60 % with fast scale-up for spiky traffic; median latency 13 ms under 480 requests/s. p95 rose to 2.4 s at 150 concurrent clients on t3.small nodes, so the next step for more traffic is bigger nodes or a fourth node (`docs/capacity-plan.md`).
- **Cost optimization.** One NAT, S3 gateway endpoint (no NAT charge for backups), burstable instances, SSM Parameter Store instead of Secrets Manager, log retention 7 days, $15 budget alert, and the platform runs only when I use it (§13.3).
- **Sustainability.** Small burstable instances at low average use, lifecycle rules that move old attachments to IA/Glacier and delete old backups, and a full teardown when idle instead of 24/7 VMs.

## 13.3 Cost

**Estimate for a 24/7 month** (us-east-1 on-demand list prices, the same line items as the AWS Pricing Calculator):

| Item | Calculation | USD / month |
|---|---|---|
| 3 × EC2 t3.small (k3s) | 3 × $0.0208 × 730 h | 45.55 |
| 2 × EC2 t3.micro (PostgreSQL) | 2 × $0.0104 × 730 h | 15.18 |
| NAT gateway | $0.045 × 730 h + ~10 GB × $0.045 | 33.30 |
| ALB | $0.0225 × 730 h + ~1 LCU × $0.008 × 730 h | 22.27 |
| Public IPv4 (NAT EIP + 2 ALB addresses) | 3 × $0.005 × 730 h | 10.95 |
| EBS gp3 | (3 × 20 + 2 × 8 + 2 × 10) GB × $0.08 | 7.68 |
| EBS snapshots (incremental, 7 days) | ~5 GB × $0.05 | 0.25 |
| CloudWatch | ~25 custom metrics × $0.30 + 9 alarms × $0.10 + ~2 GB logs × $0.50 | 9.40 |
| S3, ECR, KMS, SSM, SNS, Budgets | small | 0.60 |
| **Total** | | **≈ 145** |

So running 24/7, the platform costs about ten times the $15 budget. The fixed items (NAT, ALB, public IPv4) alone are about $66. The hourly cost is about $0.20.

**Actual spend.** In the lab the platform ran about 1.5 hours in total (first apply around 19:00 until destroy at 20:13, then the rebuild 20:17-20:31), plus a load-generator VM for 15 minutes and a few minutes of probe VM. That is about **$0.35-0.50**. The budget `ci-ruslanbek-tolameto-6346-monthly` reports actual $0.00 and a forecast of $0.04 for the month, because Cost Explorer data lags by about a day. The Learner Lab spend counter covers the whole lab account, which also runs my other course project, so it cannot isolate this one.

**Budget alert at $15.** `aws_budgets_budget` in `infra/modules/monitoring/main.tf`: 15 USD monthly, e-mail at 80 % of actual and at 100 % of forecast. It works in Learner Lab. I first filtered it on the `Project` cost allocation tag, but a Learner Lab linked account cannot activate cost allocation tags (`AccessDeniedException`), so here it watches the whole account. That is stricter, since it also counts the other project. A real account would set `budget_filter_by_tag = true`.

![Figure 13.3. The $15 monthly budget with its two notifications, created by Terraform.](docs/report/term/t19-budget.png)

**Optimizations (how to get to $15 or close):**

1. **Run it only when used.** A rebuild takes 10 minutes, so destroy when idle: 40 hours a month × $0.20 ≈ **$8/month**, inside the budget. This is what I actually did.
2. **Replace the NAT gateway** with interface/gateway endpoints for ECR, SSM, CloudWatch and S3, or a t4g.nano NAT instance: −$28 to −$33.
3. **Graviton (t4g) instances** for k3s and PostgreSQL (both run on arm64; the image needs a multi-arch build): about −20 % on EC2, ≈ −$12.
4. **1-year Savings Plan** for the five always-on VMs: about −30 % on EC2, ≈ −$18.
5. **Fewer custom metrics:** publish pod metrics every 5 minutes instead of every minute, and drop the per-instance disk metrics on k3s nodes: ≈ −$5.

## 13.4 Teardown proof

`scripts/ops/teardown.sh` at 20:28: `terraform destroy` removed 102 resources in 3 min 22 s, and the script deleted the 4 snapshots made by the snapshot timer. Direct API checks afterwards: 0 instances, volumes, snapshots, VPCs, ALBs, EIPs, CloudFormation stacks, ECR repositories, SSM parameters, alarms or log groups with my prefix. Only the Terraform state bucket remains (a few KB, kept on purpose), plus the free $15 budget, which I re-created after the teardown as the cost guard.

![Figure 13.4. Teardown: destroy, snapshot cleanup and the leftover check.](docs/report/term/t14-teardown.png)

# 14. Reflection

**The hardest problem.** Learner Lab limits kept breaking things that work in a normal account. `aws_s3_bucket` failed because of an SCP on `GetBucketObjectLockConfiguration`; I moved the buckets into a CloudFormation stack that Terraform manages (ADR-0008). Then `terraform destroy` failed on non-empty versioned buckets, and I added a destroy-time step that deletes all object versions. The other hard part was availability under failure: my first self-heal drill had 68 failed requests because the only Traefik pod was on the node I killed. I fixed it with three Traefik replicas, a PDB and 30-second tolerations, and the zone drill then lost only 4 requests. The load test showed a third issue I had not thought about: eight pods with default SQLAlchemy pools need more connections than the database role allows.

**What I would do differently / next.**

- Three k3s servers (embedded etcd) across both zones, so `us-east-1a` is not special.
- Patroni or RDS for automatic database failover; today it is my script.
- A real domain with an ACM certificate instead of a self-signed one.
- Graviton instances and VPC endpoints instead of the NAT gateway to get closer to the budget even when running 24/7.
- Repeat the full load test after the connection-pool fix; I ran out of lab time and only checked it with the later drills.
- Secret rotation with dual roles, implemented instead of only planned.

**Sources and tools used.**

- AWS documentation: VPC, ALB, EC2 launch templates, SSM Run Command, CloudWatch agent, Budgets, S3 lifecycle and presigned URLs.
- k3s documentation (installation, Traefik `HelmChartConfig`). PostgreSQL 18 documentation (streaming replication, `passwordcheck`).
- Terraform AWS provider documentation. Trivy, gitleaks and GitHub Actions documentation.
- The course handout, rubric and `FREE_TIER_GUIDE.md`.
- **AI assistant:** I used Claude (Anthropic) as a pair engineer through the whole project. It drafted Terraform modules, scripts and manifests, ran the commands against my Learner Lab with the session keys I gave it, collected the logs and screenshots, and helped write this report. I made the decisions in the ADRs, reviewed the code, and checked every result in this report against the real outputs in my lab. The git commits carry a co-author line for this.
