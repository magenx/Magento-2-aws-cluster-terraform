# S3 buckets and EFS, with access for the roles from foundation.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//storage"
}

locals {
  config = include.root.locals.config
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    kms_key_arn              = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
    ecs_task_role_arns       = { backend = "arn:aws:iam::000000000000:role/mock-backend-task" }
    ecs_task_role_names      = { backend = "mock-backend-task" }
    codebuild_role_arn       = "arn:aws:iam::000000000000:role/mock-codebuild"
    codebuild_role_name      = "mock-codebuild"
    ssm_automation_role_name = "mock-ssm-automation"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    private_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"]
    security_group_ids = { efs = "sg-00000000000000001" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  buckets           = local.config.s3.bucket
  efs_access_points = try(local.config.efs, {})

  kms_key_arn = dependency.foundation.outputs.kms_key_arn
  backend_task_role = {
    name = dependency.foundation.outputs.ecs_task_role_names["backend"]
    arn  = dependency.foundation.outputs.ecs_task_role_arns["backend"]
  }
  codebuild_role = {
    name = dependency.foundation.outputs.codebuild_role_name
    arn  = dependency.foundation.outputs.codebuild_role_arn
  }
  ssm_automation_role_name = dependency.foundation.outputs.ssm_automation_role_name
  private_subnet_ids       = dependency.network.outputs.private_subnet_ids
  efs_security_group_id    = dependency.network.outputs.security_group_ids["efs"]
}
