variable "domain" {
  description = "Main domain of the store."
  type        = string
}

variable "aliases" {
  description = "Host names CloudFront serves and the ALB forwards to Varnish: the domain and its alternative names."
  type        = list(string)

  validation {
    condition     = length(var.aliases) > 0 && alltrue([for alias in var.aliases : can(regex("^(\\*\\.)?([a-z0-9-]+\\.)+[a-z]{2,}$", alias))])
    error_message = "aliases takes lower-case host names, optionally with a leading *. wildcard."
  }
}

variable "route53_zone_id" {
  description = "Hosted zone of the domain. When set, A and AAAA alias records point the aliases to CloudFront."
  type        = string
  default     = null
}

variable "alb" {
  description = "Internal ALB that CloudFront reaches through a VPC origin."
  type = object({
    ssl_policy                 = optional(string, "ELBSecurityPolicy-TLS13-1-2-Res-2021-06")
    enable_deletion_protection = optional(bool, true)
    idle_timeout               = optional(number, 60)
    health_check_path          = optional(string, "/health_check.php")
    deregistration_delay       = optional(number, 30)
    fixed_response = optional(object({
      status_code  = optional(string, "418")
      message_body = optional(string, "No targets are responding to this request")
    }), {})
    alarms = optional(map(object({
      metric_name         = string
      comparison_operator = string
      statistic           = string
      threshold           = number
      period              = optional(number, 60)
      evaluation_periods  = optional(number, 3)
      treat_missing_data  = optional(string, "missing")
    })), {})
  })
  default = {}

  validation {
    condition     = can(regex("^[245][0-9][0-9]$", var.alb.fixed_response.status_code))
    error_message = "alb.fixed_response.status_code must be a 2XX, 4XX or 5XX code."
  }
}

variable "cloudfront" {
  description = "CloudFront distribution. Dynamic pages are not cached at the edge (Varnish does that); static and media paths are."
  type = object({
    price_class              = optional(string, "PriceClass_100")
    http_version             = optional(string, "http2and3")
    is_ipv6_enabled          = optional(bool, true)
    minimum_protocol_version = optional(string, "TLSv1.2_2021")
    origin_read_timeout      = optional(number, 60)
    origin_shield            = optional(bool, false)
    wait_for_deployment      = optional(bool, false)
    retain_on_delete         = optional(bool, false)
    monitoring_subscription  = optional(bool, false)
    static_paths             = optional(list(string), ["/static/*"])
    media_paths              = optional(list(string), ["/media/*"])
    hsts_max_age             = optional(number, 31536000)
  })
  default = {}

  validation {
    condition     = contains(["PriceClass_All", "PriceClass_200", "PriceClass_100"], var.cloudfront.price_class)
    error_message = "cloudfront.price_class must be PriceClass_All, PriceClass_200 or PriceClass_100."
  }
  validation {
    condition     = var.cloudfront.origin_read_timeout >= 1 && var.cloudfront.origin_read_timeout <= 180
    error_message = "cloudfront.origin_read_timeout must be 1 to 180 seconds."
  }
  validation {
    condition     = alltrue([for path in concat(var.cloudfront.static_paths, var.cloudfront.media_paths) : startswith(path, "/")])
    error_message = "cloudfront static_paths and media_paths start with /."
  }
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "certificate_arn" {
  description = "ALB certificate in this region (foundation). Must be issued before this unit is applied."
  type        = string
}

variable "cloudfront_certificate_arn" {
  description = "CloudFront certificate in us-east-1 (foundation). Must be issued before this unit is applied."
  type        = string
}

variable "web_acl_arn" {
  description = "CloudFront web ACL (foundation)."
  type        = string
}

variable "alarm_topic_arn" {
  description = "SNS topic for alarms (foundation, devops)."
  type        = string
}

variable "network" {
  description = "From the network unit."
  type = object({
    vpc_id                = string
    private_subnet_ids    = list(string)
    alb_security_group_id = string
  })
}

variable "media_bucket" {
  description = "Media bucket (storage): CloudFront reads it through origin access control."
  type = object({
    name                 = string
    arn                  = string
    regional_domain_name = string
  })
}

variable "logs_bucket" {
  description = "Logs bucket (storage): ALB access logs under alb/, CloudFront standard logs under cloudfront/."
  type = object({
    name        = string
    domain_name = string
  })
}
