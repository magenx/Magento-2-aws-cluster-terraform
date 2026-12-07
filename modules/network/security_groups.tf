//////////////////////////////////////////////////////[ SECURITY GROUPS ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Every security group of the environment, so rules that reference each other stay in one unit.
# Traffic path: CloudFront (VPC origin) -> alb:443 -> varnish:80 -> backend:80 -> data stores.
# Magento (backend) purges Varnish on varnish:80 through Service Connect.
# Data stores admit only the backend tasks (S7). The backend tasks reach the data stores and the internet on
# backend_egress_ports (R2). Terraform removes the default allow-all egress rule from every group.
# # ---------------------------------------------------------------------------------------------------------------------#
data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

locals {
  security_groups = {
    alb           = "Internal ALB, the CloudFront VPC origin"
    varnish       = "Varnish ECS tasks"
    backend       = "Magento ECS tasks"
    ecs_instances = "ECS container instances"
    database      = "Aurora or RDS MySQL"
    cache         = "ElastiCache Valkey"
    search        = "OpenSearch"
    mq            = "Amazon MQ RabbitMQ"
    efs           = "EFS mount targets"
    codebuild     = "Release CodeBuild project"
  }

  # source: another group of this unit; prefix_list or cidr: anything else.
  ingress_rules = {
    alb_https_from_cloudfront  = { group = "alb", port = 443, prefix_list = data.aws_ec2_managed_prefix_list.cloudfront.id }
    varnish_http_from_alb      = { group = "varnish", port = 80, source = "alb" }
    backend_http_from_varnish  = { group = "backend", port = 80, source = "varnish" }
    varnish_purge_from_backend = { group = "varnish", port = 80, source = "backend" }
    database_from_backend      = { group = "database", port = var.database_port, source = "backend" }
    cache_from_backend         = { group = "cache", port = 6379, source = "backend" }
    search_from_backend        = { group = "search", port = 443, source = "backend" }
    mq_amqps_from_backend      = { group = "mq", port = 5671, source = "backend" }
    mq_console_from_backend    = { group = "mq", port = 443, source = "backend" }
    efs_from_backend           = { group = "efs", port = 2049, source = "backend" }
    efs_from_codebuild         = { group = "efs", port = 2049, source = "codebuild" }
  }

  egress_rules = {
    alb_to_varnish      = { group = "alb", port = 80, source = "varnish" }
    varnish_to_backend  = { group = "varnish", port = 80, source = "backend" }
    backend_to_varnish  = { group = "backend", port = 80, source = "varnish" }
    backend_to_database = { group = "backend", port = var.database_port, source = "database" }
    backend_to_cache    = { group = "backend", port = 6379, source = "cache" }
    backend_to_mq       = { group = "backend", port = 5671, source = "mq" }
    backend_to_efs      = { group = "backend", port = 2049, source = "efs" }
    codebuild_to_efs    = { group = "codebuild", port = 2049, source = "efs" }
  }

  # Outbound through the NAT instances, on these ports only.
  internet_egress_rules = merge(
    {
      varnish_https   = { group = "varnish", port = 443 }       # ECS Exec
      instances_https = { group = "ecs_instances", port = 443 } # ECR, ECS agent, SSM, CloudWatch Logs
      codebuild_https = { group = "codebuild", port = 443 }
      codebuild_http  = { group = "codebuild", port = 80 }
    },
    { for port in var.backend_egress_ports : "backend_${port}" => { group = "backend", port = port } }
  )
}

resource "aws_security_group" "this" {
  for_each    = local.security_groups
  name        = "${local.name_prefix}-${replace(each.key, "_", "-")}"
  description = "${local.name_prefix}: ${each.value}"
  vpc_id      = module.vpc.vpc_id

  tags = {
    Name = "${local.name_prefix}-${replace(each.key, "_", "-")}"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each                     = local.ingress_rules
  security_group_id            = aws_security_group.this[each.value.group].id
  description                  = replace(each.key, "_", " ")
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = try(aws_security_group.this[each.value.source].id, null)
  prefix_list_id               = try(each.value.prefix_list, null)
  cidr_ipv4                    = try(each.value.cidr, null)
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each                     = local.egress_rules
  security_group_id            = aws_security_group.this[each.value.group].id
  description                  = replace(each.key, "_", " ")
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = aws_security_group.this[each.value.source].id
}

# Payment, shipping and tax APIs, SES, ECR and AWS APIs have no fixed addresses (R2).
#trivy:ignore:AWS-0104
resource "aws_vpc_security_group_egress_rule" "internet" {
  for_each          = local.internet_egress_rules
  security_group_id = aws_security_group.this[each.value.group].id
  description       = "${replace(each.key, "_", " ")} to the internet"
  ip_protocol       = "tcp"
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_ipv4         = "0.0.0.0/0"
}
