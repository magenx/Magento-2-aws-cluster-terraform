#!/usr/bin/env bash
# Plans or applies one environment with Terragrunt: optionally the account unit of its AWS account first, then every
# unit of live/<account>/<environment>/terragrunt.stack.hcl in dependency order.
# Writes a Markdown summary (one line per unit) to $SUMMARY_FILE and to the job summary.
#
# Usage: scripts/ci/run.sh <environment> <plan|apply|drift> [--with-account]
#        scripts/ci/run.sh --account <live/<account> directory> <plan|apply|drift>
#   plan   plan every unit; exit 1 on errors
#   apply  apply every unit (Terragrunt approves run --all applies itself with --non-interactive)
#   drift  plan with -detailed-exitcode; exit 2 when anything differs from the state
#   --with-account  also plan or apply live/<account>/account first
#   --account       only the account unit, for an account that holds no environment yet
# Needs AWS credentials for the account (.github/actions/aws-credentials in CI) and the tools of .tool-versions.
set -Eeuo pipefail

usage="usage: run.sh <environment> <plan|apply|drift> [--with-account] | run.sh --account <directory> <plan|apply|drift>"
root=$(git rev-parse --show-toplevel)
cd "$root"

if [[ "${1:-}" == --account ]]; then
  account_dir=${2:?$usage}
  mode=${3:?$usage}
  environment=""
  with_account=true
  [[ -f "$account_dir/account/terragrunt.hcl" ]] || { echo "::error::no account unit in $account_dir" >&2; exit 1; }
else
  environment=${1:?$usage}
  mode=${2:?$usage}
  with_account=false
  [[ "${3:-}" == --with-account ]] && with_account=true
  environment_dir=$(scripts/ci/environment-dir.sh "$environment")
  account_dir=$(dirname "$environment_dir")
fi
name=${environment:-$(basename "$account_dir")}

SUMMARY_FILE=${SUMMARY_FILE:-${RUNNER_TEMP:-/tmp}/summary-$name-$mode.md}
log_dir=${RUNNER_TEMP:-/tmp}/logs-$name-$mode
mkdir -p "$log_dir"

export TG_NON_INTERACTIVE=true
export TG_NO_COLOR=true
export TG_PROVIDER_CACHE=true
export TF_IN_AUTOMATION=true

tofu_args=(-lock-timeout=10m -no-color)
case "$mode" in
  plan) tofu_args=(plan "${tofu_args[@]}") ;;
  drift) tofu_args=(plan -detailed-exitcode "${tofu_args[@]}") ;;
  apply) tofu_args=(apply "${tofu_args[@]}") ;;
  *) echo "::error::mode must be plan, apply or drift" >&2; exit 1 ;;
esac

status=0
# run_dir <label> <directory> <terragrunt arguments...>: runs Terragrunt, keeps the log, records the exit code.
run_dir() {
  local label=$1 dir=$2 code=0
  shift 2
  echo "::group::$mode $label"
  (cd "$dir" && terragrunt "$@") 2>&1 | tee "$log_dir/$label.log" || code=${PIPESTATUS[0]}
  echo "::endgroup::"
  if ((code == 2)) && [[ "$mode" == drift ]]; then
    ((status == 1)) || status=2
  elif ((code != 0)); then
    echo "::error::$mode $label failed (exit code $code)"
    status=1
  fi
}

if $with_account; then
  account_args=("${tofu_args[@]}")
  [[ "$mode" == apply ]] && account_args+=(-auto-approve)
  run_dir account "$account_dir/account" run -- "${account_args[@]}"
fi
[[ -n "$environment" ]] && run_dir "$environment" "$environment_dir" run --all -- "${tofu_args[@]}"

# One line per unit: the OpenTofu result lines, with the unit path Terragrunt puts in front of them.
{
  echo "### $mode: $name"
  echo
  echo '```text'
  cat "$log_dir"/*.log |
    grep -E '(Plan: [0-9]+ to add|No changes\.|Apply complete!|Error: )' |
    sed -E 's/^[0-9:.]+ +(STDOUT +)?//' || echo "(no result lines; see the job log)"
  echo '```'
  case "$status" in
    0) echo "Result: success" ;;
    2) echo "Result: **drift** (changes outside OpenTofu or not yet applied)" ;;
    *) echo "Result: **failed** (see the job log)" ;;
  esac
} > "$SUMMARY_FILE"

[[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && cat "$SUMMARY_FILE" >> "$GITHUB_STEP_SUMMARY"
exit "$status"
