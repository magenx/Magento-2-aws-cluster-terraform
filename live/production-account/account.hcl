# The production AWS account: holds the production environment only.
locals {
  # Replace with the 12-digit account ID. The generated AWS provider refuses
  # every other account, so a run fails until this is set.
  account_id = "000000000000"

  environments = ["production"]

  # Never true here: a plan can read everything in the state, so a pull
  # request could print production secrets.
  allow_pull_request_plans = false

  # Set to false if the account already has the GitHub OIDC identity provider.
  create_github_oidc_provider = true

  # Principals that may disable or delete the state key. Empty: nobody can,
  # until the key policy is changed. Add the break-glass admin role here.
  state_key_admin_arns = []

  # BASIC: scan on push, free. ENHANCED: continuous scans with Amazon Inspector, billed per image.
  ecr_scan_type = "BASIC"

  # CloudTrail (management events to S3, log_retention_days) and IAM Access Analyzer. Both
  # nearly free. Set cloudtrail = false where an organization trail covers the account.
  audit = {
    cloudtrail         = true
    log_retention_days = 365
    access_analyzer    = true
  }

  # Monthly cost forecast alerts, in USD, and who receives them.
  budget_limit_amount = 800
  alert_emails        = ["admin@magenx.cloud"]
}
