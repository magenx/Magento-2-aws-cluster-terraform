/////////////////////////////////////////////////////[ GITHUB ACTIONS CI ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# GitHub Actions signs in with short-lived OIDC tokens: no AWS keys are stored in GitHub.
#   plan role:  jobs in the GitHub environment "<environment>-plan", and pull requests if allow_pull_request_plans.
#               Read-only, plus the state lock files, the state key and the secret values the units manage.
#   apply role: jobs in the GitHub environment "<environment>". Protect those environments in GitHub
#               (deployment branch: module; required reviewers for production).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  github_oidc_host = "token.actions.githubusercontent.com"
  github_oidc_provider_arn = one(concat(
    aws_iam_openid_connect_provider.github[*].arn,
    data.aws_iam_openid_connect_provider.github[*].arn
  ))

  plan_subjects = concat(
    [for environment in var.environments : "repo:${var.github_repository}:environment:${environment}-plan"],
    var.allow_pull_request_plans ? ["repo:${var.github_repository}:pull_request"] : []
  )
  apply_subjects = [for environment in var.environments : "repo:${var.github_repository}:environment:${environment}"]

  apply_role_policy_arns = length(var.apply_role_policy_arns) > 0 ? var.apply_role_policy_arns : [
    "arn:${local.partition}:iam::aws:policy/AdministratorAccess"
  ]
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://${local.github_oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1
  url   = "https://${local.github_oidc_host}"
}

data "aws_iam_policy_document" "ci_plan_trust" {
  statement {
    sid     = "GitHubActionsPlan"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = local.plan_subjects
    }
  }
}

data "aws_iam_policy_document" "ci_apply_trust" {
  statement {
    sid     = "GitHubActionsApply"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = local.apply_subjects
    }
  }
}

resource "aws_iam_role" "ci_plan" {
  name                 = "${var.name}-ci-plan"
  description          = "GitHub Actions ${var.github_repository}: OpenTofu plans (read-only)"
  assume_role_policy   = data.aws_iam_policy_document.ci_plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "ci_plan_read_only" {
  role       = aws_iam_role.ci_plan.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

# A plan takes the state lock (a .tflock object next to the state) and reads the encrypted state.
data "aws_iam_policy_document" "ci_plan_state" {
  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]
  }
  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${local.state_bucket_arn}/*"]
  }
  statement {
    sid       = "StateLock"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/*.tflock"]
  }
  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.state.arn]
  }
}

resource "aws_iam_role_policy" "ci_plan_state" {
  name   = "opentofu-state"
  role   = aws_iam_role.ci_plan.id
  policy = data.aws_iam_policy_document.ci_plan_state.json
}

# A plan refreshes the secret versions the environment units manage (database, cache, Magento keys, SMTP), and
# ReadOnlyAccess cannot read secret values. Only through Secrets Manager: the role cannot decrypt anything else.
data "aws_iam_policy_document" "ci_plan_secrets" {
  statement {
    sid       = "ReadManagedSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:${local.partition}:secretsmanager:${local.region}:${local.account_id}:secret:*"]
  }
  statement {
    sid       = "DecryptSecrets"
    actions   = ["kms:Decrypt"]
    resources = ["arn:${local.partition}:kms:${local.region}:${local.account_id}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "ci_plan_secrets" {
  name   = "managed-secrets"
  role   = aws_iam_role.ci_plan.id
  policy = data.aws_iam_policy_document.ci_plan_secrets.json
}

resource "aws_iam_role" "ci_apply" {
  name                 = "${var.name}-ci-apply"
  description          = "GitHub Actions ${var.github_repository}: OpenTofu applies"
  assume_role_policy   = data.aws_iam_policy_document.ci_apply_trust.json
  max_session_duration = var.apply_role_max_session_hours * 3600
}

resource "aws_iam_role_policy_attachment" "ci_apply" {
  for_each   = toset(local.apply_role_policy_arns)
  role       = aws_iam_role.ci_apply.name
  policy_arn = each.value
}
