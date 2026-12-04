#!/usr/bin/env bash
# Prints live/<account>/<environment> for an environment name, or exits 3 when no account holds it yet.
# Usage: scripts/ci/environment-dir.sh <environment>
set -Eeuo pipefail

environment=${1:?usage: environment-dir.sh <environment>}
[[ "$environment" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "::error::bad environment name: $environment" >&2; exit 1; }

cd "$(git rev-parse --show-toplevel)"

shopt -s nullglob
dirs=(live/*/"$environment"/terragrunt.stack.hcl)
case ${#dirs[@]} in
  0) exit 3 ;;
  1) dirname "${dirs[0]}" ;;
  *) echo "::error::$environment exists in more than one account: ${dirs[*]}" >&2; exit 1 ;;
esac
