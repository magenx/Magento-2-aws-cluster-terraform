//////////////////////////////////////////////////////////[ ECS CLUSTER ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# One cluster per environment with one capacity provider per fleet, and a Service Connect namespace so that Varnish
# reaches the backend by name (R1: the old Varnish service had Service Connect off, so "backend" never resolved).
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_service_discovery_http_namespace" "this" {
  name        = local.name_prefix
  description = "${local.name_prefix}: Service Connect"
}

resource "aws_ecs_cluster" "this" {
  name = local.name_prefix

  setting {
    name  = "containerInsights"
    value = var.cluster.container_insights
  }

  configuration {
    execute_command_configuration {
      kms_key_id = var.kms_key_arn
      logging    = "DEFAULT"
    }
  }

  service_connect_defaults {
    namespace = aws_service_discovery_http_namespace.this.arn
  }
}

resource "aws_ecs_capacity_provider" "this" {
  for_each = var.fleets
  name     = "${local.name_prefix}-${each.key}"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.this[each.key].arn
    managed_termination_protection = "ENABLED"
    managed_draining               = "ENABLED"

    managed_scaling {
      status                    = "ENABLED"
      target_capacity           = var.cluster.target_capacity
      minimum_scaling_step_size = var.cluster.minimum_scaling_step_size
      maximum_scaling_step_size = var.cluster.maximum_scaling_step_size
      instance_warmup_period    = var.asg.instance_warmup
    }
  }
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = [for provider in aws_ecs_capacity_provider.this : provider.name]
}
