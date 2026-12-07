variable "domain" {
  description = "Store domain: the certificate's main name and the SES sending identity."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.domain))
    error_message = "domain must be a lowercase DNS name, for example example.com."
  }
}

variable "subject_alternative_names" {
  description = "Other names on the certificates, for example *.example.com."
  type        = list(string)
  default     = []
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone of the domain. Set it to create the certificate validation and DKIM records; leave it null to add the records from the outputs by hand."
  type        = string
  default     = null
}

variable "alert_topics" {
  description = "SNS topics and the email addresses subscribed to each. CloudWatch alarms and release notifications go to devops."
  type        = map(list(string))

  validation {
    condition     = contains(keys(var.alert_topics), "devops")
    error_message = "alert_topics needs a devops topic."
  }
  validation {
    condition = alltrue([
      for email in flatten(values(var.alert_topics)) : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", email))
    ])
    error_message = "Every alert address must be an email address."
  }
}

variable "waf" {
  description = "CloudFront web ACL: blocked countries, allowed and blocked IPv4 ranges, requests per IP in 2 minutes, log retention."
  type = object({
    restricted_countries = optional(list(string), [])
    whitelist_ip         = optional(list(string), [])
    blacklist_ip         = optional(list(string), [])
    rate_limit           = optional(number, 500)
    log_retention_days   = optional(number, 30)
  })
  default = {}

  validation {
    condition     = alltrue([for country in var.waf.restricted_countries : can(regex("^[A-Z]{2}$", country))])
    error_message = "restricted_countries takes two-letter country codes, for example CN."
  }
  validation {
    condition     = alltrue([for cidr in concat(var.waf.whitelist_ip, var.waf.blacklist_ip) : can(cidrnetmask(cidr))])
    error_message = "whitelist_ip and blacklist_ip take IPv4 CIDR ranges, for example 192.0.2.0/24."
  }
  validation {
    condition     = var.waf.rate_limit >= 10 && var.waf.rate_limit <= 2000000000
    error_message = "rate_limit must be between 10 and 2000000000."
  }
  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.waf.log_retention_days)
    error_message = "waf.log_retention_days must be a CloudWatch Logs retention value, for example 30."
  }
}

variable "smtp_user" {
  description = "Create an IAM user for SES SMTP and keep its credentials in Secrets Manager. Magento's SMTP transport needs one."
  type        = bool
  default     = true
}

variable "ecs_services" {
  description = "ECS services that get a task role and a task execution role, for example [\"backend\", \"varnish\"]."
  type        = list(string)

  validation {
    condition     = length(var.ecs_services) > 0 && alltrue([for service in var.ecs_services : can(regex("^[a-z][a-z0-9]{1,14}$", service))])
    error_message = "ecs_services takes short lowercase names such as backend or varnish."
  }
}
