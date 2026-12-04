# Included by every unit in live/ as "root":
#   - backend: S3 in the unit's own account, with a native lock file;
#     a local file while an account is bootstrapped (ACCOUNT_BOOTSTRAP=true);
#   - state and plan encryption with the account's KMS key (environment units);
#   - AWS providers that refuse every account except the unit's own;
#   - the project and environment inputs (environment units). Each unit passes
#     its own sections of config.yaml from include.root.locals.config.
#
# Unit layout:
#   live/<account>/account/                       the account unit (modules/account)
#   live/<account>/<environment>/config.yaml      environment settings
#   live/<account>/<environment>/.../<unit>/      environment units, generated from terragrunt.stack.hcl

terraform_binary              = "tofu"
terragrunt_version_constraint = ">= 1.2.4, < 2.0.0"

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  account = read_terragrunt_config(find_in_parent_folders("account.hcl")).locals

  # Fails here, before any AWS call, while live/common.hcl still holds the placeholder.
  region     = regex("^[a-z]{2}(?:-[a-z]+)+-[0-9]+$", local.common.region)
  name       = local.common.name
  account_id = local.account.account_id

  unit         = basename(get_terragrunt_dir())
  config_file  = find_in_parent_folders("config.yaml", "")
  account_unit = local.config_file == ""
  environment  = local.account_unit ? "account" : basename(dirname(local.config_file))

  # The environment's config.yaml; empty for the account unit. A conditional
  # returns only the errors of the branch it takes, so file("") is never reported.
  config  = yamldecode(local.account_unit ? "{}" : file(local.config_file))
  project = local.account_unit ? local.name : lower("${local.config.brand}-${local.config.codename}")

  # Bootstrap only: the account unit creates the state bucket and key, so its first
  # apply keeps the state in a local file (see live/README.md).
  bootstrap = local.account_unit && get_env("ACCOUNT_BOOTSTRAP", "false") == "true"

  # Names fixed by modules/account.
  state_bucket        = "${local.name}-tfstate-${local.account_id}"
  state_kms_alias_arn = "arn:aws:kms:${local.region}:${local.account_id}:alias/${local.name}-tfstate"
  state_key           = local.account_unit ? "account/tofu.tfstate" : "${local.environment}/${local.unit}/tofu.tfstate"

  default_tags = {
    ManagedBy   = "OpenTofu"
    Repository  = local.common.github_repository
    Project     = local.project
    Environment = local.environment
    Unit        = local.unit
  }

  backend_local = <<-EOF
    terraform {
      backend "local" {
        path = "${get_terragrunt_dir()}/bootstrap.tfstate"
      }
    }
  EOF

  # The state objects are encrypted at rest with the state key (SSE-KMS). The
  # environment units also encrypt the state and plan files themselves
  # (OpenTofu state encryption), so the S3 object holds no readable secret. The
  # account unit cannot: it manages the key. Its state holds no secrets.
  backend_s3 = <<-EOF
    terraform {
      backend "s3" {
        bucket       = "${local.state_bucket}"
        key          = "${local.state_key}"
        region       = "${local.region}"
        encrypt      = true
        kms_key_id   = "${local.state_kms_alias_arn}"
        use_lockfile = true
      }
    %{~if !local.account_unit}

      encryption {
        key_provider "aws_kms" "state" {
          kms_key_id = "${local.state_kms_alias_arn}"
          region     = "${local.region}"
          key_spec   = "AES_256"
        }
        method "aes_gcm" "state" {
          keys = key_provider.aws_kms.state
        }
        state {
          method   = method.aes_gcm.state
          enforced = true
        }
        plan {
          method   = method.aes_gcm.state
          enforced = true
        }
      }
    %{~endif}
    }
  EOF
}

generate "backend" {
  path      = "backend.tf"
  if_exists = "overwrite_terragrunt"
  contents  = local.bootstrap ? local.backend_local : local.backend_s3
}

# allowed_account_ids: a plan or apply that runs with another account's
# credentials fails before it reads or changes anything.
generate "providers" {
  path      = "providers.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-EOF
    provider "aws" {
      region              = "${local.region}"
      allowed_account_ids = ["${local.account_id}"]
      default_tags {
        tags = ${jsonencode(local.default_tags)}
      }
    }
    %{~if !local.account_unit}

    # CloudFront certificates and WAF web ACLs live in us-east-1.
    provider "aws" {
      alias               = "us-east-1"
      region              = "us-east-1"
      allowed_account_ids = ["${local.account_id}"]
      default_tags {
        tags = ${jsonencode(local.default_tags)}
      }
    }
    %{~endif}
  EOF
}

inputs = local.account_unit ? {} : {
  project     = local.project
  environment = local.environment
}
