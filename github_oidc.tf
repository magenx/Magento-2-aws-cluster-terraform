/////////////////////////////////////////////////[ GITHUB ACTIONS OIDC ROLE ]////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Lets a GitHub Actions workflow that builds and tests the container images push them to the project ECR repositories.
# GitHub signs in with a short-lived OIDC token: no AWS access keys are stored in GitHub.
# Only jobs that run in the configured GitHub environment of the configured repository can assume the role.
# The workflow needs `permissions: id-token: write` and the values of `terraform output github_environment_variables`.
#
# New environment: the imgproxy Lambda function needs its image before it can be created. Create the role and the
# repositories first, push the images, then run a full apply:
#   terraform apply -target=aws_iam_role_policy.github_actions_ecr \
#     -target='module.ecr["backend"].aws_ecr_repository.this[0]' \
#     -target='module.ecr["varnish"].aws_ecr_repository.this[0]' \
#     -target='module.ecr["imgproxy"].aws_ecr_repository.this[0]'
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  github = merge({
    create               = false
    create_oidc_provider = true
    repository           = ""
    environment          = local.environment
  }, try(local.env.github, {}))

  github_oidc_url = "token.actions.githubusercontent.com"
  github_actions  = local.github.create && local.github.repository != ""
  # Built from names, not from module.ecr: the role can be created before the
  # repositories, and a targeted apply of it does not pull in the imgproxy
  # Lambda function, which needs an image.
  ecr_repositories = [
    for name, repository in local.env.ecr.repository :
    "arn:${split(":", data.aws_caller_identity.current.arn)[1]}:ecr:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:repository/${local.project}-images/${name}"
    if local.env.ecr.create && repository.create_repository
  ]
}

# # ---------------------------------------------------------------------------------------------------------------------#
# Create the GitHub OIDC identity provider, or use the one the account already has (one per account)
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_iam_openid_connect_provider" "github" {
  count          = local.github_actions && local.github.create_oidc_provider ? 1 : 0
  url            = "https://${local.github_oidc_url}"
  client_id_list = ["sts.amazonaws.com"]
  tags = {
    Name = "${local.project}-github"
  }
}

data "aws_iam_openid_connect_provider" "github" {
  count = local.github_actions && !local.github.create_oidc_provider ? 1 : 0
  url   = "https://${local.github_oidc_url}"
}

# # ---------------------------------------------------------------------------------------------------------------------#
# Create IAM role for GitHub Actions to push images to the project ECR repositories
# # ---------------------------------------------------------------------------------------------------------------------#
data "aws_iam_policy_document" "github_actions_assume" {
  count = local.github_actions ? 1 : 0
  statement {
    sid     = "GitHubActionsEnvironment"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = concat(aws_iam_openid_connect_provider.github[*].arn, data.aws_iam_openid_connect_provider.github[*].arn)
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:sub"
      values   = ["repo:${local.github.repository}:environment:${local.github.environment}"]
    }
  }
}

data "aws_iam_policy_document" "github_actions_ecr" {
  count = local.github_actions && length(local.ecr_repositories) > 0 ? 1 : 0
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPushPull"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart"
    ]
    resources = local.ecr_repositories
  }
}

resource "aws_iam_role" "github_actions" {
  count                = local.github_actions ? 1 : 0
  name                 = "${local.project}-github-actions-ecr"
  description          = "GitHub Actions ${local.github.repository} (${local.github.environment}) pushes container images to ECR"
  assume_role_policy   = data.aws_iam_policy_document.github_actions_assume[0].json
  max_session_duration = 3600
  tags = {
    Name = "${local.project}-github-actions-ecr"
  }
}

resource "aws_iam_role_policy" "github_actions_ecr" {
  count  = length(data.aws_iam_policy_document.github_actions_ecr)
  name   = "${local.project}-github-actions-ecr"
  role   = aws_iam_role.github_actions[0].id
  policy = data.aws_iam_policy_document.github_actions_ecr[0].json
}
