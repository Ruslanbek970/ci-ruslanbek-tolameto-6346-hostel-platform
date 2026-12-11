# ADR-0001: AWS track in the Learner Lab, us-east-1, two AZs

**Status:** accepted

## Context
I have no paid AWS account and no GCP credits. The AWS Academy Learner Lab gives a sandbox account with credits, but only `us-east-1`/`us-west-2`, no IAM role creation (only `LabRole` / `LabInstanceProfile`), sessions that stop after a few hours, and no AWS Budgets.

## Decision
AWS track in the Learner Lab, region `us-east-1`, AZs `us-east-1a` and `us-east-1b`. Everything is Terraform so that an expired session is fixed by `terraform apply`. Instances use `LabInstanceProfile`; the least-privilege policies I would use in a real account are written in `docs/iam/`.

## Alternatives considered
- Own AWS account (Free Tier): needs a card, and NAT + ALB are not free anyway.
- GCP free trial: same cost profile, no advantage for the course labs I did on AWS.

## Consequences
- + No personal spend. AWS Budgets works in the lab, so the $15 budget alert is real; it watches the whole lab account because a linked account cannot activate cost allocation tags.
- − One broad role for all instances (documented gap, see report §8).
- − Lab credentials in GitHub Secrets must be refreshed each session (ADR-0007).
