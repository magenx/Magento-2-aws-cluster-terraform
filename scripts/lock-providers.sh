#!/usr/bin/env bash
# Writes .terraform.lock.hcl for the root module and for every module under
# modules/, with provider hashes for each platform that runs OpenTofu here.
# Commit the lock files. Run again after changing a provider version.
#
# Usage: scripts/lock-providers.sh [directory...]
#   TOFU            OpenTofu binary (default: tofu)
#   LOCK_PLATFORMS  space-separated platforms (default below)
set -Eeuo pipefail

TOFU=${TOFU:-tofu}
read -r -a platforms <<< "${LOCK_PLATFORMS:-linux_amd64 linux_arm64 darwin_arm64}"

cd "$(git rev-parse --show-toplevel)"

if (($#)); then
  dirs=("$@")
else
  dirs=(.)
  for dir in modules/*/; do
    dir="${dir%/}"
    [[ "$(basename "$dir")" == _* ]] && continue # shared snippets, not modules
    dirs+=("$dir")
  done
fi

args=()
for platform in "${platforms[@]}"; do
  args+=("-platform=$platform")
done

for dir in "${dirs[@]}"; do
  compgen -G "$dir/*.tf" > /dev/null || continue
  echo "== $dir"
  "$TOFU" -chdir="$dir" init -backend=false -input=false > /dev/null
  "$TOFU" -chdir="$dir" providers lock "${args[@]}"
done
