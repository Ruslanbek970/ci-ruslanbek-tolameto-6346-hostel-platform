#!/usr/bin/env bash
# One-time: private, encrypted, versioned S3 bucket for Terraform state (native S3 locking).
set -euo pipefail
PREFIX=ci-ruslanbek-tolameto-6346
REGION=${AWS_REGION:-us-east-1}
B="${PREFIX}-tfstate"

if aws s3api head-bucket --bucket "$B" 2>/dev/null; then echo "state bucket $B exists"; exit 0; fi
aws s3api create-bucket --bucket "$B" --region "$REGION"
aws s3api put-public-access-block --bucket "$B" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket "$B" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$B" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"aws:kms"},"BucketKeyEnabled":true}]}'
aws s3api put-bucket-tagging --bucket "$B" --tagging "TagSet=[{Key=Project,Value=${PREFIX}}]"
echo "created state bucket s3://$B"
