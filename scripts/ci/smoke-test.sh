#!/usr/bin/env bash
# Smoke test after an apply, run in the same job (the stack is already generated):
#   - every ECS service of the environment reaches a steady state (fails the job otherwise);
#   - the site answers through CloudFront for the environment's domain; a 5xx or no answer is a warning only,
#     because the site has no release until the first upload to the releases bucket.
# Usage: scripts/ci/smoke-test.sh <environment>
set -Eeuo pipefail

environment=${1:?usage: smoke-test.sh <environment>}
cd "$(git rev-parse --show-toplevel)"
environment_dir=$(scripts/ci/environment-dir.sh "$environment")

export TG_NON_INTERACTIVE=true TG_NO_COLOR=true

unit_output() {
  (cd "$environment_dir/.terragrunt-stack/$1" && terragrunt run -- output -json) 2>/dev/null
}

compute=$(unit_output compute)
cluster=$(jq -er .cluster_name.value <<< "$compute")
mapfile -t services < <(jq -er '.service_names.value[]' <<< "$compute")

echo "Waiting for ${services[*]} in $cluster to be stable"
aws ecs wait services-stable --cluster "$cluster" --services "${services[@]}"
echo "ECS services stable"

distribution=$(unit_output edge | jq -er .distribution_domain_name.value)
domain=$(yq -r .domain "$environment_dir/config.yaml")
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 \
  --connect-to "$domain:443:$distribution:443" "https://$domain/" || true)
echo "https://$domain/ through $distribution: HTTP $code"
if [[ ! "$code" =~ ^[234][0-9][0-9]$ ]]; then
  echo "::warning::https://$domain/ answered HTTP $code through CloudFront (expected before the first release)"
fi
{
  echo "### smoke test: $environment"
  echo
  echo "- ECS services stable: ${services[*]}"
  echo "- https://$domain/ through CloudFront: HTTP $code"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
