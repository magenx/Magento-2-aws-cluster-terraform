//////////////////////////////////////////////////////////[ S3 BUCKETS ]////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Buckets named <name_prefix>-<role>-<account id>, private, TLS only.
#   media     Magento media (remote storage). CloudFront reads it through OAC: the edge unit owns its bucket policy,
#             because only it knows the distribution ARN (S5). Intelligent-Tiering without archive tiers (R11).
#   logs      ALB and CloudFront access logs. SSE-S3, because ALB log delivery supports nothing else (B7). ACLs on:
#             CloudFront standard logging writes with an ACL grant.
#   releases  release archives for the release unit, SSE-KMS.
#   backup    backups, SSE-KMS.
# No force_destroy unless config.yaml sets it (S11). Access is granted to the roles from foundation (iam.tf).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  kms_buckets = toset([for name in keys(var.buckets) : name if contains(["releases", "backup"], name)])
}

resource "aws_s3_bucket" "this" {
  for_each      = var.buckets
  bucket        = "${local.name_prefix}-${each.key}-${local.account_id}"
  force_destroy = each.value.force_destroy
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = var.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  rule {
    # Magento's S3 driver writes with ACL "private", so media keeps ACLs; logs need them for CloudFront.
    object_ownership = contains(["media", "logs"], each.key) ? "BucketOwnerPreferred" : "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = var.buckets
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = var.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  versioning_configuration {
    status = each.value.versioning ? "Enabled" : "Suspended"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = var.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = contains(local.kms_buckets, each.key) ? "aws:kms" : "AES256"
      kms_master_key_id = contains(local.kms_buckets, each.key) ? var.kms_key_arn : null
    }
    bucket_key_enabled = contains(local.kms_buckets, each.key)
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = var.buckets
  bucket   = aws_s3_bucket.this[each.key].id

  rule {
    id     = "housekeeping"
    status = "Enabled"
    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }

    dynamic "transition" {
      for_each = each.value.intelligent_tiering ? [1] : []
      content {
        days          = 0
        storage_class = "INTELLIGENT_TIERING"
      }
    }

    dynamic "expiration" {
      for_each = each.value.expire_days == null ? [] : [each.value.expire_days]
      content {
        days = expiration.value
      }
    }

    dynamic "noncurrent_version_expiration" {
      for_each = each.value.versioning ? [each.value.noncurrent_days] : []
      content {
        noncurrent_days = noncurrent_version_expiration.value
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_notification" "this" {
  for_each    = { for name, bucket in var.buckets : name => bucket if bucket.eventbridge }
  bucket      = aws_s3_bucket.this[each.key].id
  eventbridge = true
}

# ---- Bucket policies (media: edge unit) -------------------------------------------------------------------------------
data "aws_elb_service_account" "this" {}

data "aws_iam_policy_document" "bucket" {
  for_each = { for name, bucket in var.buckets : name => bucket if name != "media" }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.this[each.key].arn, "${aws_s3_bucket.this[each.key].arn}/*"]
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

  # ALB access logs: the regional ELB account in older regions, the log delivery service in newer ones.
  dynamic "statement" {
    for_each = each.key == "logs" ? [1] : []
    content {
      sid       = "AlbAccessLogs"
      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/alb/AWSLogs/${local.account_id}/*"]
      principals {
        type        = "AWS"
        identifiers = [data.aws_elb_service_account.this.arn]
      }
    }
  }

  dynamic "statement" {
    for_each = each.key == "logs" ? [1] : []
    content {
      sid       = "AlbAccessLogsDelivery"
      actions   = ["s3:PutObject"]
      resources = ["${aws_s3_bucket.this[each.key].arn}/alb/AWSLogs/${local.account_id}/*"]
      principals {
        type        = "Service"
        identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
      }
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = data.aws_iam_policy_document.bucket
  bucket   = aws_s3_bucket.this[each.key].id
  policy   = each.value.json

  depends_on = [aws_s3_bucket_public_access_block.this]
}
