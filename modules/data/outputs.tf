# # ---------------------------------------------------------------------------------------------------------------------#
# What the compute unit hands to the containers (R6). Only services that exist appear, so a task never starts with
# an empty host. Plain settings go in container_environment; credentials go in container_secrets as Secrets Manager
# references (secret ARN plus JSON key) that ECS resolves at start. The old code put every value, passwords included,
# in plain String SSM parameters.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  # Names follow the container images (MARIADB_*, VALKEY_*, OPENSEARCH_*, RABBITMQ_*), so the same images run here
  # and in the compose stack. Every AWS endpoint is TLS only.
  container_environment = merge(
    {
      MARIADB_HOST        = local.database_writer_endpoint
      MARIADB_READER_HOST = local.database_reader_endpoint
      MARIADB_PORT        = tostring(var.database.port)
      MARIADB_DATABASE    = var.database.database_name
    },
    { for name, group in aws_elasticache_replication_group.cache : "VALKEY_${upper(name)}_HOST" => group.primary_endpoint_address },
    length(local.cache_clusters) > 0 ? { VALKEY_PORT = "6379", VALKEY_TLS = "true" } : {},
    var.search.create ? { OPENSEARCH_HOST = aws_opensearch_domain.search[0].endpoint, OPENSEARCH_PORT = "443", OPENSEARCH_TLS = "true" } : {},
    var.mq.create ? { RABBITMQ_HOST = local.mq_host, RABBITMQ_PORT = "5671", RABBITMQ_VHOST = "/", RABBITMQ_SSL = "true" } : {},
  )

  container_secrets = merge(
    {
      MARIADB_USER     = "${aws_secretsmanager_secret.database.arn}:username::"
      MARIADB_PASSWORD = "${aws_secretsmanager_secret.database.arn}:password::"
      CRYPT_KEY        = "${aws_secretsmanager_secret.magento.arn}:crypt_key::"
      GRAPHQL_ID_SALT  = "${aws_secretsmanager_secret.magento.arn}:graphql_id_salt::"
    },
    var.cache.create ? { VALKEY_PASSWORD = "${aws_secretsmanager_secret.cache[0].arn}:password::" } : {},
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
    { database = aws_secretsmanager_secret.database.arn, magento = aws_secretsmanager_secret.magento.arn },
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
