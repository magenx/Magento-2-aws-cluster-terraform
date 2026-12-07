///////////////////////////////////////////////////////////[ DATABASE ]//////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Aurora MySQL cluster or RDS MySQL instance, in the database subnets, reachable from the backend tasks only.
# The master password lives in Secrets Manager (S3); the state holds it too, encrypted by OpenTofu.
# RDS-managed rotation is not used: running tasks keep the password they started with, so a rotation would break
# them until a redeploy. A least-privilege application user is a follow-up (it needs SQL, not AWS APIs).
# engine_version may be a major version: the default minor of that major is used, and minor upgrades arrive as
# plan changes rather than as automatic upgrades (S11: deletion protection, final snapshot, retention from config).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  aurora = var.database.engine == "aurora-mysql"
  rds    = var.database.engine == "mysql"

  database_identifier = "${local.name_prefix}-database"
  aurora_instances    = local.aurora ? toset(var.database.multi_az ? ["writer", "reader"] : ["writer"]) : toset([])
  database_parameters = [for name, value in var.database.parameters : { name = name, value = tostring(value) }]
}

data "aws_rds_engine_version" "database" {
  engine       = var.database.engine
  version      = var.database.engine_version
  default_only = true
}

resource "random_password" "database" {
  length           = 32
  special          = true
  override_special = "!#$%^*()-_=+[]{}:?"
}

resource "aws_secretsmanager_secret" "database" {
  name                    = "${local.name_prefix}/database"
  description             = "${local.name_prefix}: MySQL master credentials"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "database" {
  secret_id = aws_secretsmanager_secret.database.id
  secret_string = jsonencode({
    username = var.database.master_username
    password = random_password.database.result
    database = var.database.database_name
  })
}

# ---- Monitoring role for enhanced monitoring --------------------------------------------------------------------------
data "aws_iam_policy_document" "rds_monitoring_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "rds_monitoring" {
  count              = var.database.monitoring_interval > 0 ? 1 : 0
  name               = "${local.name_prefix}-rds-monitoring"
  assume_role_policy = data.aws_iam_policy_document.rds_monitoring_trust.json
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  count      = length(aws_iam_role.rds_monitoring)
  role       = aws_iam_role.rds_monitoring[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# ---- Aurora MySQL -----------------------------------------------------------------------------------------------------
resource "aws_rds_cluster_parameter_group" "aurora" {
  count       = local.aurora ? 1 : 0
  name_prefix = "${local.database_identifier}-"
  family      = data.aws_rds_engine_version.database.parameter_group_family
  description = "${local.name_prefix}: Aurora cluster parameters"

  dynamic "parameter" {
    for_each = local.database_parameters
    content {
      name         = parameter.value.name
      value        = parameter.value.value
      apply_method = "pending-reboot"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_parameter_group" "database" {
  name_prefix = "${local.database_identifier}-"
  family      = data.aws_rds_engine_version.database.parameter_group_family
  description = "${local.name_prefix}: database instance parameters"

  dynamic "parameter" {
    for_each = local.database_parameters
    content {
      name         = parameter.value.name
      value        = parameter.value.value
      apply_method = "pending-reboot"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Deletion protection comes from config (default true); development environments turn it off.
#trivy:ignore:AWS-0343
resource "aws_rds_cluster" "aurora" {
  count                               = local.aurora ? 1 : 0
  cluster_identifier                  = local.database_identifier
  engine                              = var.database.engine
  engine_version                      = data.aws_rds_engine_version.database.version_actual
  database_name                       = var.database.database_name
  master_username                     = var.database.master_username
  master_password                     = random_password.database.result
  port                                = var.database.port
  db_subnet_group_name                = var.network.database_subnet_group_name
  vpc_security_group_ids              = [var.network.security_group_ids["database"]]
  db_cluster_parameter_group_name     = aws_rds_cluster_parameter_group.aurora[0].name
  storage_encrypted                   = true
  kms_key_id                          = var.kms_key_arn
  backup_retention_period             = var.database.backup_retention_period
  preferred_backup_window             = var.database.backup_window
  preferred_maintenance_window        = var.database.maintenance_window
  deletion_protection                 = var.database.deletion_protection
  skip_final_snapshot                 = var.database.skip_final_snapshot
  final_snapshot_identifier           = var.database.skip_final_snapshot ? null : "${local.database_identifier}-final"
  copy_tags_to_snapshot               = true
  enabled_cloudwatch_logs_exports     = var.database.cloudwatch_logs_exports
  apply_immediately                   = var.database.apply_immediately
  iam_database_authentication_enabled = false
}

# One writer, plus a fixed reader in multi_az. Autoscaling adds readers between min and max.
resource "aws_rds_cluster_instance" "aurora" {
  for_each                              = local.aurora_instances
  identifier                            = "${local.database_identifier}-${each.key}"
  cluster_identifier                    = aws_rds_cluster.aurora[0].id
  engine                                = aws_rds_cluster.aurora[0].engine
  engine_version                        = aws_rds_cluster.aurora[0].engine_version
  instance_class                        = var.database.instance_class
  db_parameter_group_name               = aws_db_parameter_group.database.name
  availability_zone                     = var.database.multi_az ? null : var.network.primary_az
  promotion_tier                        = each.key == "writer" ? 0 : 1
  publicly_accessible                   = false
  auto_minor_version_upgrade            = false
  monitoring_interval                   = var.database.monitoring_interval
  monitoring_role_arn                   = one(aws_iam_role.rds_monitoring[*].arn)
  performance_insights_enabled          = var.database.performance_insights
  performance_insights_kms_key_id       = var.database.performance_insights ? var.kms_key_arn : null
  performance_insights_retention_period = var.database.performance_insights ? var.database.performance_insights_retention_period : null
  apply_immediately                     = var.database.apply_immediately
}

resource "aws_appautoscaling_target" "aurora_readers" {
  count              = local.aurora && var.database.autoscaling.enabled ? 1 : 0
  service_namespace  = "rds"
  scalable_dimension = "rds:cluster:ReadReplicaCount"
  resource_id        = "cluster:${aws_rds_cluster.aurora[0].id}"
  min_capacity       = var.database.autoscaling.min
  max_capacity       = var.database.autoscaling.max

  depends_on = [aws_rds_cluster_instance.aurora]
}

resource "aws_appautoscaling_policy" "aurora_readers" {
  count              = length(aws_appautoscaling_target.aurora_readers)
  name               = "${local.database_identifier}-readers-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.aurora_readers[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.aurora_readers[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.aurora_readers[0].resource_id

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "RDSReaderAverageCPUUtilization"
    }
    target_value       = 70
    scale_in_cooldown  = 300
    scale_out_cooldown = 300
  }
}

# ---- RDS MySQL --------------------------------------------------------------------------------------------------------
# Deletion protection and Performance Insights come from config (both default true).
#trivy:ignore:AWS-0177
#trivy:ignore:AWS-0133
resource "aws_db_instance" "mysql" {
  count                                 = local.rds ? 1 : 0
  identifier                            = local.database_identifier
  engine                                = var.database.engine
  engine_version                        = data.aws_rds_engine_version.database.version_actual
  instance_class                        = var.database.instance_class
  allocated_storage                     = var.database.allocated_storage
  max_allocated_storage                 = var.database.max_allocated_storage
  storage_type                          = "gp3"
  storage_encrypted                     = true
  kms_key_id                            = var.kms_key_arn
  db_name                               = var.database.database_name
  username                              = var.database.master_username
  password                              = random_password.database.result
  port                                  = var.database.port
  db_subnet_group_name                  = var.network.database_subnet_group_name
  vpc_security_group_ids                = [var.network.security_group_ids["database"]]
  parameter_group_name                  = aws_db_parameter_group.database.name
  multi_az                              = var.database.multi_az
  availability_zone                     = var.database.multi_az ? null : var.network.primary_az
  publicly_accessible                   = false
  auto_minor_version_upgrade            = false
  backup_retention_period               = var.database.backup_retention_period
  backup_window                         = var.database.backup_window
  maintenance_window                    = var.database.maintenance_window
  deletion_protection                   = var.database.deletion_protection
  skip_final_snapshot                   = var.database.skip_final_snapshot
  final_snapshot_identifier             = var.database.skip_final_snapshot ? null : "${local.database_identifier}-final"
  copy_tags_to_snapshot                 = true
  enabled_cloudwatch_logs_exports       = var.database.cloudwatch_logs_exports
  monitoring_interval                   = var.database.monitoring_interval
  monitoring_role_arn                   = one(aws_iam_role.rds_monitoring[*].arn)
  performance_insights_enabled          = var.database.performance_insights
  performance_insights_kms_key_id       = var.database.performance_insights ? var.kms_key_arn : null
  performance_insights_retention_period = var.database.performance_insights ? var.database.performance_insights_retention_period : null
  apply_immediately                     = var.database.apply_immediately
}

locals {
  database_writer_endpoint = local.aurora ? aws_rds_cluster.aurora[0].endpoint : aws_db_instance.mysql[0].address
  database_reader_endpoint = local.aurora ? aws_rds_cluster.aurora[0].reader_endpoint : aws_db_instance.mysql[0].address
}
