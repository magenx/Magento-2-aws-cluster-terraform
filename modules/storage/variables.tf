variable "buckets" {
  description = "S3 buckets by role. media and logs are required; releases and backup are used by the release unit."
  type = map(object({
    versioning          = optional(bool, false)
    intelligent_tiering = optional(bool, false)
    eventbridge         = optional(bool, false)
    expire_days         = optional(number)
    noncurrent_days     = optional(number, 30)
    force_destroy       = optional(bool, false)
  }))

  validation {
    condition     = contains(keys(var.buckets), "media") && contains(keys(var.buckets), "logs")
    error_message = "buckets needs media and logs."
  }
  validation {
    condition     = alltrue([for name in keys(var.buckets) : contains(["media", "logs", "releases", "backup"], name)])
    error_message = "Bucket roles are media, logs, releases and backup."
  }
  validation {
    condition     = alltrue([for bucket in values(var.buckets) : bucket.expire_days == null || try(bucket.expire_days >= 1, false)])
    error_message = "expire_days must be 1 or more, or unset to keep objects."
  }
}

variable "efs_access_points" {
  description = "EFS access points by name: POSIX owner, directory permissions, and whether the backend mounts it read-only."
  type = map(object({
    uid         = number
    gid         = number
    permissions = string
    read_only   = optional(bool, false)
  }))
  default = {}

  validation {
    condition     = alltrue([for point in values(var.efs_access_points) : can(regex("^[0-7]{3,4}$", point.permissions))])
    error_message = "permissions is an octal mode such as 750."
  }
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "kms_key_arn" {
  description = "Environment KMS key (foundation)."
  type        = string
}

variable "backend_task_role" {
  description = "Backend ECS task role (foundation): reads and writes media, mounts EFS."
  type        = object({ name = string, arn = string })
}

variable "codebuild_role" {
  description = "Release CodeBuild role (foundation): reads releases, mounts EFS."
  type        = object({ name = string, arn = string })
}

variable "ssm_automation_role_name" {
  description = "Release automation role (foundation): writes backups."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for the EFS mount targets (network)."
  type        = list(string)
}

variable "efs_security_group_id" {
  description = "Security group of the EFS mount targets (network)."
  type        = string
}
