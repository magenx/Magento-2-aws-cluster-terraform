output "state_bucket" {
  description = "S3 bucket that holds the OpenTofu state of this account."
  value       = aws_s3_bucket.state.id
}

output "state_kms_key_arn" {
  description = "KMS key that encrypts the state of the environment units."
  value       = aws_kms_key.state.arn
}

output "state_kms_alias" {
  description = "Alias of the state key, used by live/root.hcl."
  value       = aws_kms_alias.state.name
}

output "github_oidc_provider_arn" {
  description = "GitHub OIDC identity provider of this account."
  value       = local.github_oidc_provider_arn
}

output "ci_plan_role_arn" {
  description = "Role GitHub Actions assumes for plans."
  value       = aws_iam_role.ci_plan.arn
}

output "ci_apply_role_arn" {
  description = "Role GitHub Actions assumes for applies."
  value       = aws_iam_role.ci_apply.arn
}

output "cost_alerts_topic_arn" {
  description = "SNS topic for the budget and cost anomaly alerts."
  value       = aws_sns_topic.cost.arn
}

output "audit_bucket" {
  description = "S3 bucket of the CloudTrail logs. Null when audit.cloudtrail is false."
  value       = one(aws_s3_bucket.audit[*].bucket)
}

output "cloudtrail_arn" {
  description = "ARN of the account trail. Null when audit.cloudtrail is false."
  value       = one(aws_cloudtrail.audit[*].arn)
}

output "access_analyzer_arn" {
  description = "ARN of the account IAM Access Analyzer. Null when audit.access_analyzer is false."
  value       = one(aws_accessanalyzer_analyzer.account[*].arn)
}

output "security_alerts_topic_arn" {
  description = "SNS topic for the IAM Access Analyzer findings. Null when audit.access_analyzer is false."
  value       = one(aws_sns_topic.security[*].arn)
}
