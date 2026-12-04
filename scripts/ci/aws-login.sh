#!/usr/bin/env bash
# Signs a GitHub Actions job in to AWS with its OIDC token: no AWS keys are stored in GitHub.
# Assumes <name>-ci-<role> in the account of live/<account>/account.hcl and exports short-lived credentials to the
# following steps of the job, masked in the log. The job needs "permissions: id-token: write".
#
# Usage: scripts/ci/aws-login.sh <live/<account> directory> <plan|apply>
#   AWS_SESSION_SECONDS  session length (default 3600; at most the role's maximum session duration)
set -Eeuo pipefail

account_dir=${1:?usage: aws-login.sh <live/<account> directory> <plan|apply>}
role=${2:?usage: aws-login.sh <live/<account> directory> <plan|apply>}
[[ "$role" == plan || "$role" == apply ]] || { echo "::error::role must be plan or apply" >&2; exit 1; }
[[ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]] || {
  echo "::error::no OIDC token: the job needs permissions id-token: write (forks and Dependabot get none)" >&2
  exit 1
}

cd "$(git rev-parse --show-toplevel)"

hcl_string() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\\1/p" "$2" | head -n 1; }
account_id=$(hcl_string account_id "$account_dir/account.hcl")
name=$(hcl_string name live/common.hcl)
region=$(hcl_string region live/common.hcl)

[[ "$account_id" =~ ^[0-9]{12}$ && "$account_id" != 000000000000 ]] || {
  echo "::error::set account_id in $account_dir/account.hcl" >&2
  exit 1
}

role_arn="arn:aws:iam::$account_id:role/$name-ci-$role"

token=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | jq -er .value)
echo "::add-mask::$token"

credentials=$(aws sts assume-role-with-web-identity \
  --role-arn "$role_arn" \
  --role-session-name "github-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" \
  --web-identity-token "$token" \
  --duration-seconds "${AWS_SESSION_SECONDS:-3600}" \
  --region "$region" \
  --query Credentials --output json)

key_id=$(jq -er .AccessKeyId <<< "$credentials")
secret=$(jq -er .SecretAccessKey <<< "$credentials")
session=$(jq -er .SessionToken <<< "$credentials")
echo "::add-mask::$secret"
echo "::add-mask::$session"

{
  echo "AWS_ACCESS_KEY_ID=$key_id"
  echo "AWS_SECRET_ACCESS_KEY=$secret"
  echo "AWS_SESSION_TOKEN=$session"
  echo "AWS_REGION=$region"
  echo "AWS_DEFAULT_REGION=$region"
} >> "${GITHUB_ENV:?not running in GitHub Actions}"

echo "Signed in as $role_arn"
