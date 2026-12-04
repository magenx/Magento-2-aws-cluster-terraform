# VPC, subnets, NAT instances and every security group of the environment. No dependencies.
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

inputs = {
  vpc           = local.config.vpc
  nat_gateway   = try(local.config.nat_gateway, {})
  database_port = try(local.config.rds.create, false) ? try(local.config.rds.port, 3306) : 3306
}
