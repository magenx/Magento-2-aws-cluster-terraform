# TFLint for every module under modules/ (scripts/ci/lint.sh). The AWS ruleset checks values the provider
# accepts but AWS rejects, such as instance types and engine names.
config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

# modules/_shared/common.tf gives every module the same locals and variables; not every module uses all of them.
rule "terraform_unused_declarations" {
  enabled = false
}
