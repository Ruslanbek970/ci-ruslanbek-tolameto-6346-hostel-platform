# ADR-0008: S3 buckets declared in a CloudFormation stack managed by Terraform

**Status:** accepted

## Context
In the Learner Lab a service control policy denies `s3:GetBucketObjectLockConfiguration`. The Terraform `aws_s3_bucket` resource reads that setting on every create/refresh, so it fails with AccessDenied even though creating buckets is allowed.

## Decision
The `files` and `alb-logs` buckets, with Block Public Access, ownership controls, versioning, encryption, lifecycle rules and bucket policies, are one `AWS::CloudFormation` template rendered by Terraform (`jsonencode`) and applied with `aws_cloudformation_stack`. Objects (bootstrap scripts) are still `aws_s3_object`. The state bucket is created once by `infra/bootstrap/create-state-bucket.sh` with the AWS CLI.

## Consequences
- + Still one `terraform apply` / `destroy`; settings are code and reviewed in PRs.
- − Drift inside the buckets is detected by CloudFormation drift detection, not by `terraform plan`.
- − Trivy's Terraform S3 checks don't see inside the template; the storage review in the report is done by hand (`aws s3api get-bucket-*`). In a real account I'd go back to the native `aws_s3_bucket_*` resources.
