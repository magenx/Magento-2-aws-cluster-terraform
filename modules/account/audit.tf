//////////////////////////////////////////////////////[ AUDIT ]////////////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Lean account audit (S10): a CloudTrail trail and an IAM Access Analyzer, both free apart from S3 storage and KMS
# requests. Deliberately left out for cost: AWS Config, Security Hub, GuardDuty, CloudTrail data events and Insights.
#   - The trail records management events of every region to an S3 bucket, encrypted with its own KMS key, with log
#     file validation. Logs expire after audit.log_retention_days (PCI DSS keeps one year). No Glacier transition:
#     CloudTrail files are smaller than 128 KB, which S3 lifecycle does not transition by default.
#   - The account analyzer reports resources shared outside the account (S3, KMS, IAM roles, secrets, ...).
# Turn audit.cloudtrail off where an organization trail already covers the account.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  audit_trail_name = "${var.name}-audit"
  audit_trail_arn  = "arn:${local.partition}:cloudtrail:${local.region}:${local.account_id}:trail/${local.audit_trail_name}"
  audit_bucket     = "${var.name}-audit-${local.account_id}"
  audit_bucket_arn = "arn:${local.partition}:s3:::${local.audit_bucket}"
}

data "aws_iam_policy_document" "audit_key" {
  count = var.audit.cloudtrail ? 1 : 0

  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = [local.account_root]
    }
  }

  statement {
    sid       = "CloudTrailEncrypt"
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.audit_trail_arn]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values   = ["arn:${local.partition}:cloudtrail:*:${local.account_id}:trail/*"]
    }
  }

  statement {
    sid       = "CloudTrailDescribe"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.audit_trail_arn]
    }
  }
}

resource "aws_kms_key" "audit" {
  count                   = var.audit.cloudtrail ? 1 : 0
  description             = "${var.name}: CloudTrail logs"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.audit_key[0].json
}

resource "aws_kms_alias" "audit" {
  count         = var.audit.cloudtrail ? 1 : 0
  name          = "alias/${var.name}-audit"
  target_key_id = aws_kms_key.audit[0].key_id
}

# Access logging of the audit bucket itself would need another bucket: left out.
#trivy:ignore:AWS-0089
resource "aws_s3_bucket" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = local.audit_bucket

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_ownership_controls" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.audit[0].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "audit" {
  count                   = var.audit.cloudtrail ? 1 : 0
  bucket                  = aws_s3_bucket.audit[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Versioning keeps overwritten or deleted log files for 30 days; log file validation shows any change.
resource "aws_s3_bucket_versioning" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.audit[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.audit[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.audit[0].arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.audit[0].id

  rule {
    id     = "expire-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = var.audit.log_retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.audit]
}

data "aws_iam_policy_document" "audit_bucket" {
  count = var.audit.cloudtrail ? 1 : 0

  statement {
    sid       = "CloudTrailAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [local.audit_bucket_arn]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.audit_trail_arn]
    }
  }

  statement {
    sid       = "CloudTrailWrite"
    actions   = ["s3:PutObject"]
    resources = ["${local.audit_bucket_arn}/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.audit_trail_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [local.audit_bucket_arn, "${local.audit_bucket_arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "audit" {
  count  = var.audit.cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.audit[0].id
  policy = data.aws_iam_policy_document.audit_bucket[0].json

  depends_on = [aws_s3_bucket_public_access_block.audit]
}

# Management events only (the free first copy). No CloudWatch Logs delivery: it bills per GB ingested.
#trivy:ignore:AWS-0162
resource "aws_cloudtrail" "audit" {
  count                         = var.audit.cloudtrail ? 1 : 0
  name                          = local.audit_trail_name
  s3_bucket_name                = aws_s3_bucket.audit[0].id
  kms_key_id                    = aws_kms_key.audit[0].arn
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  depends_on = [aws_s3_bucket_policy.audit]
}

resource "aws_accessanalyzer_analyzer" "account" {
  count         = var.audit.access_analyzer ? 1 : 0
  analyzer_name = "${var.name}-account"
  type          = "ACCOUNT"
}
