////////////////////////////////////////////////////////[ VALKEY CACHE ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# One ElastiCache replication group per entry in cache.clusters (session, cache). Encrypted in transit and at rest,
# with an auth token in Secrets Manager (S3, R6). B9: nothing here exists when cache.create is false.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  cache_clusters = var.cache.create ? var.cache.clusters : {}
}

resource "random_password" "cache" {
  count   = var.cache.create ? 1 : 0
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "cache" {
  count                   = var.cache.create ? 1 : 0
  name                    = "${local.name_prefix}/cache"
  description             = "${local.name_prefix}: Valkey auth token"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "cache" {
  count         = var.cache.create ? 1 : 0
  secret_id     = aws_secretsmanager_secret.cache[0].id
  secret_string = jsonencode({ password = random_password.cache[0].result })
}

resource "aws_elasticache_subnet_group" "cache" {
  count       = var.cache.create ? 1 : 0
  name        = "${local.name_prefix}-cache"
  description = "${local.name_prefix}: Valkey subnets"
  subnet_ids  = var.cache.multi_az ? var.network.private_subnet_ids : [var.network.primary_private_subnet_id]
}

resource "aws_elasticache_parameter_group" "cache" {
  count  = var.cache.create ? 1 : 0
  name   = "${local.name_prefix}-cache"
  family = var.cache.parameter_group_family

  dynamic "parameter" {
    for_each = var.cache.parameters
    content {
      name  = parameter.key
      value = tostring(parameter.value)
    }
  }
}

resource "aws_elasticache_replication_group" "cache" {
  for_each                   = local.cache_clusters
  replication_group_id       = "${local.name_prefix}-${each.key}"
  description                = "${local.name_prefix}: ${each.key}"
  engine                     = var.cache.engine
  engine_version             = var.cache.engine_version
  node_type                  = each.value.node_type
  num_cache_clusters         = each.value.num_cache_clusters
  port                       = 6379
  parameter_group_name       = aws_elasticache_parameter_group.cache[0].name
  subnet_group_name          = aws_elasticache_subnet_group.cache[0].name
  security_group_ids         = [var.network.security_group_ids["cache"]]
  automatic_failover_enabled = var.cache.multi_az
  multi_az_enabled           = var.cache.multi_az
  at_rest_encryption_enabled = true
  kms_key_id                 = var.kms_key_arn
  transit_encryption_enabled = true
  auth_token                 = random_password.cache[0].result
  auth_token_update_strategy = "ROTATE"
  maintenance_window         = each.value.maintenance_window
  apply_immediately          = each.value.apply_immediately
  snapshot_retention_limit   = each.key == "session" ? 1 : 0
}
