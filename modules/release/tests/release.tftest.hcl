# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/release.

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
  mock_resource "aws_codebuild_project" {
    defaults = { arn = "arn:aws:codebuild:eu-west-1:111111111111:project/magenx-cloud-developer-release" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-release-events" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:eu-west-1:111111111111:rule/magenx-cloud-developer-release" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:eu-west-1:111111111111:magenx-cloud-developer-release-dead-letter"
      url = "https://sqs.eu-west-1.amazonaws.com/111111111111/magenx-cloud-developer-release-dead-letter"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:eu-west-1:111111111111:log-group:/aws/codebuild/magenx-cloud-developer-release" }
  }
}

variables {
  project           = "magenx-cloud"
  environment       = "developer"
  release           = { key_prefix = "releases/" }
  app_root          = "/opt/magenx/magento"
  redeploy_services = ["backend", "cron"]
  kms_key_arn       = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000"
  alarm_topic_arn   = "arn:aws:sns:eu-west-1:111111111111:magenx-cloud-developer-devops"
  codebuild_role    = { name = "magenx-cloud-developer-codebuild", arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-codebuild" }
  network = {
    vpc_id                      = "vpc-0123456789abcdef0"
    private_subnet_ids          = ["subnet-a", "subnet-b"]
    codebuild_security_group_id = "sg-codebuild"
  }
  releases_bucket = { name = "magenx-cloud-developer-releases-111111111111", arn = "arn:aws:s3:::magenx-cloud-developer-releases-111111111111" }
  efs = {
    id  = "fs-00000000"
    arn = "arn:aws:elasticfilesystem:eu-west-1:111111111111:file-system/fs-00000000"
    access_points = {
      public   = { id = "fsap-public", read_only = true }
      shared   = { id = "fsap-shared", read_only = false }
      releases = { id = "fsap-releases", read_only = true }
    }
  }
  cluster_name = "magenx-cloud-developer"
  one_off_tasks = {
    magento = {
      family             = "magenx-cloud-developer-magento"
      capacity_provider  = "magenx-cloud-developer-backend"
      subnet_ids         = ["subnet-a"]
      security_group_id  = "sg-backend"
      task_role_arn      = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-task"
      execution_role_arn = "arn:aws:iam::111111111111:role/magenx-cloud-developer-backend-execution"
    }
  }
}

run "defaults" {
  command = apply

  assert {
    condition     = aws_cloudwatch_event_target.release.arn == aws_codebuild_project.release.arn
    error_message = "B8: EventBridge starts the build itself; no SSM document in between."
  }
  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.release.event_pattern).detail.object.key[0].wildcard == "releases/*.tar.gz"
    error_message = "Only release archives under the prefix start a build."
  }
  assert {
    condition     = jsondecode(one(aws_cloudwatch_event_target.release.input_transformer).input_template).environmentVariablesOverride[0].name == "RELEASE_FILE"
    error_message = "The object key reaches the build as RELEASE_FILE."
  }
  assert {
    condition     = one(aws_cloudwatch_event_target.release.dead_letter_config).arn == aws_sqs_queue.dead_letter.arn && aws_sqs_queue.dead_letter.kms_master_key_id == var.kms_key_arn
    error_message = "R16: undeliverable events go to an encrypted dead-letter queue."
  }
  assert {
    condition     = strcontains(one(aws_codebuild_project.release.source).buildspec, "mount -t efs -o tls,iam")
    error_message = "B2: the buildspec ships with the module and mounts EFS over TLS with IAM."
  }
  assert {
    condition     = { for variable in one(aws_codebuild_project.release.environment).environment_variable : variable.name => variable.value }["REDEPLOY_SERVICES"] == "backend cron"
    error_message = "R17: the build redeploys the backend services."
  }
  assert {
    condition     = aws_cloudwatch_log_group.build.name == "/aws/codebuild/magenx-cloud-developer-release" && aws_iam_role.events.name == "magenx-cloud-developer-release-events"
    error_message = "R16: names carry name_prefix; the log group matches the foundation CodeBuild logs grant."
  }
  assert {
    condition     = { for variable in one(aws_codebuild_project.release.environment).environment_variable : variable.name => variable.value }["SETUP_TASK"] == ""
    error_message = "Without release.setup the build runs no setup task."
  }
}

run "setup_task" {
  command = apply

  variables {
    release = { key_prefix = "releases/", setup = {} }
  }

  assert {
    condition     = { for variable in one(aws_codebuild_project.release.environment).environment_variable : variable.name => variable.value }["SETUP_TASK"] == "magenx-cloud-developer-magento"
    error_message = "release.setup runs the magento task by default."
  }
  assert {
    condition = jsondecode({ for variable in one(aws_codebuild_project.release.environment).environment_variable : variable.name => variable.value }["SETUP_OVERRIDES"]) == {
      containerOverrides = [{ name = "magento", command = ["setup:upgrade", "--keep-generated"] }]
    }
    error_message = "The setup task runs setup:upgrade --keep-generated in the magento container."
  }
  assert {
    condition = jsondecode({ for variable in one(aws_codebuild_project.release.environment).environment_variable : variable.name => variable.value }["SETUP_NETWORK"]).awsvpcConfiguration == {
      subnets = ["subnet-a"], securityGroups = ["sg-backend"], assignPublicIp = "DISABLED"
    }
    error_message = "The setup task runs in the backend subnets and security group."
  }
  assert {
    condition     = strcontains(one(aws_codebuild_project.release.source).buildspec, "aws ecs run-task") && strcontains(one(aws_codebuild_project.release.source).buildspec, "current points back at")
    error_message = "The buildspec runs the setup task and rolls current back when it fails."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    release = { keep_releases = 1, key_prefix = "releases", environment = "WINDOWS_CONTAINER" }
    efs     = { id = "fs-0", arn = "arn:aws:elasticfilesystem:eu-west-1:111111111111:file-system/fs-0", access_points = { shared = { id = "fsap-shared", read_only = false } } }
  }

  expect_failures = [var.release, var.efs]
}

run "rejects_unknown_setup_task" {
  command = plan

  variables {
    release = { setup = { task = "cli" } }
  }

  expect_failures = [var.release]
}
