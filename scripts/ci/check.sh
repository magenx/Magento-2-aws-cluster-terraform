#!/usr/bin/env bash
# Checks that need no AWS credentials, the same locally and in CI:
#   fmt     tofu fmt and terragrunt hcl fmt
#   lint    TFLint per module (.tflint.hcl)
#   test    tofu test per module, with mocked providers
#   trivy   Trivy configuration scan, HIGH and CRITICAL fail
#   shell   ShellCheck for scripts/
# Usage: scripts/ci/check.sh [fmt|lint|test|trivy|shell...]   (default: all)
set -Eeuo pipefail

root=$(git rev-parse --show-toplevel)
cd "$root"

modules=()
for dir in modules/*/; do
  dir=${dir%/}
  [[ "$(basename "$dir")" == _* ]] && continue # shared snippets, not modules
  modules+=("$dir")
done

export TF_IN_AUTOMATION=true
export TF_PLUGIN_CACHE_DIR=${TF_PLUGIN_CACHE_DIR:-${RUNNER_TEMP:-/tmp}/plugin-cache}
mkdir -p "$TF_PLUGIN_CACHE_DIR"

failed=()

check_fmt() {
  tofu fmt -check -diff -recursive modules
  terragrunt hcl fmt --check
}

check_lint() {
  tflint --init --config "$root/.tflint.hcl"
  local module
  for module in "${modules[@]}"; do
    echo "tflint $module"
    tflint --chdir "$module" --config "$root/.tflint.hcl" --format compact
  done
}

check_test() {
  local module
  for module in "${modules[@]}"; do
    echo "::group::tofu test $module"
    tofu -chdir="$module" init -backend=false -input=false -no-color >/dev/null
    tofu -chdir="$module" validate -no-color
    tofu -chdir="$module" test -no-color
    echo "::endgroup::"
  done
}

check_trivy() {
  trivy config --quiet --exit-code 1 --severity HIGH,CRITICAL --misconfig-scanners terraform \
    --skip-dirs '**/.terraform' --skip-dirs '**/.terragrunt-cache' --skip-dirs '**/.terragrunt-stack' \
    modules
}

check_shell() {
  shellcheck scripts/*.sh scripts/ci/*.sh
}

checks=("$@")
((${#checks[@]})) || checks=(fmt lint test trivy shell)

for check in "${checks[@]}"; do
  case "$check" in
    fmt | lint | test | trivy | shell) ;;
    *) echo "::error::unknown check: $check" >&2; exit 1 ;;
  esac
  echo "== $check"
  "check_$check" || failed+=("$check")
done

if ((${#failed[@]})); then
  echo "::error::failed checks: ${failed[*]}"
  exit 1
fi
