# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/storage.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_elb_service_account" {
    defaults = { arn = "arn:aws:iam::156460612806:root" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock" }
  }
  mock_resource "aws_efs_file_system" {
    defaults = { arn = "arn:aws:elasticfilesystem:eu-west-1:111111111111:file-system/fs-00000000" }
  }
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  buckets = {
    media    = { intelligent_tiering = true }
    logs     = { expire_days = 90 }
    releases = { versioning = true, eventbridge = true }
    backup   = { versioning = true, force_destroy = true }
  }
  efs_access_points = {
    shared = { uid = 1000, gid = 1001, permissions = "770" }
    public = { uid = 1000, gid = 1001, permissions = "750", read_only = true }
  }
  kms_key_arn              = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000"
  backend_task_role        = { name = "magenx-cloud-developer-backend-task", arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-task" }
  codebuild_role           = { name = "magenx-cloud-developer-codebuild", arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-codebuild" }
  ssm_automation_role_name = "magenx-cloud-developer-ssm-automation"
  private_subnet_ids       = ["subnet-a", "subnet-b"]
  efs_security_group_id    = "sg-efs"
}

run "buckets_and_efs" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this["media"].bucket == "magenx-cloud-developer-media-111111111111"
    error_message = "Bucket names: <name_prefix>-<role>-<account id>."
  }
  assert {
    condition     = !aws_s3_bucket.this["media"].force_destroy && aws_s3_bucket.this["backup"].force_destroy
    error_message = "S11: force_destroy only where config.yaml sets it."
  }
  assert {
    condition = alltrue([
      for block in values(aws_s3_bucket_public_access_block.this) :
      block.block_public_acls && block.block_public_policy && block.ignore_public_acls && block.restrict_public_buckets
    ])
    error_message = "Every bucket blocks public access (S5)."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this["logs"].rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "B7: the logs bucket uses SSE-S3 for ALB log delivery."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this["releases"].rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "Releases and backups use the environment key."
  }
  assert {
    condition     = one(one(aws_s3_bucket_lifecycle_configuration.this["media"].rule).transition).storage_class == "INTELLIGENT_TIERING"
    error_message = "R11: media moves to Intelligent-Tiering, with no archive tiers."
  }
  assert {
    condition     = !contains(keys(aws_s3_bucket_policy.this), "media")
    error_message = "S5: the edge unit owns the media bucket policy."
  }
  assert {
    condition     = keys(aws_s3_bucket_notification.this) == ["releases"]
    error_message = "EventBridge notifications only where enabled."
  }
  assert {
    condition     = aws_efs_file_system.this.encrypted && aws_efs_file_system.this.throughput_mode == "elastic" && aws_efs_backup_policy.this.backup_policy[0].status == "ENABLED"
    error_message = "R4/S11: encrypted, elastic throughput, backups on."
  }
  assert {
    condition     = length(aws_efs_mount_target.this) == 2 && aws_efs_access_point.this["shared"].root_directory[0].path == "/shared"
    error_message = "A mount target per private subnet, an access point per directory."
  }
  assert {
    condition     = aws_iam_role_policy.backend_media.role == "magenx-cloud-developer-backend-task"
    error_message = "The backend task role gets media access here."
  }
}

run "media_and_logs_only" {
  command = plan

  variables {
    buckets = { media = {}, logs = {} }
  }

  assert {
    condition     = length(aws_iam_role_policy.codebuild_releases) == 0 && length(aws_iam_role_policy.automation_backup) == 0
    error_message = "No release or backup grants without those buckets."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    buckets           = { media = {}, archive = { expire_days = 0 } }
    efs_access_points = { shared = { uid = 1000, gid = 1001, permissions = "rwx" } }
  }

  expect_failures = [var.buckets, var.efs_access_points]
}
