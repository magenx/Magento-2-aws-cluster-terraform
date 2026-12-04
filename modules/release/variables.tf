variable "release" {
  description = <<-EOT
    Release deployment. Uploading <key_prefix><name>.tar.gz to the releases bucket unpacks it into
    <app_root>/releases/<name> on EFS, points <app_root>/public/current at it, runs the setup task when set,
    keeps the newest keep_releases and redeploys the backend services.
    setup names a task from one_off_tasks (compute) that runs once per release with command, for example the Magento
    CLI with setup:upgrade --keep-generated. If it fails, current points back at the previous release and nothing
    is redeployed.
  EOT
  type = object({
    key_prefix    = optional(string, "")
    keep_releases = optional(number, 5)
    build_timeout = optional(number, 30)
    compute_type  = optional(string, "BUILD_GENERAL1_SMALL")
    image         = optional(string, "aws/codebuild/amazonlinux-aarch64-standard:3.0")
    environment   = optional(string, "ARM_CONTAINER")
    setup = optional(object({
      task      = optional(string, "magento")
      container = optional(string)
      command   = optional(list(string), ["setup:upgrade", "--keep-generated"])
    }))
  })
  default = {}

  validation {
    condition     = var.release.keep_releases >= 2 && var.release.keep_releases <= 50
    error_message = "release.keep_releases must be 2 to 50, so that the previous release stays for a rollback."
  }
  validation {
    condition     = can(regex("^([A-Za-z0-9._-]+/)*$", var.release.key_prefix))
    error_message = "release.key_prefix is empty or a path ending with /, for example releases/."
  }
  validation {
    condition     = contains(["ARM_CONTAINER", "LINUX_CONTAINER"], var.release.environment)
    error_message = "release.environment must be ARM_CONTAINER or LINUX_CONTAINER."
  }
  validation {
    condition     = var.release.setup == null || contains(keys(var.one_off_tasks), try(var.release.setup.task, ""))
    error_message = "release.setup.task names a task of compute (ecs.task)."
  }
}

variable "app_root" {
  description = "MAGENTO_ROOT_PATH, where the containers mount the EFS access points; the build mounts them at the same paths, so the current symlink resolves in both."
  type        = string
  default     = "/opt/magento"
}

variable "redeploy_services" {
  description = "ECS services that start new tasks after a release: the backend services."
  type        = list(string)
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "kms_key_arn" {
  description = "Environment KMS key (foundation): log group and dead-letter queue."
  type        = string
}

variable "alarm_topic_arn" {
  description = "SNS topic for build results and alarms (foundation, devops)."
  type        = string
}

variable "codebuild_role" {
  description = "CodeBuild role (foundation). Storage grants it the releases bucket and the EFS mount."
  type        = object({ name = string, arn = string })
}

variable "network" {
  description = "From the network unit."
  type = object({
    vpc_id                      = string
    private_subnet_ids          = list(string)
    codebuild_security_group_id = string
  })
}

variable "releases_bucket" {
  description = "Releases bucket (storage), with EventBridge notifications on."
  type        = object({ name = string, arn = string })
}

variable "efs" {
  description = "EFS file system and the public and releases access points (storage)."
  type = object({
    id            = string
    arn           = string
    access_points = map(object({ id = string, read_only = bool }))
  })

  validation {
    condition     = alltrue([for name in ["public", "releases"] : contains(keys(var.efs.access_points), name)])
    error_message = "efs.access_points needs public and releases."
  }
}

variable "cluster_name" {
  description = "ECS cluster (compute)."
  type        = string
}

variable "one_off_tasks" {
  description = "Task definitions without a service (compute), with what run-task needs."
  type = map(object({
    family             = string
    capacity_provider  = string
    subnet_ids         = list(string)
    security_group_id  = string
    task_role_arn      = string
    execution_role_arn = string
  }))
  default = {}
}
