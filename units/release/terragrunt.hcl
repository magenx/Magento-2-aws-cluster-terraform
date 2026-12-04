# Release deployment: releases bucket upload, EventBridge, CodeBuild, EFS, setup:upgrade task, backend redeploy.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//release"
}

locals {
  config = include.root.locals.config
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    kms_key_arn         = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
    alert_topic_arns    = { devops = "arn:aws:sns:us-east-1:000000000000:mock-devops" }
    codebuild_role_arn  = "arn:aws:iam::000000000000:role/mock-codebuild"
    codebuild_role_name = "mock-codebuild"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    vpc_id             = "vpc-00000000000000000"
    private_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"]
    security_group_ids = { codebuild = "sg-00000000000000001" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "storage" {
  config_path = "../storage"

  mock_outputs = {
    bucket_names = { releases = "mock-releases" }
    bucket_arns  = { releases = "arn:aws:s3:::mock-releases" }
    efs_id       = "fs-00000000"
    efs_arn      = "arn:aws:elasticfilesystem:us-east-1:000000000000:file-system/fs-00000000"
    efs_access_points = {
      public   = { id = "fsap-00000000000000001", read_only = true }
      releases = { id = "fsap-00000000000000002", read_only = true }
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "compute" {
  config_path = "../compute"

  mock_outputs = {
    cluster_name = "mock"
    one_off_tasks = {
      magento = {
        family             = "mock-magento"
        capacity_provider  = "mock-backend"
        subnet_ids         = ["subnet-00000000000000001"]
        security_group_id  = "sg-00000000000000001"
        task_role_arn      = "arn:aws:iam::000000000000:role/mock-backend-task"
        execution_role_arn = "arn:aws:iam::000000000000:role/mock-backend-execution"
      }
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  release           = try(local.config.release, {})
  app_root          = try(local.config.magento.root_path, "/opt/${local.config.brand}/magento")
  redeploy_services = [for name, service in local.config.ecs.service : name if service.kind == "backend"]

  kms_key_arn     = dependency.foundation.outputs.kms_key_arn
  alarm_topic_arn = dependency.foundation.outputs.alert_topic_arns["devops"]
  codebuild_role = {
    name = dependency.foundation.outputs.codebuild_role_name
    arn  = dependency.foundation.outputs.codebuild_role_arn
  }
  network = {
    vpc_id                      = dependency.network.outputs.vpc_id
    private_subnet_ids          = dependency.network.outputs.private_subnet_ids
    codebuild_security_group_id = dependency.network.outputs.security_group_ids["codebuild"]
  }
  releases_bucket = {
    name = dependency.storage.outputs.bucket_names["releases"]
    arn  = dependency.storage.outputs.bucket_arns["releases"]
  }
  efs = {
    id            = dependency.storage.outputs.efs_id
    arn           = dependency.storage.outputs.efs_arn
    access_points = dependency.storage.outputs.efs_access_points
  }
  cluster_name  = dependency.compute.outputs.cluster_name
  one_off_tasks = dependency.compute.outputs.one_off_tasks
}
