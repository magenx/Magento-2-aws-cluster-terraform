output "repository_urls" {
  description = "Repository URL by image name."
  value       = { for name, repository in aws_ecr_repository.this : name => repository.repository_url }
}

output "repository_arns" {
  description = "Repository ARN by image name."
  value       = { for name, repository in aws_ecr_repository.this : name => repository.arn }
}

output "image_push_role_arn" {
  description = "Role for the GitHub Actions image push jobs (aws-actions/configure-aws-credentials role-to-assume). Null without image_push."
  value       = one(aws_iam_role.image_push[*].arn)
}

output "image_push_subject" {
  description = "OIDC subject the image push role trusts."
  value       = local.image_push ? local.image_push_subject : null
}
