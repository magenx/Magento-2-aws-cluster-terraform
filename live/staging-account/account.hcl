# The staging AWS account: holds the developer and staging environments.
# The account ID and the alert addresses come from <PREFIX>_ACCOUNT_ID and <PREFIX>_ALERT_EMAILS (live/root.hcl).
locals {
  # One <name>-ci-plan and one <name>-ci-apply role serve all of them.
  environments = ["developer", "staging"]

  # Pull requests plan here before merge. This account holds no production data.
  allow_pull_request_plans = true

  # Set to false if the account already has the GitHub OIDC identity provider.
  create_github_oidc_provider = true

  # Principals that may disable or delete the state key. Empty: nobody can,
  # until the key policy is changed.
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

  # Monthly cost forecast alerts, in USD. They go to <PREFIX>_ALERT_EMAILS (live/root.hcl).
  budget_limit_amount = 800
}
