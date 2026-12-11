# Runbook: build, operate and tear down the platform

Everything runs from **AWS CloudShell** in the Learner Lab account (already authenticated with the lab role). No SSH: remote commands use SSM Run Command (`scripts/ops/*.sh`).

## 0. One-time tools in CloudShell

```bash
mkdir -p ~/bin && cd /tmp
curl -fsSLo tf.zip https://releases.hashicorp.com/terraform/1.14.3/terraform_1.14.3_linux_amd64.zip && unzip -o tf.zip -d ~/bin
export TF_DATA_DIR=/tmp/tfdata TF_PLUGIN_CACHE_DIR=/tmp/tfcache && mkdir -p $TF_PLUGIN_CACHE_DIR   # home is only 1 GB
git clone https://github.com/Ruslanbek970/ci-ruslanbek-tolameto-6346-hostel-platform.git ~/platform && cd ~/platform
```

## 1. State bucket (once) and apply

```bash
infra/bootstrap/create-state-bucket.sh
export TF_VAR_alert_email='<your e-mail>'          # SNS subscription, not committed
terraform -chdir=infra init
time terraform -chdir=infra apply -auto-approve      # ~6-8 min; confirm the SNS e-mail
```

## 2. First deploy

GitHub -> Settings -> Secrets and variables -> Actions: set `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` from *Learner Lab -> AWS Details -> Show*. Then *Actions -> ci -> Run workflow* on `main`. The `deploy` job applies `k8s/` and waits for the rollout.

```bash
scripts/ops/k.sh get nodes -L topology.kubernetes.io/zone
scripts/ops/k.sh -n hostel get deploy,hpa,pods -o wide
curl -sk $(terraform -chdir=infra output -raw alb_url)/info
```

## 3. Evidence and drills

| What | Command |
|---|---|
| DB unreachable from internet / public tier | `scripts/ops/network-test.sh` |
| Replication, roles, denied actions, password policy | `scripts/ops/db-evidence.sh` |
| Restore test (timed) | `scripts/ops/restore-test.sh` |
| Spiky load test + HPA | `scripts/ops/load-test.sh` |
| Pod kill + node VM terminate | `scripts/ops/self-heal.sh`, then `terraform -chdir=infra apply` |
| Zone failure (us-east-1b) | `scripts/ops/zone-drill.sh` |
| DB failover (timed RTO / RPO) | `scripts/ops/db-failover.sh` |
| Rolling update / rollback | push a commit (ci) / `rollback` workflow or `scripts/ops/rollback.sh` |
| Availability probe during any drill | `scripts/ops/probe.sh 120` |

## 4. Session expired?

Start the lab again, open CloudShell, `cd ~/platform && terraform -chdir=infra apply`. Stopped instances are started by the lab; Terraform fixes anything missing. Refresh the three GitHub secrets.

## 5. Teardown

```bash
scripts/ops/teardown.sh      # terraform destroy + script snapshots + leftover check
aws s3 rb s3://ci-ruslanbek-tolameto-6346-tfstate --force   # last: the state bucket itself
```
