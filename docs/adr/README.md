# Architecture Decision Records

| # | Decision |
|---|---|
| [0001](0001-aws-learner-lab-us-east-1.md) | AWS Learner Lab, us-east-1, two AZs |
| [0002](0002-single-nat-gateway.md) | One NAT gateway for both AZs + S3 gateway endpoint |
| [0003](0003-k3s-fixed-three-nodes-traefik.md) | k3s on three fixed VMs, ALB -> Traefik ingress |
| [0004](0004-postgres-streaming-replication.md) | PostgreSQL 18, async streaming replica, scripted promotion |
| [0005](0005-tls-self-signed-on-alb.md) | HTTPS on the ALB with a self-signed certificate in ACM |
| [0006](0006-secrets-ssm-parameter-store.md) | Secrets in SSM Parameter Store SecureString |
| [0007](0007-ci-credentials-and-deploy-path.md) | CI credentials and deploy through SSM Run Command |
| [0008](0008-s3-buckets-via-cloudformation.md) | S3 buckets in a CloudFormation stack (Learner Lab SCP) |
