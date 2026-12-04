//////////////////////////////////////////////////////[ IMAGE PUSH ROLE ]///////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# GitHub Actions jobs in image_push.environment of image_push.repository may push to this environment's repositories.
# The OIDC provider belongs to the account unit. The default environment, <environment>-images, keeps image jobs
# apart from the <environment> jobs that assume the account's CI apply role.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  github_oidc_host   = "token.actions.githubusercontent.com"
  image_push         = var.image_push.repository != null
  image_push_subject = "repo:${coalesce(var.image_push.repository, "none/none")}:environment:${coalesce(var.image_push.environment, "${var.environment}-images")}"
}

data "aws_iam_openid_connect_provider" "github" {
  count = local.image_push ? 1 : 0
  url   = "https://${local.github_oidc_host}"
}

data "aws_iam_policy_document" "image_push_trust" {
  count = local.image_push ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github[0].arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = [local.image_push_subject]
    }
  }
}

data "aws_iam_policy_document" "image_push" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "PushAndPull"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [for repository in aws_ecr_repository.this : repository.arn]
  }
}

resource "aws_iam_role" "image_push" {
  count                = local.image_push ? 1 : 0
  name                 = "${local.name_prefix}-image-push"
  description          = "GitHub Actions ${var.image_push.repository}: push images to ${local.name_prefix}/*"
  assume_role_policy   = data.aws_iam_policy_document.image_push_trust[0].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "image_push" {
  count  = local.image_push ? 1 : 0
  name   = "ecr-push"
  role   = aws_iam_role.image_push[0].id
  policy = data.aws_iam_policy_document.image_push.json
}
