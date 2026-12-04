variable "database" {
  description = "MySQL database: Aurora MySQL (engine aurora-mysql) or RDS MySQL (engine mysql)."
  type = object({
    engine                                = optional(string, "aurora-mysql")
    engine_version                        = optional(string, "8.0")
    instance_class                        = optional(string, "db.t4g.medium")
    database_name                         = string
    master_username                       = string
    port                                  = optional(number, 3306)
    multi_az                              = optional(bool, false)
    autoscaling                           = optional(object({ enabled = optional(bool, false), min = optional(number, 1), max = optional(number, 2) }), {})
    allocated_storage                     = optional(number, 20)
    max_allocated_storage                 = optional(number, 100)
    backup_retention_period               = optional(number, 7)
    backup_window                         = optional(string, "02:00-03:00")
    maintenance_window                    = optional(string, "sun:05:00-sun:06:00")
    deletion_protection                   = optional(bool, true)
    skip_final_snapshot                   = optional(bool, false)
    apply_immediately                     = optional(bool, false)
    cloudwatch_logs_exports               = optional(list(string), ["error", "slowquery"])
    performance_insights                  = optional(bool, true)
    performance_insights_retention_period = optional(number, 7)
    monitoring_interval                   = optional(number, 60)
    parameters                            = optional(map(string), {})
    alarms = optional(map(object({
      metric_name         = string
      comparison_operator = string
      statistic           = string
      threshold           = number
      period              = optional(number, 60)
      evaluation_periods  = optional(number, 3)
    })), {})
  })

  validation {
    condition     = contains(["aurora-mysql", "mysql"], var.database.engine)
    error_message = "database.engine must be aurora-mysql or mysql."
  }
  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,63}$", var.database.database_name)) && can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,15}$", var.database.master_username))
    error_message = "database_name and master_username must start with a letter and hold letters, digits or underscores (username: 16 characters)."
  }
  validation {
    condition     = var.database.backup_retention_period >= 1 && var.database.backup_retention_period <= 35
    error_message = "database.backup_retention_period must be 1 to 35 days."
  }
  validation {
    condition     = !var.database.autoscaling.enabled || (var.database.autoscaling.min >= 0 && var.database.autoscaling.max >= var.database.autoscaling.min && var.database.autoscaling.max <= 15)
    error_message = "database.autoscaling needs 0 <= min <= max <= 15."
  }
}

variable "cache" {
  description = "ElastiCache (Valkey) replication groups, for example session and cache."
  type = object({
    create                 = optional(bool, true)
    engine                 = optional(string, "valkey")
    engine_version         = optional(string, "8.0")
    parameter_group_family = optional(string, "valkey8")
    multi_az               = optional(bool, false)
    parameters             = optional(map(string), {})
    clusters = optional(map(object({
      node_type          = optional(string, "cache.t4g.micro")
      num_cache_clusters = optional(number, 1)
      maintenance_window = optional(string, "sun:05:00-sun:06:00")
      apply_immediately  = optional(bool, false)
    })), {})
    alarms = optional(map(object({
      metric_name         = string
      comparison_operator = string
      statistic           = string
      threshold           = number
      period              = optional(number, 60)
      evaluation_periods  = optional(number, 3)
    })), {})
  })
  default = { create = false }

  validation {
    condition     = !var.cache.create || length(var.cache.clusters) > 0
    error_message = "cache.clusters needs at least one replication group when cache.create is true."
  }
  validation {
    condition     = !var.cache.multi_az || alltrue([for cluster in values(var.cache.clusters) : cluster.num_cache_clusters >= 2])
    error_message = "cache.multi_az needs num_cache_clusters of 2 or more."
  }
}

variable "search" {
  description = "OpenSearch domain."
  type = object({
    create               = optional(bool, true)
    engine_version       = optional(string, "OpenSearch_2.19")
    instance_type        = optional(string, "t3.small.search")
    instance_count       = optional(number, 1)
    multi_az             = optional(bool, false)
    dedicated_master     = optional(object({ enabled = optional(bool, false), type = optional(string, "m7g.medium.search"), count = optional(number, 3) }), {})
    volume_type          = optional(string, "gp3")
    volume_size          = optional(number, 10)
    tls_security_policy  = optional(string, "Policy-Min-TLS-1-2-PFS-2023-10")
    auto_tune            = optional(bool, false)
    auto_software_update = optional(bool, false)
    alarms = optional(map(object({
      metric_name         = string
      comparison_operator = string
      statistic           = string
      threshold           = number
      period              = optional(number, 60)
      evaluation_periods  = optional(number, 3)
    })), {})
  })
  default = { create = false }

  validation {
    condition     = !var.search.multi_az || var.search.instance_count >= 2
    error_message = "search.multi_az needs instance_count of 2 or more."
  }
}

variable "mq" {
  description = "Amazon MQ for RabbitMQ broker."
  type = object({
    create             = optional(bool, true)
    engine_version     = optional(string, "3.13")
    host_instance_type = optional(string, "mq.t3.micro")
    deployment_mode    = optional(string, "SINGLE_INSTANCE")
    maintenance_window = optional(object({ day_of_week = string, time_of_day = string, time_zone = string }), { day_of_week = "SUNDAY", time_of_day = "00:30", time_zone = "UTC" })
    general_logs       = optional(bool, true)
  })
  default = { create = false }

  validation {
    condition     = contains(["SINGLE_INSTANCE", "CLUSTER_MULTI_AZ"], var.mq.deployment_mode)
    error_message = "mq.deployment_mode must be SINGLE_INSTANCE or CLUSTER_MULTI_AZ."
  }
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "kms_key_arn" {
  description = "Environment KMS key (foundation): secrets, log groups, storage encryption."
  type        = string
}

variable "alarm_topic_arn" {
  description = "SNS topic for alarms (foundation, devops)."
  type        = string
}

variable "network" {
  description = "From the network unit."
  type = object({
    private_subnet_ids         = list(string)
    primary_private_subnet_id  = string
    primary_az                 = string
    database_subnet_group_name = string
    security_group_ids         = map(string)
  })
}
