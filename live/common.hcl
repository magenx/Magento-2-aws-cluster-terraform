# Settings shared by every account and environment. Read by live/root.hcl.
locals {
  # One region for every account. Replace the placeholder before the first run:
  # live/root.hcl refuses anything that is not a region name.
  region = "REPLACE-ME"

  # Prefix of the account-wide resources: state bucket and key, CI roles, cost alerts.
  # Changing it after the bootstrap renames (replaces) them.
  name = "magenx"

  # The repository whose GitHub Actions may assume the CI roles.
  github_repository = "magenx/Magento-2-aws-cluster-terraform"
}
