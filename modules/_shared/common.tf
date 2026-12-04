/////////////////////////////////////////////////////[ SHARED BY ENVIRONMENT MODULES ]///////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Inputs and locals every environment module uses. Each modules/<unit> links to this file:
#   ln -s ../_shared/common.tf modules/<unit>/common.tf
# Terragrunt sets both variables (live/root.hcl). Module tests set them directly.
# The providers come from live/root.hcl, not from here.
# # ---------------------------------------------------------------------------------------------------------------------#
variable "config_file" {
  description = "Absolute path of the environment's config.yaml."
  type        = string

  validation {
    condition     = fileexists(var.config_file)
    error_message = "config_file must point at an existing config.yaml."
  }
}

variable "environment" {
  description = "Environment name: the directory that holds config.yaml (developer, staging, production)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.environment))
    error_message = "environment must be 2 to 16 lowercase letters, digits or hyphens, starting with a letter."
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  env         = yamldecode(file(var.config_file))
  environment = var.environment

  # developer and staging share an account: names that must be unique in an
  # account start with name_prefix, which includes the environment.
  project     = lower("${local.env.brand}-${local.env.codename}")
  name_prefix = "${local.project}-${local.environment}"

  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region
}
