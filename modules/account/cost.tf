/////////////////////////////////////////////////////[ COST ALERTS ]///////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Account budget and cost anomaly alerts, sent to an encrypted SNS topic with email subscribers.
# One per account: Cost Explorer allows a single SERVICE anomaly monitor per account.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  cost_publishers = ["budgets.amazonaws.com", "costalerts.amazonaws.com"]
}

data "aws_iam_policy_document" "alerts_key" {
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = [local.account_root]
    }
  }

  statement {
    sid       = "CostServicesPublish"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = local.cost_publishers
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  # The security alert topic (audit.tf) shares this key.
  dynamic "statement" {
    for_each = var.audit.access_analyzer ? [1] : []
    content {
      sid       = "EventBridgePublish"
      actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
      resources = ["*"]
      principals {
        type        = "Service"
        identifiers = ["events.amazonaws.com"]
      }
      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [local.account_id]
      }
    }
  }
}

resource "aws_kms_key" "alerts" {
  description             = "${var.name}: cost and security alert topic encryption"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.alerts_key.json
}

resource "aws_kms_alias" "alerts" {
  name          = "alias/${var.name}-cost-alerts"
  target_key_id = aws_kms_key.alerts.key_id
}

resource "aws_sns_topic" "cost" {
  name              = "${var.name}-cost-alerts"
  kms_master_key_id = aws_kms_alias.alerts.name
}

data "aws_iam_policy_document" "cost_topic" {
  statement {
    sid       = "CostServicesPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.cost.arn]
    principals {
      type        = "Service"
      identifiers = local.cost_publishers
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "cost" {
  arn    = aws_sns_topic.cost.arn
  policy = data.aws_iam_policy_document.cost_topic.json
}

resource "aws_sns_topic_subscription" "cost_email" {
  for_each  = toset(var.alert_emails)
  topic_arn = aws_sns_topic.cost.arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_budgets_budget" "account" {
  name         = "${var.name}-account-monthly-forecast"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_limit_amount)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = toset(["25", "50", "75", "100", "125", "150"])
    content {
      comparison_operator       = "GREATER_THAN"
      threshold                 = tonumber(notification.value)
      threshold_type            = "PERCENTAGE"
      notification_type         = "FORECASTED"
      subscriber_sns_topic_arns = [aws_sns_topic.cost.arn]
    }
  }

  depends_on = [aws_sns_topic_policy.cost]
}

resource "aws_ce_anomaly_monitor" "services" {
  name              = "${var.name}-cost-anomaly-services"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

resource "aws_ce_anomaly_subscription" "services" {
  name             = "${var.name}-cost-anomaly-alert"
  frequency        = "IMMEDIATE"
  monitor_arn_list = [aws_ce_anomaly_monitor.services.arn]

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_PERCENTAGE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = [tostring(var.cost_anomaly_threshold_percent)]
    }
  }

  subscriber {
    type    = "SNS"
    address = aws_sns_topic.cost.arn
  }

  depends_on = [aws_sns_topic_policy.cost]
}
