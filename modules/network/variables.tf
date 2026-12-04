variable "vpc" {
  description = "VPC layout. availability_zone_total private (and database) subnets, one per zone."
  type = object({
    cidr_block              = string
    availability_zone_total = optional(number, 2)
    create_database_subnet  = optional(bool, true)
    enable_dns_support      = optional(bool, true)
    enable_dns_hostnames    = optional(bool, true)
    instance_tenancy        = optional(string, "default")
    exclude_zone_ids        = optional(list(string), [])
  })

  validation {
    condition     = can(cidrnetmask(var.vpc.cidr_block)) && tonumber(split("/", var.vpc.cidr_block)[1]) <= 20
    error_message = "vpc.cidr_block must be an IPv4 range of /20 or larger, for example 10.0.0.0/16."
  }
  validation {
    condition     = var.vpc.availability_zone_total >= 1 && var.vpc.availability_zone_total <= 6
    error_message = "vpc.availability_zone_total must be between 1 and 6."
  }
  validation {
    condition     = contains(["default", "dedicated"], var.vpc.instance_tenancy)
    error_message = "vpc.instance_tenancy must be default or dedicated."
  }
}

variable "nat_gateway" {
  description = "NAT instances: one in total (single) or one per zone."
  type = object({
    single        = optional(bool, true)
    instance_type = optional(string, "t4g.nano")
    volume_size   = optional(number, 10)
    ami_owner     = optional(string, "136693071363")
    ami_image     = optional(string, "debian-13-arm64*")
  })
  default = {}
}

variable "flow_logs" {
  description = "VPC flow logs to CloudWatch Logs. traffic_type REJECT, ACCEPT or ALL; aggregation interval 60 or 600 seconds."
  type = object({
    enabled                  = optional(bool, true)
    traffic_type             = optional(string, "REJECT")
    retention_days           = optional(number, 30)
    max_aggregation_interval = optional(number, 600)
  })
  default = {}

  validation {
    condition     = contains(["ACCEPT", "REJECT", "ALL"], var.flow_logs.traffic_type)
    error_message = "flow_logs.traffic_type must be ACCEPT, REJECT or ALL."
  }
  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.flow_logs.retention_days)
    error_message = "flow_logs.retention_days must be a CloudWatch Logs retention value, for example 30."
  }
  validation {
    condition     = contains([60, 600], var.flow_logs.max_aggregation_interval)
    error_message = "flow_logs.max_aggregation_interval must be 60 or 600."
  }
}

variable "database_port" {
  description = "Port of the MySQL database (Aurora or RDS)."
  type        = number
  default     = 3306

  validation {
    condition     = var.database_port >= 1150 && var.database_port <= 65535
    error_message = "database_port must be between 1150 and 65535 (an RDS limit)."
  }
}

variable "backend_egress_ports" {
  description = "Ports the backend tasks may reach on the internet: HTTPS APIs, and SMTP submission for SES."
  type        = list(number)
  default     = [443, 587]
}

# ---- From other units -------------------------------------------------------------------------------------------------
variable "kms_key_arn" {
  description = "Environment KMS key (foundation): the flow logs log group."
  type        = string
}
