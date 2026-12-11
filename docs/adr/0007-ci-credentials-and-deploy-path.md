# ADR-0007: CI credentials and the deploy path (SSM Run Command instead of a public Kubernetes API)

**Status:** accepted

## Context
GitHub Actions must push to ECR and deploy to a cluster whose API (6443) is private. In a real account I'd use GitHub OIDC -> an IAM role; the Learner Lab cannot create IAM roles or OIDC providers.

## Decision
- CI uses the **short-lived Learner Lab session credentials** stored as GitHub Secrets (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`). They expire after the lab session (~4 h); push/deploy steps are skipped when the secrets are missing so the pipeline stays green between sessions.
- Deploy = upload `k8s/` as a bundle to S3, then **SSM Run Command** on the k3s server runs `deploy-on-node.sh`: create the Secret from SSM, `kubectl apply`, `kubectl rollout status --timeout=240s`. A non-zero exit fails the job.
- Rollback = `rollback.yml` (`kubectl rollout undo` or redeploy an older immutable SHA tag).

## Alternatives considered
- Expose 6443 to GitHub's IP ranges: thousands of CIDRs, and a public control plane.
- Self-hosted runner on a node with `LabInstanceProfile`: no secrets in GitHub at all, but a runner with cluster-admin inside the cluster is a bigger blast radius and one more service to keep running.

## Consequences
- + The Kubernetes API is never exposed; every deploy is audited in SSM command history.
- − Lab secrets have to be pasted again each session. Real account: OIDC role `ci-deployer` with the policy in `docs/iam/ci-deployer-policy.json`.
