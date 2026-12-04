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
    ECS services. kind picks the image, roles, security group and fleet. A varnish service sits behind the ALB and
    reaches the backend through Service Connect. A backend service without command serves HTTP as "backend" in
    Service Connect; with command it runs that instead, for example Magento cron, and gets no port.
  EOT
  type = map(object({
    kind                     = string
    image_tag                = optional(string, "latest")
    port                     = optional(number, 80)
    cpu                      = number
    memory                   = number
    desired_count            = optional(number, 1)
    min_count                = optional(number, 1)
    max_count                = optional(number, 1)
    cpu_target               = optional(number, 70)
    command                  = optional(list(string))
    environment              = optional(map(string), {})
    tmpfs                    = optional(map(object({ size = number, mount_options = optional(list(string), ["noatime"]) })), {})
    readonly_root_filesystem = optional(bool, true)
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
    condition     = length([for service in values(var.services) : service if service.kind == "backend" && service.command == null]) <= 1
    error_message = "Only one backend service can serve HTTP: it is the backend in Service Connect."
  }
  validation {
    condition     = alltrue([for service in values(var.services) : service.kind == "backend" || service.command == null])
    error_message = "command is for backend services only."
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
  description = "Directory in the backend containers where the EFS access points are mounted, one subdirectory each."
  type        = string
  default     = "/home/magento"
}

variable "working_directory" {
  description = "Working directory of the backend containers. Null keeps the image default."
  type        = string
  default     = null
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
  description = "ECR repository URL by image name (registry): one per service kind."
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
