# # ---------------------------------------------------------------------------------------------------------------------#
# What the compute unit hands to the containers (R6). Only services that exist appear, so a task never starts with
# an empty host. Plain settings go in container_environment; credentials go in container_secrets as Secrets Manager
# references (secret ARN plus JSON key) that ECS resolves at start. The old code put every value, passwords included,
# in plain String SSM parameters.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  container_environment = merge(
    {
      DATABASE_HOST        = local.database_writer_endpoint
      DATABASE_READER_HOST = local.database_reader_endpoint
      DATABASE_PORT        = tostring(var.database.port)
      DATABASE_NAME        = var.database.database_name
    },
    { for name, group in aws_elasticache_replication_group.cache : "${upper(name)}_HOST" => group.primary_endpoint_address },
    length(local.cache_clusters) > 0 ? { CACHE_PORT = "6379", CACHE_TLS = "true" } : {},
    var.search.create ? { OPENSEARCH_HOST = aws_opensearch_domain.search[0].endpoint, OPENSEARCH_PORT = "443" } : {},
    var.mq.create ? { RABBITMQ_HOST = local.mq_host, RABBITMQ_PORT = "5671" } : {},
  )

  container_secrets = merge(
    {
      DATABASE_USER     = "${aws_secretsmanager_secret.database.arn}:username::"
      DATABASE_PASSWORD = "${aws_secretsmanager_secret.database.arn}:password::"
    },
    var.cache.create ? { CACHE_PASSWORD = "${aws_secretsmanager_secret.cache[0].arn}:password::" } : {},
    var.search.create ? {
      OPENSEARCH_USER     = "${aws_secretsmanager_secret.search[0].arn}:username::"
      OPENSEARCH_PASSWORD = "${aws_secretsmanager_secret.search[0].arn}:password::"
    } : {},
    var.mq.create ? {
      RABBITMQ_USER     = "${aws_secretsmanager_secret.mq[0].arn}:username::"
      RABBITMQ_PASSWORD = "${aws_secretsmanager_secret.mq[0].arn}:password::"
    } : {},
  )
}

output "container_environment" {
  description = "Plain container environment variables: service hosts, ports and names."
  value       = local.container_environment
}

output "container_secrets" {
  description = "Container secrets: variable name to Secrets Manager reference (<secret arn>:<json key>::)."
  value       = local.container_secrets
}

output "secret_arns" {
  description = "Secrets Manager secrets by service."
  value = merge(
    { database = aws_secretsmanager_secret.database.arn },
    var.cache.create ? { cache = aws_secretsmanager_secret.cache[0].arn } : {},
    var.search.create ? { search = aws_secretsmanager_secret.search[0].arn } : {},
    var.mq.create ? { mq = aws_secretsmanager_secret.mq[0].arn } : {},
  )
}

output "database_identifier" {
  description = "Aurora cluster or RDS instance identifier."
  value       = local.database_identifier
}

output "database_endpoint" {
  description = "Writer endpoint."
  value       = local.database_writer_endpoint
}

output "database_reader_endpoint" {
  description = "Reader endpoint (the instance address for RDS)."
  value       = local.database_reader_endpoint
}

output "cache_endpoints" {
  description = "Primary endpoint of each Valkey replication group."
  value       = { for name, group in aws_elasticache_replication_group.cache : name => group.primary_endpoint_address }
}

output "search_endpoint" {
  description = "OpenSearch domain endpoint, or null."
  value       = one(aws_opensearch_domain.search[*].endpoint)
}

output "search_domain_arn" {
  description = "OpenSearch domain ARN, or null."
  value       = one(aws_opensearch_domain.search[*].arn)
}

output "mq_endpoint" {
  description = "RabbitMQ AMQPS host, or null."
  value       = local.mq_host
}

output "mq_console_url" {
  description = "RabbitMQ management console URL, or null."
  value       = try(aws_mq_broker.mq[0].instances[0].console_url, null)
}
