////////////////////////////////////////////////////////[ RABBITMQ ]/////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Amazon MQ for RabbitMQ, private, AMQPS on 5671 (R3). Credentials in Secrets Manager (S3).
# B9: nothing here exists when mq.create is false (the old code ignored rabbitmq.create).
# # ---------------------------------------------------------------------------------------------------------------------#
resource "random_password" "mq" {
  count            = var.mq.create ? 1 : 0
  length           = 32
  override_special = "!#$%^*()-_+"
}

resource "aws_secretsmanager_secret" "mq" {
  count                   = var.mq.create ? 1 : 0
  name                    = "${local.name_prefix}/mq"
  description             = "${local.name_prefix}: RabbitMQ credentials"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "mq" {
  count     = var.mq.create ? 1 : 0
  secret_id = aws_secretsmanager_secret.mq[0].id
  secret_string = jsonencode({
    username = "magento"
    password = random_password.mq[0].result
  })
}

resource "aws_mq_configuration" "mq" {
  count          = var.mq.create ? 1 : 0
  name           = "${local.name_prefix}-rabbitmq"
  description    = "${local.name_prefix}: RabbitMQ configuration"
  engine_type    = "RabbitMQ"
  engine_version = var.mq.engine_version
  data           = "consumer_timeout = 1800000\n"
}

resource "aws_mq_broker" "mq" {
  count                      = var.mq.create ? 1 : 0
  broker_name                = "${local.name_prefix}-rabbitmq"
  engine_type                = "RabbitMQ"
  engine_version             = var.mq.engine_version
  host_instance_type         = var.mq.host_instance_type
  deployment_mode            = var.mq.deployment_mode
  subnet_ids                 = var.mq.deployment_mode == "SINGLE_INSTANCE" ? [var.network.primary_private_subnet_id] : var.network.private_subnet_ids
  security_groups            = [var.network.security_group_ids["mq"]]
  publicly_accessible        = false
  auto_minor_version_upgrade = true
  apply_immediately          = false

  user {
    username = "magento"
    password = random_password.mq[0].result
  }

  configuration {
    id       = aws_mq_configuration.mq[0].id
    revision = aws_mq_configuration.mq[0].latest_revision
  }

  encryption_options {
    use_aws_owned_key = false
    kms_key_id        = var.kms_key_arn
  }

  maintenance_window_start_time {
    day_of_week = var.mq.maintenance_window.day_of_week
    time_of_day = var.mq.maintenance_window.time_of_day
    time_zone   = var.mq.maintenance_window.time_zone
  }

  logs {
    general = var.mq.general_logs
  }
}

locals {
  # amqps://b-....mq.<region>.amazonaws.com:5671
  mq_host = var.mq.create ? trimsuffix(trimprefix(aws_mq_broker.mq[0].instances[0].endpoints[0], "amqps://"), ":5671") : null
}
