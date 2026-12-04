///////////////////////////////////////////////////////////[ RELEASES ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Release deployment: an upload to the releases bucket starts the CodeBuild project through EventBridge. The old chain
# went through an SSM Automation document whose EventBridge target was the document ARN, which cannot start an
# automation (B8), and whose fixed name collided between environments (R16); EventBridge now starts the build itself.
# The build unpacks the release on EFS, switches the current symlink atomically, runs the setup task (Magento
# setup:upgrade) as a one-off ECS task and redeploys the backend services (R17), with the buildspec in this module
# (B2: the old one never existed).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  project_name = "${local.name_prefix}-release"

  setup = var.release.setup == null ? null : merge(var.one_off_tasks[var.release.setup.task], {
    container = coalesce(var.release.setup.container, var.release.setup.task)
    command   = var.release.setup.command
  })

  # JSON for aws ecs run-task, so the buildspec does no quoting.
  setup_environment = local.setup == null ? { SETUP_TASK = "" } : {
    SETUP_TASK      = local.setup.family
    SETUP_CONTAINER = local.setup.container
    SETUP_CAPACITY  = jsonencode([{ capacityProvider = local.setup.capacity_provider, weight = 1 }])
    SETUP_NETWORK = jsonencode({ awsvpcConfiguration = {
      subnets        = local.setup.subnet_ids
      securityGroups = [local.setup.security_group_id]
      assignPublicIp = "DISABLED"
    } })
    SETUP_OVERRIDES = jsonencode({ containerOverrides = [{ name = local.setup.container, command = local.setup.command }] })
  }
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "/aws/codebuild/${local.project_name}"
  retention_in_days = 30
  kms_key_id        = var.kms_key_arn
}

# Privileged mode is needed to mount EFS over TLS with IAM authorization; the build runs no containers (S8).
resource "aws_codebuild_project" "release" {
  name           = local.project_name
  description    = "${local.name_prefix}: deploy a release from S3 to EFS"
  service_role   = var.codebuild_role.arn
  build_timeout  = var.release.build_timeout
  queued_timeout = 60
  encryption_key = var.kms_key_arn

  artifacts {
    type = "NO_ARTIFACTS"
  }

  source {
    type      = "NO_SOURCE"
    buildspec = file("${path.module}/buildspec.yml")
  }

  environment {
    type            = var.release.environment
    compute_type    = var.release.compute_type
    image           = var.release.image
    privileged_mode = true

    dynamic "environment_variable" {
      for_each = merge(local.setup_environment, {
        RELEASE_FILE          = ""
        RELEASE_BUCKET        = var.releases_bucket.name
        KEY_PREFIX            = var.release.key_prefix
        KEEP_RELEASES         = tostring(var.release.keep_releases)
        APP_ROOT              = var.app_root
        EFS_ID                = var.efs.id
        PUBLIC_ACCESS_POINT   = var.efs.access_points["public"].id
        RELEASES_ACCESS_POINT = var.efs.access_points["releases"].id
        CLUSTER               = var.cluster_name
        REDEPLOY_SERVICES     = join(" ", var.redeploy_services)
      })
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  vpc_config {
    vpc_id             = var.network.vpc_id
    subnets            = var.network.private_subnet_ids
    security_group_ids = [var.network.codebuild_security_group_id]
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.build.name
    }
    s3_logs {
      status = "DISABLED"
    }
  }
}

# Storage grants the bucket and the EFS mount; this unit owns the project and the services it redeploys.
data "aws_iam_policy_document" "codebuild" {
  statement {
    sid       = "RedeployBackend"
    actions   = ["ecs:UpdateService"]
    resources = [for service in var.redeploy_services : "arn:${local.partition}:ecs:${local.region}:${local.account_id}:service/${var.cluster_name}/${service}"]
  }
  dynamic "statement" {
    for_each = local.setup == null ? [] : [local.setup]
    content {
      sid       = "RunSetupTask"
      actions   = ["ecs:RunTask"]
      resources = ["arn:${local.partition}:ecs:${local.region}:${local.account_id}:task-definition/${statement.value.family}:*"]
      condition {
        test     = "ArnEquals"
        variable = "ecs:cluster"
        values   = ["arn:${local.partition}:ecs:${local.region}:${local.account_id}:cluster/${var.cluster_name}"]
      }
    }
  }
  dynamic "statement" {
    for_each = local.setup == null ? [] : [local.setup]
    content {
      sid       = "WatchSetupTask"
      actions   = ["ecs:DescribeTasks"]
      resources = ["arn:${local.partition}:ecs:${local.region}:${local.account_id}:task/${var.cluster_name}/*"]
    }
  }
  dynamic "statement" {
    for_each = local.setup == null ? [] : [local.setup]
    content {
      sid       = "PassSetupTaskRoles"
      actions   = ["iam:PassRole"]
      resources = [statement.value.task_role_arn, statement.value.execution_role_arn]
      condition {
        test     = "StringEquals"
        variable = "iam:PassedToService"
        values   = ["ecs-tasks.amazonaws.com"]
      }
    }
  }
  statement {
    sid       = "FindMountTargets"
    actions   = ["elasticfilesystem:DescribeMountTargets"]
    resources = [var.efs.arn]
  }
  statement {
    sid       = "EncryptBuild"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "codebuild" {
  name   = "release-deployment"
  role   = var.codebuild_role.name
  policy = data.aws_iam_policy_document.codebuild.json
}

resource "aws_codestarnotifications_notification_rule" "release" {
  name        = "${local.project_name}-results"
  resource    = aws_codebuild_project.release.arn
  detail_type = "BASIC"
  event_type_ids = [
    "codebuild-project-build-state-failed",
    "codebuild-project-build-state-stopped",
    "codebuild-project-build-state-succeeded",
  ]

  target {
    address = var.alarm_topic_arn
  }
}

# # ---------------------------------------------------------------------------------------------------------------------#
# EventBridge rule and target. Events that cannot be delivered go to an encrypted dead-letter queue with a policy that
# admits only this rule (R16: the old queue had no policy, so EventBridge could not write to it).
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_cloudwatch_event_rule" "release" {
  name        = local.project_name
  description = "${local.name_prefix}: release uploaded"
  event_pattern = jsonencode({
    source      = ["aws.s3"]
    detail-type = ["Object Created"]
    detail = {
      bucket = { name = [var.releases_bucket.name] }
      object = { key = [{ wildcard = "${var.release.key_prefix}*.tar.gz" }] }
    }
  })
}

data "aws_iam_policy_document" "events_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "events" {
  name               = "${local.project_name}-events"
  description        = "${local.name_prefix}: EventBridge starts the release build"
  assume_role_policy = data.aws_iam_policy_document.events_trust.json
}

data "aws_iam_policy_document" "events" {
  statement {
    actions   = ["codebuild:StartBuild"]
    resources = [aws_codebuild_project.release.arn]
  }
}

resource "aws_iam_role_policy" "events" {
  name   = "start-release-build"
  role   = aws_iam_role.events.id
  policy = data.aws_iam_policy_document.events.json
}

resource "aws_cloudwatch_event_target" "release" {
  rule      = aws_cloudwatch_event_rule.release.name
  target_id = "codebuild"
  arn       = aws_codebuild_project.release.arn
  role_arn  = aws_iam_role.events.arn

  input_transformer {
    input_paths = { key = "$.detail.object.key" }
    input_template = jsonencode({
      environmentVariablesOverride = [{ name = "RELEASE_FILE", value = "<key>", type = "PLAINTEXT" }]
    })
  }

  retry_policy {
    maximum_retry_attempts       = 2
    maximum_event_age_in_seconds = 3600
  }

  dead_letter_config {
    arn = aws_sqs_queue.dead_letter.arn
  }
}

resource "aws_sqs_queue" "dead_letter" {
  name                      = "${local.project_name}-dead-letter"
  message_retention_seconds = 1209600
  kms_master_key_id         = var.kms_key_arn
}

data "aws_iam_policy_document" "dead_letter" {
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.dead_letter.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.release.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "dead_letter" {
  queue_url = aws_sqs_queue.dead_letter.id
  policy    = data.aws_iam_policy_document.dead_letter.json
}

resource "aws_cloudwatch_metric_alarm" "dead_letter" {
  alarm_name          = "${local.project_name}-dead-letter"
  alarm_description   = "${local.name_prefix}: a release upload did not start a build"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.dead_letter.name }
  comparison_operator = "GreaterThanThreshold"
  statistic           = "Maximum"
  threshold           = 0
  period              = 300
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alarm_topic_arn]
}
