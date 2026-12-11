# files bucket: attachments (items/), logical DB backups (backups/), node bootstrap scripts
# (bootstrap/) and deploy bundles from CI (deploy/). Private, versioned, encrypted.
data "aws_caller_identity" "current" {}
data "aws_elb_service_account" "this" {}

# Learner Lab SCP denies s3:GetBucketObjectLockConfiguration, which the Terraform
# aws_s3_bucket resource always reads, so `aws_s3_bucket` cannot be used there.
# The two buckets and ALL their settings (BPA, versioning, SSE, lifecycle, policies)
# are therefore declared in one CloudFormation stack managed by Terraform (ADR-0008).
locals {
  files_bucket = "${var.prefix}-files"
  logs_bucket  = "${var.prefix}-alb-logs"
  account_id   = data.aws_caller_identity.current.account_id
  deny_http = {
    Sid       = "DenyInsecureTransport"
    Effect    = "Deny"
    Principal = "*"
    Action    = "s3:*"
    Condition = { Bool = { "aws:SecureTransport" = "false" } }
  }
  bpa = {
    BlockPublicAcls       = true
    BlockPublicPolicy     = true
    IgnorePublicAcls      = true
    RestrictPublicBuckets = true
  }
  cfn = {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "${var.prefix} S3 buckets (files + alb/flow logs)"
    Resources = {
      Files = {
        Type           = "AWS::S3::Bucket"
        DeletionPolicy = "Delete"
        Properties = {
          BucketName                     = local.files_bucket
          PublicAccessBlockConfiguration = local.bpa
          OwnershipControls              = { Rules = [{ ObjectOwnership = "BucketOwnerEnforced" }] }
          VersioningConfiguration        = { Status = "Enabled" }
          BucketEncryption = { ServerSideEncryptionConfiguration = [{
            ServerSideEncryptionByDefault = { SSEAlgorithm = "aws:kms" } # AWS-managed aws/s3 key
            BucketKeyEnabled              = true
          }] }
          LifecycleConfiguration = { Rules = [
            {
              Id = "attachments-to-ia", Status = "Enabled", Prefix = "items/"
              Transitions = [
                { TransitionInDays = 30, StorageClass = "STANDARD_IA" },
                { TransitionInDays = 90, StorageClass = "GLACIER_IR" },
              ]
            },
            {
              Id                          = "backups-retention", Status = "Enabled", Prefix = "backups/"
              ExpirationInDays            = var.backup_retention_days
              NoncurrentVersionExpiration = { NoncurrentDays = 1 }
            },
            {
              Id                             = "noncurrent-versions", Status = "Enabled", Prefix = ""
              NoncurrentVersionExpiration    = { NoncurrentDays = 30 }
              AbortIncompleteMultipartUpload = { DaysAfterInitiation = 7 }
            },
          ] }
          Tags = [{ Key = "Project", Value = var.prefix }, { Key = "Name", Value = local.files_bucket }]
        }
      }
      FilesPolicy = {
        Type = "AWS::S3::BucketPolicy"
        Properties = {
          Bucket = { Ref = "Files" }
          PolicyDocument = { Version = "2012-10-17", Statement = [merge(local.deny_http, {
            Resource = ["arn:aws:s3:::${local.files_bucket}", "arn:aws:s3:::${local.files_bucket}/*"]
          })] }
        }
      }
      Logs = {
        Type           = "AWS::S3::Bucket"
        DeletionPolicy = "Delete"
        Properties = {
          BucketName                     = local.logs_bucket
          PublicAccessBlockConfiguration = local.bpa
          OwnershipControls              = { Rules = [{ ObjectOwnership = "BucketOwnerEnforced" }] }
          # ALB log delivery supports SSE-S3 only
          BucketEncryption       = { ServerSideEncryptionConfiguration = [{ ServerSideEncryptionByDefault = { SSEAlgorithm = "AES256" } }] }
          LifecycleConfiguration = { Rules = [{ Id = "expire", Status = "Enabled", Prefix = "", ExpirationInDays = var.backup_retention_days }] }
          Tags                   = [{ Key = "Project", Value = var.prefix }, { Key = "Name", Value = local.logs_bucket }]
        }
      }
      LogsPolicy = {
        Type = "AWS::S3::BucketPolicy"
        Properties = {
          Bucket = { Ref = "Logs" }
          PolicyDocument = { Version = "2012-10-17", Statement = [
            {
              Sid       = "AlbLogDelivery"
              Effect    = "Allow"
              Principal = { AWS = data.aws_elb_service_account.this.arn }
              Action    = "s3:PutObject"
              Resource  = "arn:aws:s3:::${local.logs_bucket}/alb/AWSLogs/${local.account_id}/*"
            },
            {
              Sid       = "FlowLogsWrite"
              Effect    = "Allow"
              Principal = { Service = "delivery.logs.amazonaws.com" }
              Action    = "s3:PutObject"
              Resource  = "arn:aws:s3:::${local.logs_bucket}/flow-logs/AWSLogs/${local.account_id}/*"
              Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
            },
            {
              Sid       = "FlowLogsAclCheck"
              Effect    = "Allow"
              Principal = { Service = "delivery.logs.amazonaws.com" }
              Action    = "s3:GetBucketAcl"
              Resource  = "arn:aws:s3:::${local.logs_bucket}"
              Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
            },
            merge(local.deny_http, {
              Resource = ["arn:aws:s3:::${local.logs_bucket}", "arn:aws:s3:::${local.logs_bucket}/*"]
            }),
          ] }
        }
      }
    }
    Outputs = {
      FilesArn = { Value = { "Fn::GetAtt" = ["Files", "Arn"] } }
      LogsArn  = { Value = { "Fn::GetAtt" = ["Logs", "Arn"] } }
    }
  }
}

resource "aws_cloudformation_stack" "buckets" {
  name          = "${var.prefix}-buckets"
  template_body = jsonencode(local.cfn)
  tags          = { Name = "${var.prefix}-buckets" }
}

# ---- node bootstrap scripts (no secrets inside; nodes fetch secrets from SSM themselves)
resource "aws_s3_object" "bootstrap" {
  for_each = fileset(var.bootstrap_dir, "*")
  bucket   = aws_cloudformation_stack.buckets.outputs["FilesArn"] != "" ? local.files_bucket : ""
  key      = "bootstrap/${each.value}"
  source   = "${var.bootstrap_dir}/${each.value}"
  # source_hash, not etag: with SSE-KMS the S3 ETag is not the MD5, so etag would never converge
  source_hash = filemd5("${var.bootstrap_dir}/${each.value}")
}

# On `terraform destroy` this is destroyed first (it depends on the stack) and empties both
# versioned buckets, so CloudFormation can delete them (aws_s3_bucket force_destroy equivalent).
resource "terraform_data" "empty_buckets_on_destroy" {
  input      = { files = local.files_bucket, logs = local.logs_bucket, script = abspath("${path.module}/../../../scripts/ops/empty-bucket.sh") }
  depends_on = [aws_cloudformation_stack.buckets, aws_s3_object.bootstrap]

  provisioner "local-exec" {
    when    = destroy
    command = "${self.input.script} ${self.input.files} && ${self.input.script} ${self.input.logs}"
  }
}
