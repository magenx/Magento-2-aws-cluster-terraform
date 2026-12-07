////////////////////////////////////////////////////////[ ECS SERVICES ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Task definitions, for the services and for the tasks run on demand (the Magento CLI).
# - Every container gets PROJECT, ENVIRONMENT, BRAND and DOMAIN (R5: the old Varnish task read a PROJECT parameter
#   nobody created). The images read BRAND and DOMAIN; Varnish sends DOMAIN as the backend host header.
# - app containers (php, cron, magento) get the data unit's hosts and secrets, the Magento keys and the SMTP
#   credentials, for the services that exist (R6), plus Magento remote storage on the media bucket: product and
#   CMS media live in S3 and CloudFront serves them under /media/, so no container shares a media volume.
# - mount_efs containers mount the EFS access points over TLS with the task role (R4) under app_root, the
#   MAGENTO_ROOT_PATH of the images, and work in the current release.
# - Limits are set on the task only, so the containers and the Service Connect proxy share them.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  service_subnets = var.asg.multi_az ? var.network.private_subnet_ids : [var.network.primary_private_subnet_id]
  current_symlink = "public/current"

  smtp_secrets = var.smtp_secret_arn == null ? {} : {
    SMTP_HOST     = "${var.smtp_secret_arn}:host::"
    SMTP_PORT     = "${var.smtp_secret_arn}:port::"
    SMTP_USER     = "${var.smtp_secret_arn}:username::"
    SMTP_PASSWORD = "${var.smtp_secret_arn}:password::"
  }

  base_environment = {
    PROJECT     = local.name_prefix
    ENVIRONMENT = var.environment
    BRAND       = var.brand
    DOMAIN      = var.domain
  }

  path_environment = {
    MAGENTO_ROOT_PATH = var.app_root
    CURRENT_SYMLINK   = local.current_symlink
  }

  app_environment = merge(var.container_environment, {
    REMOTE_STORAGE_DRIVER = "aws-s3"
    REMOTE_STORAGE_BUCKET = var.media_bucket
    REMOTE_STORAGE_REGION = local.region
  }, var.app_environment)

  # Services and tasks share the task definition code; tasks have no service, so no counts and no endpoints.
  definitions = merge(
    { for name, service in var.services : name => merge(service, { service = true }) },
    { for name, task in var.tasks : name => merge(task, {
      service         = false
      desired_count   = 0
      min_count       = 0
      max_count       = 0
      cpu_target      = 0
      load_balancer   = null
      service_connect = null
    }) },
  )

  # A web service takes traffic (ALB or Service Connect): the new task starts before the old one stops.
  # The others, such as cron, never run twice at once.
  services = {
    for name, service in var.services : name => merge(service, {
      web = service.load_balancer != null || service.service_connect != null
    })
  }

  containers = {
    for name, definition in local.definitions : name => {
      for container_name, container in definition.containers : container_name => merge(container, {
        environment = merge(
          local.base_environment,
          container.app || container.mount_efs ? local.path_environment : {},
          container.app ? local.app_environment : {},
          container.environment,
        )
        secrets = container.app ? merge(var.container_secrets, local.smtp_secrets) : {}
      })
    }
  }
}

resource "aws_cloudwatch_log_group" "service" {
  for_each          = local.definitions
  name              = "/aws/ecs/${local.name_prefix}/${each.key}"
  retention_in_days = var.cluster.log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_ecs_task_definition" "this" {
  for_each                 = local.definitions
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
    for_each = anytrue([for container in values(each.value.containers) : container.mount_efs]) ? var.efs.access_points : {}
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

  container_definitions = jsonencode([
    for name in sort(keys(local.containers[each.key])) : merge(
      {
        name                   = name
        image                  = "${var.repository_urls[local.containers[each.key][name].image]}:${local.containers[each.key][name].image_tag}"
        essential              = local.containers[each.key][name].essential
        readonlyRootFilesystem = local.containers[each.key][name].readonly_root_filesystem
        portMappings = local.containers[each.key][name].port == null ? [] : [{
          name          = name
          containerPort = local.containers[each.key][name].port
          protocol      = "tcp"
        }]
        environment = [for key in sort(keys(local.containers[each.key][name].environment)) : { name = key, value = local.containers[each.key][name].environment[key] }]
        secrets     = [for key in sort(keys(local.containers[each.key][name].secrets)) : { name = key, valueFrom = local.containers[each.key][name].secrets[key] }]
        mountPoints = [for volume in sort(keys(local.containers[each.key][name].mount_efs ? var.efs.access_points : {})) : {
          sourceVolume  = volume
          containerPath = "${var.app_root}/${volume}"
          readOnly      = var.efs.access_points[volume].read_only
        }]
        dependsOn = [for container in sort(keys(local.containers[each.key][name].depends_on)) : {
          containerName = container
          condition     = local.containers[each.key][name].depends_on[container]
        }]
        linuxParameters = {
          initProcessEnabled = true
          tmpfs = [for path in sort(keys(local.containers[each.key][name].tmpfs)) : {
            containerPath = path
            size          = local.containers[each.key][name].tmpfs[path].size
            mountOptions  = local.containers[each.key][name].tmpfs[path].mount_options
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
      local.containers[each.key][name].entrypoint == null ? {} : { entryPoint = local.containers[each.key][name].entrypoint },
      local.containers[each.key][name].command == null ? {} : { command = local.containers[each.key][name].command },
      local.containers[each.key][name].mount_efs ? { workingDirectory = "${var.app_root}/${local.current_symlink}" } : {},
    )
  ])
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

  deployment_minimum_healthy_percent = each.value.web ? 100 : 0
  deployment_maximum_percent         = each.value.web ? 200 : 100
  health_check_grace_period_seconds  = each.value.load_balancer != null ? 60 : null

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
    for_each = each.value.load_balancer == null ? [] : [each.value.load_balancer]
    content {
      target_group_arn = var.target_group_arn
      container_name   = load_balancer.value.container
      container_port   = load_balancer.value.port
    }
  }

  # Every service is a Service Connect client. A service with service_connect is also reachable by its alias from the
  # others: nginx:80 for Varnish, varnish:80 for Magento cache purges. Service Connect sends each connection to one
  # task, so a purge reaches one Varnish task: run more than one only with a purge fan-out in front.
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.this.arn

    dynamic "service" {
      for_each = each.value.service_connect == null ? [] : [each.value.service_connect]
      content {
        port_name      = service.value.container
        discovery_name = service.value.alias
        client_alias {
          dns_name = service.value.alias
          port     = service.value.port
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
