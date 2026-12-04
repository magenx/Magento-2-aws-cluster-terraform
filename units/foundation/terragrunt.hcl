# Certificates, web ACL, alert topics, SES, the environment KMS key, and the IAM roles
# that later units name in resource policies. No dependencies.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//foundation"
}

locals {
  config = include.root.locals.config
}

inputs = {
  domain                    = local.config.domain
  subject_alternative_names = try(local.config.san, [])
  route53_zone_id           = try(local.config.route53_zone_id, null)
  alert_topics              = { for topic, settings in local.config.sns.topic : topic => settings.email }
  waf                       = try(local.config.waf, {})
  smtp_user                 = try(local.config.ses.smtp_user, true)
  ecs_services              = keys(local.config.ecs.container)
}
