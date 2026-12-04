# Database, Valkey, OpenSearch and RabbitMQ, with their secrets and alarms.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//data"
}

locals {
  config = include.root.locals.config
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    kms_key_arn      = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
    alert_topic_arns = { devops = "arn:aws:sns:us-east-1:000000000000:mock-devops" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    private_subnet_ids         = ["subnet-00000000000000001", "subnet-00000000000000002"]
    primary_private_subnet_id  = "subnet-00000000000000001"
    primary_az                 = "us-east-1a"
    database_subnet_group_name = "mock-database"
    security_group_ids = {
      database = "sg-00000000000000001"
      cache    = "sg-00000000000000002"
      search   = "sg-00000000000000003"
      mq       = "sg-00000000000000004"
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  database = local.config.database
  cache    = try(local.config.cache, { create = false })
  search   = try(local.config.search, { create = false })
  mq       = try(local.config.mq, { create = false })

  kms_key_arn     = dependency.foundation.outputs.kms_key_arn
  alarm_topic_arn = dependency.foundation.outputs.alert_topic_arns["devops"]
  network = {
    private_subnet_ids         = dependency.network.outputs.private_subnet_ids
    primary_private_subnet_id  = dependency.network.outputs.primary_private_subnet_id
    primary_az                 = dependency.network.outputs.primary_az
    database_subnet_group_name = dependency.network.outputs.database_subnet_group_name
    security_group_ids         = dependency.network.outputs.security_group_ids
  }
}
