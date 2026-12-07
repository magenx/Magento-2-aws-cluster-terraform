/////////////////////////////////////////////////////////[ ALERT TOPICS ]/////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Encrypted SNS topics with email subscribers. One subscription per topic and address (B10: the old module keyed
# every subscription "email", so a second address on a topic failed).
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  alert_subscriptions = merge([
    for topic, emails in var.alert_topics : {
      for email in emails : "${topic}/${email}" => { topic = topic, email = email }
    }
  ]...)
}

resource "aws_sns_topic" "alerts" {
  for_each          = var.alert_topics
  name              = "${local.name_prefix}-${each.key}"
  kms_master_key_id = aws_kms_key.environment.arn
}

data "aws_iam_policy_document" "alerts" {
  for_each = var.alert_topics

  statement {
    sid       = "AccountPublish"
    actions   = ["SNS:Publish", "SNS:GetTopicAttributes", "SNS:Subscribe"]
    resources = [aws_sns_topic.alerts[each.key].arn]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "ServicesPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.alerts[each.key].arn]
    principals {
      type = "Service"
      identifiers = [
        "cloudwatch.amazonaws.com",
        "codestar-notifications.amazonaws.com",
        "events.amazonaws.com",
      ]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  for_each = var.alert_topics
  arn      = aws_sns_topic.alerts[each.key].arn
  policy   = data.aws_iam_policy_document.alerts[each.key].json
}

resource "aws_sns_topic_subscription" "alerts" {
  for_each  = local.alert_subscriptions
  topic_arn = aws_sns_topic.alerts[each.value.topic].arn
  protocol  = "email"
  endpoint  = each.value.email
}
