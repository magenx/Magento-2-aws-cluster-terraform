# ECS cluster, EC2 fleets, services and one-off tasks: Varnish behind the ALB, nginx and php-fpm, Magento cron and the
# Magento CLI, from the images of the docker configuration repository.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//compute"
}

locals {
  config = include.root.locals.config
  ecs    = local.config.ecs
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    kms_key_arn             = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
    alert_topic_arns        = { devops = "arn:aws:sns:us-east-1:000000000000:mock-devops" }
    smtp_secret_arn         = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock/ses-smtp-AbCdEf"
    ecs_task_role_arns      = { varnish = "arn:aws:iam::000000000000:role/mock-varnish-task", backend = "arn:aws:iam::000000000000:role/mock-backend-task" }
    ecs_execution_role_arns = { varnish = "arn:aws:iam::000000000000:role/mock-varnish-execution", backend = "arn:aws:iam::000000000000:role/mock-backend-execution" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    private_subnet_ids        = ["subnet-00000000000000001", "subnet-00000000000000002"]
    primary_private_subnet_id = "subnet-00000000000000001"
    security_group_ids        = { varnish = "sg-00000000000000001", backend = "sg-00000000000000002", ecs_instances = "sg-00000000000000003" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "registry" {
  config_path = "../registry"

  mock_outputs = {
    repository_urls = {
      for name in ["php", "nginx", "varnish", "cron", "magento"] : name => "000000000000.dkr.ecr.us-east-1.amazonaws.com/mock/${name}"
    }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "storage" {
  config_path = "../storage"

  mock_outputs = {
    bucket_names      = { media = "mock-media" }
    efs_id            = "fs-00000000"
    efs_access_points = { shared = { id = "fsap-00000000000000001", read_only = false } }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "data" {
  config_path = "../data"

  mock_outputs = {
    container_environment = { MARIADB_HOST = "mock.cluster-x.us-east-1.rds.amazonaws.com" }
    container_secrets     = { MARIADB_PASSWORD = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock/database-AbCdEf:password::" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "edge" {
  config_path = "../edge"

  mock_outputs = {
    target_group_arn = "arn:aws:elasticloadbalancing:us-east-1:000000000000:targetgroup/mock-varnish/0123456789abcdef"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  cluster = {
    for key in ["container_insights", "cpu_architecture", "target_capacity", "minimum_scaling_step_size", "maximum_scaling_step_size", "log_retention_days"] :
    key => local.ecs[key] if contains(keys(local.ecs), key)
  }
  asg             = try(local.config.asg, {})
  fleets          = local.ecs.fleet
  services        = local.ecs.service
  tasks           = try(local.ecs.task, {})
  alarms          = try(local.ecs.alarms, {})
  app_root        = try(local.config.magento.root_path, "/opt/${local.config.brand}/magento")
  app_environment = try(local.config.magento.environment, {})
  brand           = local.config.brand
  domain          = local.config.domain

  kms_key_arn     = dependency.foundation.outputs.kms_key_arn
  alarm_topic_arn = dependency.foundation.outputs.alert_topic_arns["devops"]
  smtp_secret_arn = dependency.foundation.outputs.smtp_secret_arn
  roles = {
    task      = dependency.foundation.outputs.ecs_task_role_arns
    execution = dependency.foundation.outputs.ecs_execution_role_arns
  }
  network = {
    private_subnet_ids        = dependency.network.outputs.private_subnet_ids
    primary_private_subnet_id = dependency.network.outputs.primary_private_subnet_id
    security_group_ids        = dependency.network.outputs.security_group_ids
  }
  repository_urls = dependency.registry.outputs.repository_urls
  efs = {
    id            = dependency.storage.outputs.efs_id
    access_points = dependency.storage.outputs.efs_access_points
  }
  media_bucket          = dependency.storage.outputs.bucket_names["media"]
  target_group_arn      = dependency.edge.outputs.target_group_arn
  container_environment = dependency.data.outputs.container_environment
  container_secrets     = dependency.data.outputs.container_secrets
}
