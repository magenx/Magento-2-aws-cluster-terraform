#!/usr/bin/env bash
# Installs the tools pinned in .tool-versions (Terragrunt, Trivy, TFLint) for linux_amd64 into a directory and adds
# it to the GitHub Actions PATH. Each download is checked against the SHA-256 checksum file of the same release.
# OpenTofu comes from the opentofu/setup-opentofu action (.github/actions/setup-tools).
#
# Usage: scripts/ci/install-tools.sh [tool...]   (default: every tool below)
#   TOOLS_DIR  install directory (default: $RUNNER_TEMP/tools, or ~/.local/bin outside Actions)
set -Eeuo pipefail

cd "$(git rev-parse --show-toplevel)"

TOOLS_DIR=${TOOLS_DIR:-${RUNNER_TEMP:+$RUNNER_TEMP/tools}}
TOOLS_DIR=${TOOLS_DIR:-$HOME/.local/bin}
mkdir -p "$TOOLS_DIR"

version() {
  local found
  found=$(awk -v tool="$1" '$1 == tool { print $2 }' .tool-versions)
  [[ -n "$found" ]] || { echo "::error::$1 is not pinned in .tool-versions" >&2; exit 1; }
  echo "$found"
}

work=$(mktemp -d)
trap 'rm -rf -- "${work:?}"' EXIT

# fetch <url> <checksum file url>: downloads the file and checks it against its line in the checksum file.
fetch() {
  local url=$1 sums_url=$2 file
  file=$(basename "$url")
  curl -fsSL --retry 3 -o "$work/$file" "$url"
  curl -fsSL --retry 3 -o "$work/SUMS" "$sums_url"
  (cd "$work" && grep -E "[[:space:]]\*?${file}\$" SUMS | sha256sum -c --strict -) >/dev/null
  echo "$work/$file"
}

install_terragrunt() {
  local v binary
  v=$(version terragrunt)
  binary=$(fetch "https://github.com/gruntwork-io/terragrunt/releases/download/v$v/terragrunt_linux_amd64" \
    "https://github.com/gruntwork-io/terragrunt/releases/download/v$v/SHA256SUMS")
  install -m 0755 "$binary" "$TOOLS_DIR/terragrunt"
}

install_trivy() {
  local v archive
  v=$(version trivy)
  archive=$(fetch "https://github.com/aquasecurity/trivy/releases/download/v$v/trivy_${v}_Linux-64bit.tar.gz" \
    "https://github.com/aquasecurity/trivy/releases/download/v$v/trivy_${v}_checksums.txt")
  tar -xzf "$archive" -C "$work" trivy
  install -m 0755 "$work/trivy" "$TOOLS_DIR/trivy"
}

install_tflint() {
  local v archive
  v=$(version tflint)
  archive=$(fetch "https://github.com/terraform-linters/tflint/releases/download/v$v/tflint_linux_amd64.zip" \
    "https://github.com/terraform-linters/tflint/releases/download/v$v/checksums.txt")
  unzip -q -o "$archive" tflint -d "$work"
  install -m 0755 "$work/tflint" "$TOOLS_DIR/tflint"
}

tools=("$@")
((${#tools[@]})) || tools=(terragrunt trivy tflint)

for tool in "${tools[@]}"; do
  case "$tool" in
    terragrunt) install_terragrunt ;;
    trivy) install_trivy ;;
    tflint) install_tflint ;;
    *) echo "::error::unknown tool: $tool" >&2; exit 1 ;;
  esac
  echo "installed $tool"
done

[[ -n "${GITHUB_PATH:-}" ]] && echo "$TOOLS_DIR" >> "$GITHUB_PATH"
exit 0
