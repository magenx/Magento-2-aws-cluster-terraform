/////////////////////////////////////////////////////////[ MEDIA BUCKET ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Media bucket policy, here because it names the distribution (B4: the old policy had a wildcard principal ARN and
# Principal "*"). CloudFront reads objects through origin access control; the backend task role writes through its
# IAM policy (storage unit). Keys keep Magento's media/ prefix, so /media/* maps to the same key.
# # ---------------------------------------------------------------------------------------------------------------------#
data "aws_iam_policy_document" "media" {
  statement {
    sid       = "CloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${var.media_bucket.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.this.arn]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [var.media_bucket.arn, "${var.media_bucket.arn}/*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "media" {
  bucket = var.media_bucket.name
  policy = data.aws_iam_policy_document.media.json
}
