# Internal ALB, CloudFront with the web ACL, the media bucket policy and DNS records.
# The certificates from foundation must be issued first: with route53_zone_id that happens during the foundation
# apply; without it, add the certificate_validation_records by hand and wait.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//edge"
}

locals {
  config = include.root.locals.config
}

# Mocks let validate and plan run before the dependencies are applied.
dependency "foundation" {
  config_path = "../foundation"

  mock_outputs = {
    certificate_arn            = "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000000"
    cloudfront_certificate_arn = "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000000"
    web_acl_arn                = "arn:aws:wafv2:us-east-1:000000000000:global/webacl/mock/00000000-0000-0000-0000-000000000000"
    alert_topic_arns           = { devops = "arn:aws:sns:us-east-1:000000000000:mock-devops" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    vpc_id             = "vpc-00000000000000000"
    private_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"]
    security_group_ids = { alb = "sg-00000000000000001" }
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

dependency "storage" {
  config_path = "../storage"

  mock_outputs = {
    bucket_names                 = { media = "mock-media", logs = "mock-logs" }
    bucket_arns                  = { media = "arn:aws:s3:::mock-media" }
    bucket_regional_domain_names = { media = "mock-media.s3.us-east-1.amazonaws.com" }
    logs_bucket_domain_name      = "mock-logs.s3.amazonaws.com"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

inputs = {
  domain          = local.config.domain
  aliases         = distinct(flatten(local.config.aliases))
  route53_zone_id = try(local.config.route53_zone_id, null)
  alb             = try(local.config.alb, {})
  cloudfront      = try(local.config.cloudfront, {})

  certificate_arn            = dependency.foundation.outputs.certificate_arn
  cloudfront_certificate_arn = dependency.foundation.outputs.cloudfront_certificate_arn
  web_acl_arn                = dependency.foundation.outputs.web_acl_arn
  alarm_topic_arn            = dependency.foundation.outputs.alert_topic_arns["devops"]
  network = {
    vpc_id                = dependency.network.outputs.vpc_id
    private_subnet_ids    = dependency.network.outputs.private_subnet_ids
    alb_security_group_id = dependency.network.outputs.security_group_ids["alb"]
  }
  media_bucket = {
    name                 = dependency.storage.outputs.bucket_names["media"]
    arn                  = dependency.storage.outputs.bucket_arns["media"]
    regional_domain_name = dependency.storage.outputs.bucket_regional_domain_names["media"]
  }
  logs_bucket = {
    name        = dependency.storage.outputs.bucket_names["logs"]
    domain_name = dependency.storage.outputs.logs_bucket_domain_name
  }
}
