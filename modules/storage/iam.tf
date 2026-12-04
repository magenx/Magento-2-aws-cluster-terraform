////////////////////////////////////////////////////[ ACCESS FOR SHARED ROLES ]//////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Permissions for the roles from foundation, attached here because this unit owns the buckets.
# The backend task role is Magento remote storage (aws-s3) on the media bucket: Flysystem reads object ACLs to
# report visibility and writes them with ACL "private".
# # ---------------------------------------------------------------------------------------------------------------------#
data "aws_iam_policy_document" "backend_media" {
  statement {
    sid       = "ListMedia"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.this["media"].arn]
  }
  statement {
    sid       = "ReadWriteMedia"
    actions   = ["s3:GetObject", "s3:GetObjectAcl", "s3:PutObject", "s3:PutObjectAcl", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.this["media"].arn}/*"]
  }
}

resource "aws_iam_role_policy" "backend_media" {
  name   = "media-bucket"
  role   = var.backend_task_role.name
  policy = data.aws_iam_policy_document.backend_media.json
}

data "aws_iam_policy_document" "codebuild_releases" {
  count = contains(keys(var.buckets), "releases") ? 1 : 0

  statement {
    sid       = "ReadReleases"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.this["releases"].arn, "${aws_s3_bucket.this["releases"].arn}/*"]
  }
  statement {
    sid       = "DecryptReleases"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "codebuild_releases" {
  count  = length(data.aws_iam_policy_document.codebuild_releases)
  name   = "releases-bucket"
  role   = var.codebuild_role.name
  policy = data.aws_iam_policy_document.codebuild_releases[0].json
}

data "aws_iam_policy_document" "automation_backup" {
  count = contains(keys(var.buckets), "backup") ? 1 : 0

  statement {
    sid       = "WriteBackups"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.this["backup"].arn}/*"]
  }
  statement {
    sid       = "EncryptBackups"
    actions   = ["kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "automation_backup" {
  count  = length(data.aws_iam_policy_document.automation_backup)
  name   = "backup-bucket"
  role   = var.ssm_automation_role_name
  policy = data.aws_iam_policy_document.automation_backup[0].json
}
