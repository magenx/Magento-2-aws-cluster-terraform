////////////////////////////////////////////////////////[ WEB ACL ]///////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# CloudFront web ACL (us-east-1). The edge unit attaches it to the distribution (S1).
# Rule order: allowed IPs, blocked IPs, blocked countries, rate limit per IP, AWS managed rules.
# Logs go to CloudWatch in us-east-1, with the authorization and cookie headers redacted.
# # ---------------------------------------------------------------------------------------------------------------------#
locals {
  waf_ip_sets = {
    allowed = { action = "allow", priority = 0, addresses = var.waf.whitelist_ip }
    blocked = { action = "block", priority = 1, addresses = var.waf.blacklist_ip }
  }
  waf_managed_rule_groups = {
    AWSManagedRulesCommonRuleSet          = 4
    AWSManagedRulesAmazonIpReputationList = 5
    AWSManagedRulesKnownBadInputsRuleSet  = 6
    AWSManagedRulesSQLiRuleSet            = 7
  }
}

resource "aws_wafv2_ip_set" "this" {
  for_each           = local.waf_ip_sets
  provider           = aws.us-east-1
  name               = "${local.name_prefix}-${each.key}-ips"
  description        = "${local.name_prefix}: ${each.key} IPv4 ranges"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = each.value.addresses
}

resource "aws_wafv2_web_acl" "cloudfront" {
  provider    = aws.us-east-1
  name        = "${local.name_prefix}-cloudfront"
  description = "${local.name_prefix}: CloudFront web ACL"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = local.waf_ip_sets
    content {
      name     = "${rule.key}-ips"
      priority = rule.value.priority
      action {
        dynamic "allow" {
          for_each = rule.value.action == "allow" ? [1] : []
          content {}
        }
        dynamic "block" {
          for_each = rule.value.action == "block" ? [1] : []
          content {}
        }
      }
      statement {
        ip_set_reference_statement {
          arn = aws_wafv2_ip_set.this[rule.key].arn
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.name_prefix}-${rule.key}-ips"
        sampled_requests_enabled   = true
      }
    }
  }

  dynamic "rule" {
    for_each = length(var.waf.restricted_countries) > 0 ? [1] : []
    content {
      name     = "blocked-countries"
      priority = 2
      action {
        block {}
      }
      statement {
        geo_match_statement {
          country_codes = var.waf.restricted_countries
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.name_prefix}-blocked-countries"
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit"
    priority = 3
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit                 = var.waf.rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 120
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name_prefix}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rule_groups
    content {
      name     = rule.key
      priority = rule.value
      override_action {
        none {}
      }
      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.name_prefix}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name_prefix}-cloudfront"
    sampled_requests_enabled   = true
  }
}

# The environment key is regional, so this us-east-1 log group keeps the default encryption.
#trivy:ignore:AWS-0017
resource "aws_cloudwatch_log_group" "waf" {
  provider          = aws.us-east-1
  name              = "aws-waf-logs-${local.name_prefix}"
  retention_in_days = var.waf.log_retention_days
}

resource "aws_wafv2_web_acl_logging_configuration" "cloudfront" {
  provider                = aws.us-east-1
  resource_arn            = aws_wafv2_web_acl.cloudfront.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
}
