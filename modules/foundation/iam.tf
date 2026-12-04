/////////////////////////////////////////////////////////[ SHARED ROLES ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Roles that resource policies in later units name as principals (EFS file system policy, S3 bucket policies), so
# they must exist first. Each role gets here only what does not depend on another unit. The unit that owns a
# resource attaches the permissions for it, for example storage adds media bucket access to the backend task role.
#   <service>-task       the ECS task role: what the application may call
#   <service>-execution  the ECS task execution role: image pull, logs, secrets for the container definition
#   codebuild            release builds (release unit)
#   ssm-automation       the release automation document (release unit)
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  parameter_arn = "arn:${local.partition}:ssm:${local.region}:${local.account_id}:parameter${local.parameter_path}/*"
  secret_arn    = "arn:${local.partition}:secretsmanager:${local.region}:${local.account_id}:secret:${local.name_prefix}/*"
}

data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:ecs:${local.region}:${local.account_id}:*"]
    }
  }
}

# ---- ECS task execution roles -----------------------------------------------------------------------------------------
resource "aws_iam_role" "ecs_execution" {
  for_each           = toset(var.ecs_services)
  name               = "${local.name_prefix}-${each.key}-execution"
  description        = "${local.name_prefix}: ECS task execution role of ${each.key}"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

resource "aws_iam_role_policy_attachment" "ecs_execution" {
  for_each   = toset(var.ecs_services)
  role       = aws_iam_role.ecs_execution[each.key].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_execution" {
  statement {
    sid       = "ContainerSecrets"
    actions   = ["ssm:GetParameters", "secretsmanager:GetSecretValue"]
    resources = [local.parameter_arn, local.secret_arn]
  }
  statement {
    sid       = "DecryptContainerSecrets"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.environment.arn]
  }
}

resource "aws_iam_role_policy" "ecs_execution" {
  for_each = toset(var.ecs_services)
  name     = "container-secrets"
  role     = aws_iam_role.ecs_execution[each.key].id
  policy   = data.aws_iam_policy_document.ecs_execution.json
}

# ---- ECS task roles ---------------------------------------------------------------------------------------------------
resource "aws_iam_role" "ecs_task" {
  for_each           = toset(var.ecs_services)
  name               = "${local.name_prefix}-${each.key}-task"
  description        = "${local.name_prefix}: ECS task role of ${each.key}"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

data "aws_iam_policy_document" "ecs_task" {
  statement {
    sid = "EcsExec"
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ReadParameters"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = [local.parameter_arn]
  }
  statement {
    sid       = "DecryptParameters"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.environment.arn]
  }
}

resource "aws_iam_role_policy" "ecs_task" {
  for_each = toset(var.ecs_services)
  name     = "exec-and-parameters"
  role     = aws_iam_role.ecs_task[each.key].id
  policy   = data.aws_iam_policy_document.ecs_task.json
}

# ---- CodeBuild --------------------------------------------------------------------------------------------------------
data "aws_iam_policy_document" "codebuild_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "codebuild" {
  name               = "${local.name_prefix}-codebuild"
  description        = "${local.name_prefix}: release builds"
  assume_role_policy = data.aws_iam_policy_document.codebuild_trust.json
}

data "aws_iam_policy_document" "codebuild" {
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:/aws/codebuild/${local.name_prefix}-*"]
  }
  statement {
    sid = "VpcNetworkInterfaces"
    actions = [
      "ec2:CreateNetworkInterface",
      "ec2:DeleteNetworkInterface",
      "ec2:DescribeDhcpOptions",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSubnets",
      "ec2:DescribeVpcs",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "VpcNetworkInterfacePermission"
    actions   = ["ec2:CreateNetworkInterfacePermission"]
    resources = ["arn:${local.partition}:ec2:${local.region}:${local.account_id}:network-interface/*"]
    condition {
      test     = "StringEquals"
      variable = "ec2:AuthorizedService"
      values   = ["codebuild.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "codebuild" {
  name   = "logs-and-vpc"
  role   = aws_iam_role.codebuild.id
  policy = data.aws_iam_policy_document.codebuild.json
}

# ---- SSM automation ---------------------------------------------------------------------------------------------------
data "aws_iam_policy_document" "ssm_automation_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ssm.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "ssm_automation" {
  name               = "${local.name_prefix}-ssm-automation"
  description        = "${local.name_prefix}: release automation"
  assume_role_policy = data.aws_iam_policy_document.ssm_automation_trust.json
}
