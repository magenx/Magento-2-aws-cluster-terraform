output "kms_key_arn" {
  description = "Environment KMS key for topics, secrets, log groups and queues."
  value       = aws_kms_key.environment.arn
}

output "alert_topic_arns" {
  description = "SNS topic ARN by topic name."
  value       = { for topic, resource in aws_sns_topic.alerts : topic => resource.arn }
}

output "certificate_arn" {
  description = "Certificate for the ALB, in this region."
  value       = aws_acm_certificate.regional.arn
}

output "cloudfront_certificate_arn" {
  description = "Certificate for CloudFront, in us-east-1."
  value       = local.separate_cloudfront_certificate ? aws_acm_certificate.cloudfront[0].arn : aws_acm_certificate.regional.arn
}

output "certificate_validation_records" {
  description = "DNS records that validate both certificates. Add them when route53_zone_id is not set."
  value       = distinct(values(local.certificate_validation_options))
}

output "dkim_records" {
  description = "CNAME records that enable DKIM for the SES identity. Add them when route53_zone_id is not set."
  value       = values(local.dkim_records)
}

output "web_acl_arn" {
  description = "CloudFront web ACL."
  value       = aws_wafv2_web_acl.cloudfront.arn
}

output "ses_identity_arn" {
  description = "SES domain identity."
  value       = aws_sesv2_email_identity.domain.arn
}

output "ses_configuration_set" {
  description = "SES configuration set name, for the X-SES-CONFIGURATION-SET header."
  value       = aws_sesv2_configuration_set.this.configuration_set_name
}

output "smtp_secret_arn" {
  description = "Secrets Manager secret with the SES SMTP host, port, username and password. Null without smtp_user."
  value       = one(aws_secretsmanager_secret.smtp[*].arn)
}

output "ecs_task_role_arns" {
  description = "ECS task role ARN by service."
  value       = { for service, role in aws_iam_role.ecs_task : service => role.arn }
}

output "ecs_task_role_names" {
  description = "ECS task role name by service, for units that attach permissions."
  value       = { for service, role in aws_iam_role.ecs_task : service => role.name }
}

output "ecs_execution_role_arns" {
  description = "ECS task execution role ARN by service."
  value       = { for service, role in aws_iam_role.ecs_execution : service => role.arn }
}

output "ecs_execution_role_names" {
  description = "ECS task execution role name by service, for units that attach permissions."
  value       = { for service, role in aws_iam_role.ecs_execution : service => role.name }
}

output "codebuild_role_arn" {
  description = "Role of the release CodeBuild project."
  value       = aws_iam_role.codebuild.arn
}

output "codebuild_role_name" {
  description = "Name of the release CodeBuild role, for units that attach permissions."
  value       = aws_iam_role.codebuild.name
}

output "ssm_automation_role_arn" {
  description = "Role of the release automation document."
  value       = aws_iam_role.ssm_automation.arn
}

output "ssm_automation_role_name" {
  description = "Name of the release automation role, for units that attach permissions."
  value       = aws_iam_role.ssm_automation.name
}
