# Account-wide resources: state bucket and key, GitHub OIDC provider, CI roles,
# ECR registry scanning, cost alerts, CloudTrail and IAM Access Analyzer. Values come from ../account.hcl and
# the environment variables that live/root.hcl reads.
# First run in a new account: see the bootstrap in live/README.md.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//account"
}

locals {
  account = include.root.locals.account
}

inputs = {
  name                        = include.root.locals.name
  github_repository           = include.root.locals.github_repository
  environments                = local.account.environments
  allow_pull_request_plans    = local.account.allow_pull_request_plans
  create_github_oidc_provider = local.account.create_github_oidc_provider
  state_key_admin_arns        = local.account.state_key_admin_arns
  ecr_scan_type               = local.account.ecr_scan_type
  budget_limit_amount         = local.account.budget_limit_amount
  alert_emails                = include.root.locals.alert_emails
  audit                       = try(local.account.audit, {})
}
