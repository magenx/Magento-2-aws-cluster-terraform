////////////////////////////////////////////////////////[ ECS SERVICES ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Task definitions and services.
# - Every container gets PROJECT and ENVIRONMENT (R5: the old Varnish task read a PROJECT parameter nobody created).
# - Backend containers get the data unit's hosts and secrets, and the SMTP credentials, for the services that
#   exist (R6), and mount the EFS access points over TLS with the task role (R4).
# - A backend service with a command (cron) runs Magento cron, which also starts the queue consumers (R18).
# - Limits are set on the task only, so the Service Connect proxy shares them with the container.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  service_subnets = var.asg.multi_az ? var.network.private_subnet_ids : [var.network.primary_private_subnet_id]

  smtp_secrets = var.smtp_secret_arn == null ? {} : {
    SMTP_HOST     = "${var.smtp_secret_arn}:host::"
    SMTP_PORT     = "${var.smtp_secret_arn}:port::"
    SMTP_USER     = "${var.smtp_secret_arn}:username::"
    SMTP_PASSWORD = "${var.smtp_secret_arn}:password::"
  }

  services = {
    for name, service in var.services : name => merge(service, {
      web         = service.command == null
      backend     = service.kind == "backend"
      environment = merge({ PROJECT = local.name_prefix, ENVIRONMENT = var.environment }, service.kind == "backend" ? var.container_environment : {}, service.environment)
      secrets     = service.kind == "backend" ? merge(var.container_secrets, local.smtp_secrets) : {}
    })
  }
}

resource "aws_cloudwatch_log_group" "service" {
  for_each          = var.services
  name              = "/aws/ecs/${local.name_prefix}/${each.key}"
  retention_in_days = var.cluster.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_ecs_task_definition" "this" {
  for_each                 = local.services
  family                   = "${local.name_prefix}-${each.key}"
  requires_compatibilities = ["EC2"]
  network_mode             = "awsvpc"
  cpu                      = each.value.cpu
  memory                   = each.value.memory
  task_role_arn            = var.roles.task[each.value.kind]
  execution_role_arn       = var.roles.execution[each.value.kind]

  runtime_platform {
    cpu_architecture        = var.cluster.cpu_architecture
    operating_system_family = "LINUX"
  }

  dynamic "volume" {
    for_each = each.value.backend ? var.efs.access_points : {}
    content {
      name = volume.key
      efs_volume_configuration {
        file_system_id     = var.efs.id
        transit_encryption = "ENABLED"
        authorization_config {
          access_point_id = volume.value.id
          iam             = "ENABLED"
        }
      }
    }
  }

  container_definitions = jsonencode([merge(
    {
      name                   = each.key
      image                  = "${var.repository_urls[each.value.kind]}:${each.value.image_tag}"
      essential              = true
      readonlyRootFilesystem = each.value.readonly_root_filesystem
      portMappings           = each.value.web ? [{ name = each.key, containerPort = each.value.port, protocol = "tcp" }] : []
      environment            = [for name in sort(keys(each.value.environment)) : { name = name, value = each.value.environment[name] }]
      secrets                = [for name in sort(keys(each.value.secrets)) : { name = name, valueFrom = each.value.secrets[name] }]
      mountPoints = [for name in sort(keys(each.value.backend ? var.efs.access_points : {})) : {
        sourceVolume  = name
        containerPath = "${var.app_root}/${name}"
        readOnly      = var.efs.access_points[name].read_only
      }]
      linuxParameters = {
        initProcessEnabled = true
        tmpfs = [for path in sort(keys(each.value.tmpfs)) : {
          containerPath = path
          size          = each.value.tmpfs[path].size
          mountOptions  = each.value.tmpfs[path].mount_options
        }]
      }
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.service[each.key].name
          awslogs-region        = local.region
          awslogs-stream-prefix = each.key
        }
      }
    },
    each.value.command == null ? {} : { command = each.value.command },
    each.value.backend && var.working_directory != null ? { workingDirectory = var.working_directory } : {},
  )])
}

resource "aws_ecs_service" "this" {
  for_each                = local.services
  name                    = each.key
  cluster                 = aws_ecs_cluster.this.arn
  task_definition         = aws_ecs_task_definition.this[each.key].arn
  desired_count           = each.value.desired_count
  enable_execute_command  = true
  enable_ecs_managed_tags = true
  propagate_tags          = "SERVICE"

  # A command service such as cron never runs twice at once; the others start the new task before stopping the old.
  deployment_minimum_healthy_percent = each.value.web ? 100 : 0
  deployment_maximum_percent         = each.value.web ? 200 : 100
  health_check_grace_period_seconds  = each.value.kind == "varnish" ? 60 : null

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.this[each.value.kind].name
    weight            = 1
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = local.service_subnets
    security_groups  = [var.network.security_group_ids[each.value.kind]]
    assign_public_ip = false
  }

  dynamic "load_balancer" {
    for_each = each.value.kind == "varnish" ? [1] : []
    content {
      target_group_arn = var.target_group_arn
      container_name   = each.key
      container_port   = each.value.port
    }
  }

  # Varnish is a client; the backend web service is "backend:<port>" for every client in the namespace.
  dynamic "service_connect_configuration" {
    for_each = each.value.web ? [1] : []
    content {
      enabled   = true
      namespace = aws_service_discovery_http_namespace.this.arn

      dynamic "service" {
        for_each = each.value.backend ? [1] : []
        content {
          port_name      = each.key
          discovery_name = "backend"
          client_alias {
            dns_name = "backend"
            port     = each.value.port
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [desired_count]
  }

  depends_on = [aws_ecs_cluster_capacity_providers.this]
}

# # ---------------------------------------------------------------------------------------------------------------------#
# Task count follows CPU between min_count and max_count; the capacity providers add instances as needed.
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_appautoscaling_target" "service" {
  for_each           = { for name, service in local.services : name => service if service.max_count > service.min_count }
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${aws_ecs_cluster.this.name}/${aws_ecs_service.this[each.key].name}"
  min_capacity       = each.value.min_count
  max_capacity       = each.value.max_count
}

resource "aws_appautoscaling_policy" "service_cpu" {
  for_each           = aws_appautoscaling_target.service
  name               = "${local.name_prefix}-${each.key}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = each.value.service_namespace
  scalable_dimension = each.value.scalable_dimension
  resource_id        = each.value.resource_id

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = local.services[each.key].cpu_target
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
  }
}
