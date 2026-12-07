#!/usr/bin/env bash
# Exits 0 when live/<account>/account.hcl holds a real account ID and live/common.hcl a region. While either is still
# the placeholder, prints a warning and exits 3, so the workflows skip that account instead of failing at AWS sign-in.
# Usage: scripts/ci/account-configured.sh <live/<account> directory>
set -Eeuo pipefail

account_dir=${1:?usage: account-configured.sh <live/<account> directory>}

cd "$(git rev-parse --show-toplevel)"

hcl_string() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\\1/p" "$2" | head -n 1; }
account_id=$(hcl_string account_id "$account_dir/account.hcl")
region=$(hcl_string region live/common.hcl)

missing=()
[[ "$account_id" =~ ^[0-9]{12}$ && "$account_id" != 000000000000 ]] || missing+=("account_id in $account_dir/account.hcl")
[[ "$region" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]$ ]] || missing+=("region in live/common.hcl")

if ((${#missing[@]})); then
  list=$(IFS=,; echo "${missing[*]}")
  echo "::warning::$account_dir is not configured yet: set ${list//,/ and }. Skipped."
  exit 3
fi
