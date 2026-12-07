variable "name" {
  description = "Prefix for the account-level resource names: state bucket, KMS aliases, CI roles."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "name must be 3 to 32 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "github_repository" {
  description = "GitHub repository (owner/name) whose workflows may plan and apply in this account."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "environments" {
  description = "Environments deployed to this account. Each one is a GitHub environment that may apply, and <name>-plan may plan."
  type        = list(string)

  validation {
    condition     = length(var.environments) > 0 && alltrue([for e in var.environments : can(regex("^[a-z][a-z0-9-]*$", e))])
    error_message = "environments needs at least one lowercase name."
  }
}

variable "allow_pull_request_plans" {
  description = "Let pull request workflows assume the plan role. A plan can read every secret in the state: never enable this for production."
  type        = bool
  default     = false
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub OIDC identity provider. Set false if the account already has one: an account holds only one."
  type        = bool
  default     = true
}

variable "state_key_admin_arns" {
  description = "IAM principal ARNs (wildcards allowed) that may disable the state KMS key or schedule its deletion. Empty: nobody can, until the key policy is changed."
  type        = list(string)
  default     = []
}

variable "apply_role_policy_arns" {
  description = "Managed policies for the CI apply role. Empty: AdministratorAccess. Narrow this once the units are stable."
  type        = list(string)
  default     = []
}

variable "apply_role_max_session_hours" {
  description = "Maximum session length of the CI apply role, in hours. A first apply of a whole environment can take more than an hour."
  type        = number
  default     = 4

  validation {
    condition     = var.apply_role_max_session_hours >= 1 && var.apply_role_max_session_hours <= 12
    error_message = "apply_role_max_session_hours must be between 1 and 12."
  }
}

variable "ecr_scan_type" {
  description = "ECR registry scanning: BASIC (scan on push) or ENHANCED (Amazon Inspector, continuous, billed)."
  type        = string
  default     = "BASIC"

  validation {
    condition     = contains(["BASIC", "ENHANCED"], var.ecr_scan_type)
    error_message = "ecr_scan_type must be BASIC or ENHANCED."
  }
}

variable "budget_limit_amount" {
  description = "Monthly budget for the whole account, in USD. Alerts at 25 to 150 percent of the forecast."
  type        = number

  validation {
    condition     = var.budget_limit_amount > 0
    error_message = "budget_limit_amount must be positive."
  }
}

variable "cost_anomaly_threshold_percent" {
  description = "Alert when a cost anomaly is at least this many percent above the expected spend."
  type        = number
  default     = 15
}

variable "alert_emails" {
  description = "Email addresses subscribed to the budget, cost anomaly and Access Analyzer alerts. Each one must confirm each subscription."
  type        = list(string)

  validation {
    condition     = length(var.alert_emails) > 0 && alltrue([for e in var.alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "alert_emails needs at least one valid email address."
  }
}

variable "audit" {
  description = "Account audit: a CloudTrail trail of management events to S3, kept log_retention_days, and an IAM Access Analyzer. Set cloudtrail false where an organization trail covers the account."
  type = object({
    cloudtrail         = optional(bool, true)
    log_retention_days = optional(number, 365)
    access_analyzer    = optional(bool, true)
  })
  default = {}

  validation {
    condition     = var.audit.log_retention_days >= 90
    error_message = "audit.log_retention_days must be at least 90 (CloudTrail event history already keeps 90 days)."
  }
}
