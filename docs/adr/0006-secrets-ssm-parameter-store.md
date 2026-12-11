# ADR-0006: Secrets in SSM Parameter Store (SecureString), fetched at boot/deploy

**Status:** accepted

## Context
DB passwords (`admin`, `app_rw`, `app_ro`, `replicator`), the app `SECRET_KEY` and the k3s join token must live in a cloud secret manager and reach VMs/pods without being in git, user data, images or Terraform outputs.

## Decision
- Terraform generates them with `random_password` (24 chars, upper/lower/digits, no symbols: variant min length 16, symbol not required) and stores them as **SSM Parameter Store SecureString** under `/ci-ruslanbek-tolameto-6346/…` (KMS `aws/ssm`). Secrets Manager would work too ($0.40/secret/month); Parameter Store standard tier is free and is the assignment's documented fallback.
- DB VMs read them with the instance role at boot (psql variables, `.pgpass` mode 0400 owned by `postgres`).
- The k3s server builds the Kubernetes Secret `app-secrets` at **deploy time** from SSM; pods get files `/run/secrets/app/*` (mode 0400 + fsGroup) and use `DB_PASSWORD_FILE` / `SECRET_KEY_FILE`.
- Outputs show parameter **names** only. State is in the private, KMS-encrypted, versioned state bucket.

## Consequences
- + No secret in git, images, user data or outputs (gitleaks runs on the whole history in CI).
- − Values are still inside Terraform state, so access to the state bucket = access to secrets. Real account: restrict the bucket to the CI role, or create passwords outside Terraform (`ephemeral`/write-only attributes).
- Rotation plan: see report §8 (new `app_rw` password with dual-role swap, no downtime).
