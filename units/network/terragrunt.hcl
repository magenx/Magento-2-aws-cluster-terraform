# VPC, subnets, NAT instances, VPC flow logs and every security group of the environment.
# Needs foundation for the KMS key of the flow logs log group.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//network"
}

locals {
  config = include.root.locals.config
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    kms_key_arn = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  vpc           = local.config.vpc
  nat_gateway   = try(local.config.nat_gateway, {})
  flow_logs     = try(local.config.flow_logs, {})
  database_port = try(local.config.database.port, 3306)

  kms_key_arn = dependency.foundation.outputs.kms_key_arn
}
