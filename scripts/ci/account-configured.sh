#!/usr/bin/env bash
# Exits 0 when the environment holds the identity of live/<prefix>-account: AWS_REGION, PROJECT_NAME,
# GITHUB_REPOSITORY, <PREFIX>_ACCOUNT_ID and <PREFIX>_ALERT_EMAILS (GitHub repository variables in CI, see
# .env.example). While any is missing or malformed, prints a warning and exits 3, so the workflows skip that account
# instead of failing at AWS sign-in. live/root.hcl checks the same values.
# Usage: scripts/ci/account-configured.sh <live/<account> directory>
set -Eeuo pipefail

account_dir=${1:?usage: account-configured.sh <live/<account> directory>}
prefix=$(basename "$account_dir" -account | tr '[:lower:]-' '[:upper:]_')
account_var="${prefix}_ACCOUNT_ID"
emails_var="${prefix}_ALERT_EMAILS"

missing=()
[[ "${AWS_REGION:-}" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]+$ ]] || missing+=(AWS_REGION)
[[ "${PROJECT_NAME:-}" =~ ^[a-z][a-z0-9-]{1,30}[a-z0-9]$ ]] || missing+=(PROJECT_NAME)
[[ "${GITHUB_REPOSITORY:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || missing+=(GITHUB_REPOSITORY)
[[ "${!account_var:-}" =~ ^[0-9]{12}$ ]] || missing+=("$account_var")
[[ "${!emails_var:-}" == *@* ]] || missing+=("$emails_var")

if ((${#missing[@]})); then
  list=$(IFS=,; echo "${missing[*]}")
  echo "::warning::$account_dir is not configured yet: set the GitHub variables ${list//,/, }. Skipped."
  exit 3
fi
