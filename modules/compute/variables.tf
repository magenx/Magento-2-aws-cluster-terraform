variable "cluster" {
  description = "ECS cluster settings shared by every fleet and service."
  type = object({
    container_insights        = optional(string, "enabled")
    cpu_architecture          = optional(string, "ARM64")
    target_capacity           = optional(number, 100)
    minimum_scaling_step_size = optional(number, 1)
    maximum_scaling_step_size = optional(number, 2)
    log_retention_days        = optional(number, 30)
  })
  default = {}

  validation {
    condition     = contains(["ARM64", "X86_64"], var.cluster.cpu_architecture)
    error_message = "cluster.cpu_architecture must be ARM64 or X86_64."
  }
  validation {
    condition     = contains(["enhanced", "enabled", "disabled"], var.cluster.container_insights)
    error_message = "cluster.container_insights must be enhanced, enabled or disabled."
  }
  validation {
    condition     = var.cluster.target_capacity >= 1 && var.cluster.target_capacity <= 100
    error_message = "cluster.target_capacity must be 1 to 100 percent."
  }
}

variable "asg" {
  description = "EC2 Auto Scaling settings shared by the fleets. With instance_requirements, the fleets pick instance types by attribute; spot adds Spot capacity above min_size."
  type = object({
    multi_az                 = optional(bool, false)
    instance_warmup          = optional(number, 60)
    spot                     = optional(bool, false)
    spot_allocation_strategy = optional(string, "price-capacity-optimized")
    instance_requirements = optional(object({
      vcpu_min              = number
      vcpu_max              = number
      memory_mib_min        = number
      memory_mib_max        = number
      burstable_performance = optional(string, "included")
      instance_generations  = optional(list(string), ["current"])
    }))
  })
  default = {}

  validation {
    condition     = !var.asg.spot || var.asg.instance_requirements != null
    error_message = "asg.spot needs asg.instance_requirements, so that several instance types can serve Spot capacity."
  }
}

variable "fleets" {
  description = "One EC2 Auto Scaling group and ECS capacity provider per service kind: varnish and backend."
  type = map(object({
    instance_type = optional(string, "t4g.medium")
    min_size      = optional(number, 1)
    max_size      = optional(number, 2)
    volume_size   = optional(number, 30)
  }))

  validation {
    condition     = alltrue([for kind in keys(var.fleets) : contains(["varnish", "backend"], kind)])
    error_message = "fleets takes the keys varnish and backend."
  }
  validation {
    condition     = alltrue([for fleet in values(var.fleets) : fleet.min_size >= 0 && fleet.max_size >= fleet.min_size && fleet.max_size >= 1])
    error_message = "Each fleet needs 0 <= min_size <= max_size and max_size >= 1."
  }
}

variable "services" {
  description = <<-EOT
    ECS services. kind picks the fleet, the task and execution roles and the security group: varnish or backend.
    Each service runs one task with one or more containers that share localhost, for example nginx and php-fpm.
    load_balancer puts a container behind the ALB (Varnish). service_connect makes a container reachable by alias
    from the other services, for example nginx for Varnish and varnish for Magento cache purges. Services with
    neither, such as cron, never run twice at once.
  EOT
  type = map(object({
    kind            = string
    cpu             = number
    memory          = number
    desired_count   = optional(number, 1)
    min_count       = optional(number, 1)
    max_count       = optional(number, 1)
    cpu_target      = optional(number, 70)
    load_balancer   = optional(object({ container = string, port = number }))
    service_connect = optional(object({ container = string, port = number, alias = string }))
    containers = map(object({
      image                    = string
      image_tag                = optional(string, "latest")
      essential                = optional(bool, true)
      port                     = optional(number)
      entrypoint               = optional(list(string))
      command                  = optional(list(string))
      environment              = optional(map(string), {})
      app                      = optional(bool, false)
      mount_efs                = optional(bool, false)
      depends_on               = optional(map(string), {})
      tmpfs                    = optional(map(object({ size = number, mount_options = optional(list(string), ["noatime"]) })), {})
      readonly_root_filesystem = optional(bool, true)
    }))
  }))

  validation {
    condition     = alltrue([for service in values(var.services) : contains(["varnish", "backend"], service.kind)])
    error_message = "services.<name>.kind must be varnish or backend."
  }
  validation {
    condition     = alltrue([for service in values(var.services) : contains(keys(var.fleets), service.kind)])
    error_message = "Every service kind needs a fleet of the same name."
  }
  validation {
    condition     = alltrue([for name in keys(var.services) : can(regex("^[a-z][a-z0-9-]{1,30}$", name))])
    error_message = "Service names are lowercase letters, digits and hyphens."
  }
  validation {
    condition = alltrue([for service in values(var.services) :
    service.min_count <= service.desired_count && service.desired_count <= service.max_count])
    error_message = "Each service needs min_count <= desired_count <= max_count."
  }
  validation {
    condition = alltrue(flatten([for service in values(var.services) : [
      for endpoint in [service.load_balancer, service.service_connect] :
      endpoint == null ? true : try(service.containers[endpoint.container].port == endpoint.port, false)
    ]]))
    error_message = "load_balancer and service_connect name a container of the service and that container's port."
  }
  validation {
    condition = alltrue(flatten([for item in values(var.services) : [
      for container in values(item.containers) : contains(keys(var.repository_urls), container.image)
    ]]))
    error_message = "Every container image names an ECR repository (ecr.repository)."
  }
  validation {
    condition = alltrue(flatten([for item in values(var.services) : [
      for container in values(item.containers) : [
        for name, condition in container.depends_on :
        contains(keys(item.containers), name) && contains(["START", "COMPLETE", "SUCCESS", "HEALTHY"], condition)
      ]
    ]]))
    error_message = "depends_on names a container of the same task and START, COMPLETE, SUCCESS or HEALTHY."
  }
  validation {
    condition     = alltrue([for item in values(var.services) : anytrue([for container in values(item.containers) : container.essential])])
    error_message = "Every task needs at least one essential container."
  }
}

variable "tasks" {
  description = "Task definitions without a service, run on demand: for example the Magento CLI for setup:upgrade. Same fields as services."
  type = map(object({
    kind   = string
    cpu    = number
    memory = number
    containers = map(object({
      image                    = string
      image_tag                = optional(string, "latest")
      essential                = optional(bool, true)
      port                     = optional(number)
      entrypoint               = optional(list(string))
      command                  = optional(list(string))
      environment              = optional(map(string), {})
      app                      = optional(bool, false)
      mount_efs                = optional(bool, false)
      depends_on               = optional(map(string), {})
      tmpfs                    = optional(map(object({ size = number, mount_options = optional(list(string), ["noatime"]) })), {})
      readonly_root_filesystem = optional(bool, true)
    }))
  }))
  default = {}

  validation {
    condition     = alltrue([for task in values(var.tasks) : contains(["varnish", "backend"], task.kind)])
    error_message = "tasks.<name>.kind must be varnish or backend."
  }
  validation {
    condition     = length(setintersection(keys(var.tasks), keys(var.services))) == 0
    error_message = "A task and a service cannot share a name."
  }
  validation {
    condition = alltrue(flatten([for item in values(var.tasks) : [
      for container in values(item.containers) : contains(keys(var.repository_urls), container.image)
    ]]))
    error_message = "Every container image names an ECR repository (ecr.repository)."
  }
  validation {
    condition = alltrue(flatten([for item in values(var.tasks) : [
      for container in values(item.containers) : [
        for name, condition in container.depends_on :
        contains(keys(item.containers), name) && contains(["START", "COMPLETE", "SUCCESS", "HEALTHY"], condition)
      ]
    ]]))
    error_message = "depends_on names a container of the same task and START, COMPLETE, SUCCESS or HEALTHY."
  }
  validation {
    condition     = alltrue([for item in values(var.tasks) : anytrue([for container in values(item.containers) : container.essential])])
    error_message = "Every task needs at least one essential container."
  }
}

variable "alarms" {
  description = "Alarms for every service, on AWS/ECS metrics with the ClusterName and ServiceName dimensions."
  type = map(object({
    metric_name         = string
    comparison_operator = string
    statistic           = string
    threshold           = number
    period              = optional(number, 60)
    evaluation_periods  = optional(number, 3)
  }))
  default = {}
}

variable "app_root" {
  description = "MAGENTO_ROOT_PATH of the images: containers with mount_efs mount the EFS access points here, one subdirectory each, and work in <app_root>/public/current."
  type        = string
  default     = "/opt/magento"

  validation {
    condition     = can(regex("^/[A-Za-z0-9._/-]+[^/]$", var.app_root))
    error_message = "app_root is an absolute path without a trailing slash."
  }
}

variable "brand" {
  description = "BRAND of the images: Magento cache and index prefixes, RabbitMQ and OpenSearch names in the compose stack."
  type        = string
}

variable "domain" {
  description = "DOMAIN of the images: the Varnish backend host header and Magento downloadable domains."
  type        = string
}

variable "app_environment" {
  description = "Extra environment for the app containers, for example ADMIN_PATH."
  type        = map(string)
  default     = {}
}

variable "media_bucket" {
  description = "Media bucket (storage): Magento remote storage (aws-s3) with the task role, served by CloudFront under /media/."
  type        = string
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "kms_key_arn" {
  description = "Environment KMS key (foundation): log groups, EBS volumes, ECS Exec sessions."
  type        = string
}

variable "alarm_topic_arn" {
  description = "SNS topic for alarms and Auto Scaling notifications (foundation, devops)."
  type        = string
}

variable "roles" {
  description = "ECS task and execution role ARNs by service kind (foundation)."
  type = object({
    task      = map(string)
    execution = map(string)
  })
}

variable "smtp_secret_arn" {
  description = "Secrets Manager secret with the SES SMTP credentials (foundation), or null."
  type        = string
  default     = null
}

variable "network" {
  description = "From the network unit."
  type = object({
    private_subnet_ids        = list(string)
    primary_private_subnet_id = string
    security_group_ids        = map(string)
  })
}

variable "repository_urls" {
  description = "ECR repository URL by image name (registry): containers name their image here."
  type        = map(string)
}

variable "efs" {
  description = "EFS file system and access points (storage), mounted in the backend containers."
  type = object({
    id            = string
    access_points = map(object({ id = string, read_only = bool }))
  })
}

variable "target_group_arn" {
  description = "Varnish target group (edge)."
  type        = string
}

variable "container_environment" {
  description = "Service hosts and ports for the backend containers (data)."
  type        = map(string)
  default     = {}
}

variable "container_secrets" {
  description = "Secrets Manager references for the backend containers (data)."
  type        = map(string)
  default     = {}
}
