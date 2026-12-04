# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/account.
# Plans only: prevent_destroy on the state bucket and key would stop the clean-up
# that follows an apply.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:root" }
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
  mock_data "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000", key_id = "00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::magenx-tfstate-111111111111" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:eu-west-1:111111111111:magenx-cost-alerts" }
  }
  mock_resource "aws_ce_anomaly_monitor" {
    defaults = { arn = "arn:aws:ce::111111111111:anomalymonitor/00000000-0000-0000-0000-000000000000" }
  }
}

variables {
  name                     = "magenx"
  github_repository        = "magenx/Magento-2-aws-cluster-terraform"
  environments             = ["developer", "staging"]
  allow_pull_request_plans = true
  budget_limit_amount      = 800
  alert_emails             = ["admin@example.com"]
}

run "staging_account" {
  command = plan

  assert {
    condition     = aws_s3_bucket.state.bucket == "magenx-tfstate-111111111111"
    error_message = "State bucket name must be <name>-tfstate-<account id>."
  }
  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "State bucket versioning must be on."
  }
  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.state.block_public_acls,
      aws_s3_bucket_public_access_block.state.block_public_policy,
      aws_s3_bucket_public_access_block.state.ignore_public_acls,
      aws_s3_bucket_public_access_block.state.restrict_public_buckets,
    ])
    error_message = "State bucket must block all public access."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.state.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "State bucket must encrypt with KMS."
  }
  assert {
    condition     = aws_kms_alias.state.name == "alias/magenx-tfstate"
    error_message = "live/root.hcl expects the state key alias alias/<name>-tfstate."
  }
  assert {
    condition     = aws_kms_key.state.enable_key_rotation && aws_kms_key.state.deletion_window_in_days == 30
    error_message = "State key needs rotation and a 30-day deletion window."
  }
  assert {
    condition     = length(data.aws_iam_policy_document.state_key.statement[1].condition) == 0
    error_message = "Without state_key_admin_arns, nobody is exempt from the deletion deny."
  }
  assert {
    condition = toset(local.plan_subjects) == toset([
      "repo:magenx/Magento-2-aws-cluster-terraform:environment:developer-plan",
      "repo:magenx/Magento-2-aws-cluster-terraform:environment:staging-plan",
      "repo:magenx/Magento-2-aws-cluster-terraform:pull_request",
    ])
    error_message = "Plan role subjects: ${jsonencode(local.plan_subjects)}"
  }
  assert {
    condition = toset(local.apply_subjects) == toset([
      "repo:magenx/Magento-2-aws-cluster-terraform:environment:developer",
      "repo:magenx/Magento-2-aws-cluster-terraform:environment:staging",
    ])
    error_message = "Apply role subjects: ${jsonencode(local.apply_subjects)}"
  }
  assert {
    condition     = aws_iam_role.ci_plan.name == "magenx-ci-plan" && aws_iam_role.ci_apply.name == "magenx-ci-apply"
    error_message = "CI role names must be <name>-ci-plan and <name>-ci-apply."
  }
  assert {
    condition     = aws_iam_role.ci_plan.max_session_duration == 3600 && aws_iam_role.ci_apply.max_session_duration == 14400
    error_message = "Session lengths: plan 1 hour, apply 4 hours by default."
  }
  assert {
    condition     = keys(aws_iam_role_policy_attachment.ci_apply) == ["arn:aws:iam::aws:policy/AdministratorAccess"]
    error_message = "Apply role defaults to AdministratorAccess."
  }
  assert {
    condition     = toset(data.aws_iam_policy_document.ci_plan_state.statement[2].resources) == toset(["arn:aws:s3:::magenx-tfstate-111111111111/*.tflock"])
    error_message = "Plan role may write only the lock files."
  }
  assert {
    condition = (
      data.aws_iam_policy_document.ci_plan_secrets.statement[0].actions == toset(["secretsmanager:GetSecretValue"]) &&
      one(data.aws_iam_policy_document.ci_plan_secrets.statement[1].condition).variable == "kms:ViaService"
    )
    error_message = "Plan role reads secret values through Secrets Manager only."
  }
  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1 && length(data.aws_iam_openid_connect_provider.github) == 0
    error_message = "The OIDC provider is created by default."
  }
  assert {
    condition     = aws_ecr_registry_scanning_configuration.this.scan_type == "BASIC" && one(aws_ecr_registry_scanning_configuration.this.rule).scan_frequency == "SCAN_ON_PUSH"
    error_message = "Default ECR scanning: BASIC on push."
  }
  assert {
    condition     = aws_sns_topic.cost.kms_master_key_id == "alias/magenx-cost-alerts"
    error_message = "Cost alert topic must be encrypted."
  }
  assert {
    condition     = aws_budgets_budget.account.limit_amount == "800" && aws_budgets_budget.account.time_unit == "MONTHLY"
    error_message = "Budget: 800 USD a month."
  }
}

run "production_account" {
  command = plan

  variables {
    environments                = ["production"]
    allow_pull_request_plans    = false
    create_github_oidc_provider = false
    state_key_admin_arns        = ["arn:aws:iam::222222222222:role/break-glass"]
    ecr_scan_type               = "ENHANCED"
  }

  assert {
    condition     = toset(local.plan_subjects) == toset(["repo:magenx/Magento-2-aws-cluster-terraform:environment:production-plan"])
    error_message = "Production must not trust pull request tokens: ${jsonencode(local.plan_subjects)}"
  }
  assert {
    condition     = local.apply_subjects == ["repo:magenx/Magento-2-aws-cluster-terraform:environment:production"]
    error_message = "Production apply subject."
  }
  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0 && length(data.aws_iam_openid_connect_provider.github) == 1
    error_message = "An existing OIDC provider is looked up, not created."
  }
  assert {
    condition     = length(one(data.aws_iam_policy_document.state_key.statement[1].condition).values) == 1 && contains(one(data.aws_iam_policy_document.state_key.statement[1].condition).values, "arn:aws:iam::222222222222:role/break-glass")
    error_message = "Break-glass principals are exempt from the deletion deny."
  }
  assert {
    condition     = one(aws_ecr_registry_scanning_configuration.this.rule).scan_frequency == "CONTINUOUS_SCAN"
    error_message = "ENHANCED scanning runs continuously."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    github_repository = "not-a-repository"
    environments      = []
  }

  expect_failures = [var.github_repository, var.environments]
}
