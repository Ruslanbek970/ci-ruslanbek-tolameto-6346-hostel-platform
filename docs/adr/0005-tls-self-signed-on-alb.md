# ADR-0005: HTTPS on the ALB with a self-signed certificate imported into ACM

**Status:** accepted

## Context
HTTPS is required. ACM public certificates need DNS validation for a domain I own; the Learner Lab has no Route 53 domain and I don't want to buy one.

## Decision
Terraform's `tls` provider creates an RSA key and a self-signed certificate; it is imported into ACM and attached to the HTTPS listener (policy `ELBSecurityPolicy-TLS13-1-2-2021-06`). Port 80 only redirects to 443. TLS ends at the ALB; ALB -> node traffic stays inside the VPC on port 80.

## Alternatives considered
- ACM public certificate + Route 53: the real answer, needs a domain.
- Let's Encrypt in Traefik: needs a public DNS name pointing at the nodes, and the nodes are private.

## Consequences
- + Traffic is encrypted end-user -> ALB, modern TLS only.
- − Browsers show "certificate not trusted" because no public CA signed it; `curl -k` is needed for tests. A real domain + ACM DNS validation removes the warning without other changes.
- − The private key is in Terraform state, which is why state lives in an encrypted private bucket.
