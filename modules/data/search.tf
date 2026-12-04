//////////////////////////////////////////////////////////[ OPENSEARCH ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# OpenSearch domain in the private subnets. Fine-grained access control with an internal master user whose
# credentials live in Secrets Manager (S3). The domain policy admits this account; the master user does the rest.
# Logs go to encrypted log groups. B9: nothing here exists when search.create is false.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  search_domain = local.name_prefix # 28 characters at most: name_prefix is 24 or fewer
  search_logs   = var.search.create ? toset(["INDEX_SLOW_LOGS", "SEARCH_SLOW_LOGS", "ES_APPLICATION_LOGS"]) : toset([])
}

resource "random_password" "search" {
  count            = var.search.create ? 1 : 0
  length           = 32
  min_lower        = 1
  min_upper        = 1
  min_numeric      = 1
  min_special      = 1
  override_special = "!#$%^*()-_=+"
}

resource "aws_secretsmanager_secret" "search" {
  count                   = var.search.create ? 1 : 0
  name                    = "${local.name_prefix}/search"
  description             = "${local.name_prefix}: OpenSearch master user"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "search" {
  count     = var.search.create ? 1 : 0
  secret_id = aws_secretsmanager_secret.search[0].id
  secret_string = jsonencode({
    username = "magento"
    password = random_password.search[0].result
  })
}

resource "aws_cloudwatch_log_group" "search" {
  for_each          = local.search_logs
  name              = "/aws/opensearch/${local.search_domain}/${lower(each.key)}"
  retention_in_days = 30
  kms_key_id        = var.kms_key_arn
}

data "aws_iam_policy_document" "search_logs" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [for group in aws_cloudwatch_log_group.search : "${group.arn}:*"]
    principals {
      type        = "Service"
      identifiers = ["es.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "search" {
  count           = var.search.create ? 1 : 0
  policy_name     = "${local.name_prefix}-opensearch"
  policy_document = data.aws_iam_policy_document.search_logs.json
}

data "aws_iam_policy_document" "search_access" {
  statement {
    actions   = ["es:ESHttp*"]
    resources = ["arn:${local.partition}:es:${local.region}:${local.account_id}:domain/${local.search_domain}/*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }
}

resource "aws_opensearch_domain" "search" {
  count           = var.search.create ? 1 : 0
  domain_name     = local.search_domain
  engine_version  = var.search.engine_version
  access_policies = data.aws_iam_policy_document.search_access.json

  cluster_config {
    instance_type            = var.search.instance_type
    instance_count           = var.search.instance_count
    dedicated_master_enabled = var.search.dedicated_master.enabled
    dedicated_master_type    = var.search.dedicated_master.enabled ? var.search.dedicated_master.type : null
    dedicated_master_count   = var.search.dedicated_master.enabled ? var.search.dedicated_master.count : null
    zone_awareness_enabled   = var.search.multi_az

    dynamic "zone_awareness_config" {
      for_each = var.search.multi_az ? [1] : []
      content {
        availability_zone_count = min(length(var.network.private_subnet_ids), 3)
      }
    }
  }

  vpc_options {
    subnet_ids         = var.search.multi_az ? slice(var.network.private_subnet_ids, 0, min(length(var.network.private_subnet_ids), 3)) : [var.network.primary_private_subnet_id]
    security_group_ids = [var.network.security_group_ids["search"]]
  }

  ebs_options {
    ebs_enabled = true
    volume_type = var.search.volume_type
    volume_size = var.search.volume_size
  }

  encrypt_at_rest {
    enabled    = true
    kms_key_id = var.kms_key_arn
  }

  node_to_node_encryption {
    enabled = true
  }

  domain_endpoint_options {
    enforce_https       = true
    tls_security_policy = var.search.tls_security_policy
  }

  advanced_security_options {
    enabled                        = true
    anonymous_auth_enabled         = false
    internal_user_database_enabled = true
    master_user_options {
      master_user_name     = "magento"
      master_user_password = random_password.search[0].result
    }
  }

  advanced_options = {
    "rest.action.multi.allow_explicit_index" = "true"
  }

  auto_tune_options {
    desired_state       = var.search.auto_tune ? "ENABLED" : "DISABLED"
    rollback_on_disable = "NO_ROLLBACK"
  }

  software_update_options {
    auto_software_update_enabled = var.search.auto_software_update
  }

  dynamic "log_publishing_options" {
    for_each = aws_cloudwatch_log_group.search
    content {
      log_type                 = log_publishing_options.key
      cloudwatch_log_group_arn = log_publishing_options.value.arn
    }
  }

  depends_on = [aws_cloudwatch_log_resource_policy.search]
}
