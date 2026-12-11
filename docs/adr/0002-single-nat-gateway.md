# ADR-0002: One NAT gateway for both AZs (+ S3 gateway endpoint)

**Status:** accepted

## Context
App and DB subnets are private and need egress (ECR, SSM, CloudWatch, apt/PGDG mirrors, get.k3s.io). A NAT gateway costs about $0.045/h (~$33/month) plus $0.045/GB. My variant budget is **$15/month**.

## Decision
One NAT gateway in `public-a`, shared by both AZs through the `app` and `db` route tables. An S3 **gateway endpoint** (free) carries backups, bootstrap scripts, deploy bundles and attachments, so they don't pay NAT data processing.

## Alternatives considered
- NAT per AZ: survives an AZ outage for egress, but doubles the largest fixed cost.
- NAT instance (t3.nano): cheaper, but one more VM to patch and a single point of failure as well.
- No NAT at all (public IPs on nodes): breaks the "private app/db tiers" requirement.

## Consequences
- + Saves ~$33/month vs two NATs.
- − If `us-east-1a` fails, nodes in `us-east-1b` lose **egress** (new image pulls, CloudWatch, SSM). Already-running pods keep serving through the ALB, and inbound traffic is not affected. Accepted for this budget; in production I'd add the second NAT.
