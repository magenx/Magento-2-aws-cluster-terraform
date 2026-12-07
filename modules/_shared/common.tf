/////////////////////////////////////////////////////[ SHARED BY ENVIRONMENT MODULES ]///////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Inputs and names every environment module uses. Each modules/<unit> links to this file:
#   ln -s ../_shared/common.tf modules/<unit>/common.tf
# live/root.hcl sets both variables from the environment's config.yaml and directory.
# Each unit passes its own config.yaml sections as typed variables (units/<unit>/terragrunt.hcl).
# The providers come from live/root.hcl, not from here.
# # ---------------------------------------------------------------------------------------------------------------------#
variable "project" {
  description = "Project name: <brand>-<codename> from config.yaml."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", var.project))
    error_message = "project must be 3 to 20 lowercase letters, digits or hyphens."
  }
}

variable "environment" {
  description = "Environment name: the directory that holds config.yaml (developer, staging, production)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,10}$", var.environment))
    error_message = "environment must be 2 to 11 lowercase letters, digits or hyphens, starting with a letter."
  }

  # Load balancer and target group names allow 32 characters: <name_prefix>-varnish must fit.
  validation {
    condition     = length("${var.project}-${var.environment}") <= 24
    error_message = "<project>-<environment> must be 24 characters or fewer. Shorten brand, codename or the environment directory."
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  # developer and staging share an account: every name that must be unique in an
  # account or a region starts with name_prefix.
  name_prefix = "${var.project}-${var.environment}"

  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  # SSM parameters and Secrets Manager secrets of this environment live under this path.
  parameter_path = "/${local.name_prefix}"
}
