# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/data.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_rds_engine_version" {
    defaults = { version_actual = "8.0.mysql_aurora.3.10.1", parameter_group_family = "aurora-mysql8.0" }
  }
  mock_resource "aws_secretsmanager_secret" {
    defaults = { arn = "arn:aws:secretsmanager:eu-west-1:111111111111:secret:mock-AbCdEf" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:eu-west-1:111111111111:log-group:mock" }
  }
  mock_resource "aws_rds_cluster" {
    defaults = {
      endpoint        = "magenx-cloud-developer-database.cluster-x.eu-west-1.rds.amazonaws.com"
      reader_endpoint = "magenx-cloud-developer-database.cluster-ro-x.eu-west-1.rds.amazonaws.com"
    }
  }
  mock_resource "aws_db_instance" {
    defaults = { address = "magenx-cloud-developer-database.x.eu-west-1.rds.amazonaws.com" }
  }
  mock_resource "aws_elasticache_replication_group" {
    defaults = { primary_endpoint_address = "master.mock.x.euw1.cache.amazonaws.com" }
  }
  mock_resource "aws_opensearch_domain" {
    defaults = { endpoint = "vpc-magenx-cloud-developer-x.eu-west-1.es.amazonaws.com" }
  }
  mock_resource "aws_mq_broker" {
    defaults = {
      instances = [{
        console_url = "https://b-x.mq.eu-west-1.on.aws"
        endpoints   = ["amqps://b-x.mq.eu-west-1.on.aws:5671"]
        ip_address  = ""
      }]
    }
  }
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  database = {
    database_name   = "magenx"
    master_username = "magenx"
    autoscaling     = { enabled = true, min = 1, max = 2 }
    alarms = {
      cpu = { metric_name = "CPUUtilization", comparison_operator = "GreaterThanThreshold", statistic = "Average", threshold = 80 }
    }
  }
  cache = {
    create = true
    clusters = {
      session = {}
      cache   = { num_cache_clusters = 2 }
    }
    alarms = {
      cpu = { metric_name = "EngineCPUUtilization", comparison_operator = "GreaterThanThreshold", statistic = "Average", threshold = 80 }
    }
  }
  search = {
    create = true
    alarms = {
      red = { metric_name = "ClusterStatus.red", comparison_operator = "GreaterThanThreshold", statistic = "Maximum", threshold = 0 }
    }
  }
  mq              = { create = true }
  kms_key_arn     = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000"
  alarm_topic_arn = "arn:aws:sns:eu-west-1:111111111111:magenx-cloud-developer-devops"
  network = {
    private_subnet_ids         = ["subnet-a", "subnet-b"]
    primary_private_subnet_id  = "subnet-a"
    primary_az                 = "eu-west-1a"
    database_subnet_group_name = "magenx-cloud-developer-database"
    security_group_ids = {
      database = "sg-database"
      cache    = "sg-cache"
      search   = "sg-search"
      mq       = "sg-mq"
    }
  }
}

run "aurora_and_all_services" {
  command = apply

  assert {
    condition     = length(aws_rds_cluster.aurora) == 1 && length(aws_db_instance.mysql) == 0
    error_message = "engine aurora-mysql builds an Aurora cluster and no RDS instance."
  }
  assert {
    condition     = aws_rds_cluster.aurora[0].storage_encrypted && aws_rds_cluster.aurora[0].deletion_protection && !aws_rds_cluster.aurora[0].skip_final_snapshot
    error_message = "S11: encrypted, deletion protection and a final snapshot by default."
  }
  assert {
    condition     = aws_rds_cluster.aurora[0].engine_version == "8.0.mysql_aurora.3.10.1"
    error_message = "A major engine_version resolves to the default minor."
  }
  assert {
    condition     = keys(aws_rds_cluster_instance.aurora) == ["writer"] && aws_rds_cluster_instance.aurora["writer"].availability_zone == "eu-west-1a"
    error_message = "Single-AZ: one writer in the primary AZ; autoscaling adds readers."
  }
  assert {
    condition     = length(aws_appautoscaling_target.aurora_readers) == 1
    error_message = "Reader autoscaling follows database.autoscaling.enabled."
  }
  assert {
    condition = alltrue([
      for group in values(aws_elasticache_replication_group.cache) :
      group.transit_encryption_enabled && group.at_rest_encryption_enabled && group.auth_token != null
    ])
    error_message = "S3: Valkey encrypts in transit and at rest, with an auth token."
  }
  assert {
    condition     = toset(aws_elasticache_subnet_group.cache[0].subnet_ids) == toset(["subnet-a"])
    error_message = "Single-AZ cache uses the primary subnet."
  }
  assert {
    condition     = aws_opensearch_domain.search[0].domain_name == "magenx-cloud-developer"
    error_message = "The OpenSearch domain is named after name_prefix."
  }
  assert {
    condition     = one(aws_opensearch_domain.search[0].advanced_security_options).enabled && one(aws_opensearch_domain.search[0].domain_endpoint_options).enforce_https
    error_message = "OpenSearch uses fine-grained access control and HTTPS only."
  }
  assert {
    condition     = one(aws_mq_broker.mq[0].encryption_options).kms_key_id == var.kms_key_arn && !aws_mq_broker.mq[0].publicly_accessible
    error_message = "RabbitMQ is private and encrypted with the environment key."
  }
  assert {
    condition     = output.mq_endpoint == "b-x.mq.eu-west-1.on.aws"
    error_message = "mq_endpoint drops the scheme and port."
  }
  assert {
    condition = toset(keys(aws_cloudwatch_metric_alarm.data)) == toset([
      "database-writer-cpu", "cache-session-001-cpu", "cache-cache-001-cpu", "cache-cache-002-cpu", "search-red",
    ])
    error_message = "R14: one alarm per instance, node and domain."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.data["cache-cache-002-cpu"].dimensions == tomap({ CacheClusterId = "magenx-cloud-developer-cache-002" })
    error_message = "R14: ElastiCache alarms use the node id."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.data["search-red"].dimensions == tomap({ DomainName = "magenx-cloud-developer", ClientId = "111111111111" })
    error_message = "R14: OpenSearch alarms need DomainName and ClientId."
  }
  assert {
    condition     = output.container_environment["MARIADB_HOST"] == "magenx-cloud-developer-database.cluster-x.eu-west-1.rds.amazonaws.com"
    error_message = "MARIADB_HOST is the cluster writer endpoint."
  }
  assert {
    condition = toset(keys(output.container_environment)) == toset([
      "MARIADB_HOST", "MARIADB_READER_HOST", "MARIADB_PORT", "MARIADB_DATABASE", "VALKEY_SESSION_HOST", "VALKEY_CACHE_HOST", "VALKEY_PORT", "VALKEY_TLS",
      "OPENSEARCH_HOST", "OPENSEARCH_PORT", "OPENSEARCH_TLS", "RABBITMQ_HOST", "RABBITMQ_PORT", "RABBITMQ_VHOST", "RABBITMQ_SSL",
    ])
    error_message = "R6: every created service has its environment variables."
  }
  assert {
    condition     = output.container_secrets["MARIADB_PASSWORD"] == "arn:aws:secretsmanager:eu-west-1:111111111111:secret:mock-AbCdEf:password::"
    error_message = "Secrets are Secrets Manager references with a JSON key."
  }
  assert {
    condition = toset(keys(output.container_secrets)) == toset([
      "MARIADB_USER", "MARIADB_PASSWORD", "CRYPT_KEY", "GRAPHQL_ID_SALT", "VALKEY_PASSWORD",
      "OPENSEARCH_USER", "OPENSEARCH_PASSWORD", "RABBITMQ_USER", "RABBITMQ_PASSWORD",
    ])
    error_message = "R6: every created service has its secrets, with the names the images read."
  }
  assert {
    condition     = aws_secretsmanager_secret.magento.name == "magenx-cloud-developer/magento" && alltrue([for key in values(random_password.magento) : key.length == 32 && !key.special])
    error_message = "The Magento keys are 32 characters without specials, in their own secret."
  }
}

run "rds_mysql_multi_az" {
  command = apply

  variables {
    database = {
      engine          = "mysql"
      engine_version  = "8.4"
      database_name   = "magenx"
      master_username = "magenx"
      multi_az        = true
      alarms = {
        cpu = { metric_name = "CPUUtilization", comparison_operator = "GreaterThanThreshold", statistic = "Average", threshold = 80 }
      }
    }
  }

  assert {
    condition     = length(aws_rds_cluster.aurora) == 0 && length(aws_db_instance.mysql) == 1
    error_message = "engine mysql builds one RDS instance and no Aurora cluster."
  }
  assert {
    condition     = aws_db_instance.mysql[0].multi_az && aws_db_instance.mysql[0].engine_version == "8.0.mysql_aurora.3.10.1"
    error_message = "Multi-AZ RDS on the resolved engine version."
  }
  assert {
    condition     = output.database_endpoint == output.database_reader_endpoint
    error_message = "RDS has one endpoint for reads and writes."
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.data["database-instance-cpu"].dimensions == tomap({ DBInstanceIdentifier = "magenx-cloud-developer-database" })
    error_message = "R14: RDS alarms use the instance identifier."
  }
}

run "services_off" {
  command = apply

  variables {
    cache  = { create = false }
    search = { create = false }
    mq     = { create = false }
  }

  assert {
    condition     = length(aws_elasticache_replication_group.cache) == 0 && length(aws_opensearch_domain.search) == 0 && length(aws_mq_broker.mq) == 0
    error_message = "B9: create = false builds nothing for that service."
  }
  assert {
    condition     = length(aws_secretsmanager_secret.cache) + length(aws_secretsmanager_secret.search) + length(aws_secretsmanager_secret.mq) == 0
    error_message = "B9: no secrets for services that do not exist."
  }
  assert {
    condition     = toset(keys(output.container_environment)) == toset(["MARIADB_HOST", "MARIADB_READER_HOST", "MARIADB_PORT", "MARIADB_DATABASE"])
    error_message = "R6: no host variables for services that do not exist."
  }
  assert {
    condition     = output.search_endpoint == null && output.mq_endpoint == null
    error_message = "Endpoints of absent services are null."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    database = {
      engine          = "postgres"
      database_name   = "1magenx"
      master_username = "magenx"
    }
    cache = {
      create   = true
      multi_az = true
      clusters = { session = {} }
    }
    mq = { create = true, deployment_mode = "ACTIVE_STANDBY_MULTI_AZ" }
  }

  expect_failures = [var.database, var.cache, var.mq]
}
