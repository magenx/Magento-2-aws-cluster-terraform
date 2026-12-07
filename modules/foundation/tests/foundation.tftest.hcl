# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/foundation.
# Apply runs use the mocked provider; nothing is created.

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
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:eu-west-1:111111111111:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:eu-west-1:111111111111:mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock" }
  }
  mock_resource "aws_sesv2_email_identity" {
    defaults = { arn = "arn:aws:ses:eu-west-1:111111111111:identity/example.com" }
  }
  mock_resource "aws_sesv2_configuration_set" {
    defaults = { arn = "arn:aws:ses:eu-west-1:111111111111:configuration-set/mock" }
  }
}

mock_provider "aws" {
  alias = "us-east-1"
  mock_resource "aws_wafv2_ip_set" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:111111111111:global/ipset/mock/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:111111111111:global/webacl/mock/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:111111111111:log-group:aws-waf-logs-mock" }
  }
}

variables {
  project                   = "magenx-cloud"
  environment               = "developer"
  domain                    = "example.com"
  subject_alternative_names = ["*.example.com"]
  alert_topics = {
    devops   = ["ops@example.com", "oncall@example.com"]
    security = ["security@example.com"]
  }
  waf = {
    restricted_countries = ["CN"]
    whitelist_ip         = ["192.0.2.0/24"]
  }
  ecs_services = ["backend", "varnish"]
}

run "defaults" {
  command = apply

  assert {
    condition     = local.name_prefix == "magenx-cloud-developer"
    error_message = "Names start with <project>-<environment>."
  }
  assert {
    condition = toset(keys(aws_sns_topic_subscription.alerts)) == toset([
      "devops/ops@example.com", "devops/oncall@example.com", "security/security@example.com",
    ])
    error_message = "B10: one subscription per topic and address."
  }
  assert {
    condition     = aws_sns_topic.alerts["devops"].name == "magenx-cloud-developer-devops"
    error_message = "Topic names include the environment."
  }
  assert {
    condition     = length(aws_acm_certificate.cloudfront) == 1 && aws_acm_certificate.regional.validation_method == "DNS"
    error_message = "Outside us-east-1, CloudFront gets its own certificate."
  }
  assert {
    condition     = length(aws_route53_record.certificate_validation) == 0 && length(aws_acm_certificate_validation.regional) == 0
    error_message = "Without a hosted zone, no records and no wait for validation."
  }
  assert {
    condition     = aws_wafv2_web_acl.cloudfront.scope == "CLOUDFRONT" && length(aws_wafv2_web_acl.cloudfront.rule) == 8
    error_message = "Web ACL: two IP sets, countries, rate limit, four managed rule groups."
  }
  assert {
    condition     = aws_cloudwatch_log_group.waf.name == "aws-waf-logs-magenx-cloud-developer" && length(aws_wafv2_web_acl_logging_configuration.cloudfront.redacted_fields) == 2
    error_message = "S2: WAF logs to an aws-waf-logs- group with the authorization and cookie headers redacted."
  }
  assert {
    condition     = toset(keys(aws_iam_role.ecs_task)) == toset(["backend", "varnish"]) && aws_iam_role.ecs_task["backend"].name == "magenx-cloud-developer-backend-task"
    error_message = "One task role per service."
  }
  assert {
    condition     = aws_iam_role.ecs_execution["varnish"].name == "magenx-cloud-developer-varnish-execution"
    error_message = "One execution role per service."
  }
  assert {
    condition     = aws_iam_user.smtp[0].name == "magenx-cloud-developer-ses-smtp" && aws_secretsmanager_secret.smtp[0].name == "magenx-cloud-developer/ses-smtp"
    error_message = "SMTP credentials go to Secrets Manager."
  }
  assert {
    condition     = toset(one(data.aws_iam_policy_document.smtp.statement[0].condition).values) == toset(["*@example.com"])
    error_message = "S6: the SMTP user may send only from the domain."
  }
  assert {
    condition     = aws_kms_alias.environment.name == "alias/magenx-cloud-developer"
    error_message = "Environment key alias."
  }
}

run "us_east_1_with_zone_and_no_smtp" {
  command = apply

  variables {
    route53_zone_id = "Z0000000000000000000"
    smtp_user       = false
    waf             = {}
  }

  override_data {
    target = data.aws_region.current
    values = { region = "us-east-1" }
  }

  assert {
    condition     = length(aws_acm_certificate.cloudfront) == 0 && length(aws_acm_certificate_validation.cloudfront) == 0
    error_message = "In us-east-1 one certificate serves the ALB and CloudFront."
  }
  assert {
    condition     = length(aws_acm_certificate_validation.regional) == 1 && length(aws_route53_record.dkim) == 3
    error_message = "With a hosted zone, the records are created."
  }
  assert {
    condition     = length(aws_iam_user.smtp) == 0 && output.smtp_secret_arn == null
    error_message = "smtp_user = false creates no IAM user."
  }
  assert {
    condition     = length(aws_wafv2_web_acl.cloudfront.rule) == 7
    error_message = "No country rule without restricted countries."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    environment  = "a-very-long-environment-name"
    domain       = "Not A Domain"
    alert_topics = { security = ["not-an-email"] }
    waf          = { blacklist_ip = ["300.1.1.1/32"] }
    ecs_services = []
  }

  expect_failures = [var.environment, var.domain, var.alert_topics, var.waf, var.ecs_services]
}
