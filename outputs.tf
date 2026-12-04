/////////////////////////////////////////////////////////[ OUTPUTS ]///////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Container images: where GitHub Actions pushes them (github_oidc.tf)
# # ---------------------------------------------------------------------------------------------------------------------#
output "aws_region" {
  description = "AWS region of this environment"
  value       = data.aws_region.current.region
}

output "ecr_registry" {
  description = "Private ECR registry host"
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com"
}

output "ecr_repository_prefix" {
  description = "Prefix of the project ECR repositories: <prefix>/<image>"
  value       = "${local.project}-images"
}

output "ecr_repository_urls" {
  description = "ECR repository URL per image"
  value       = { for name, repository in module.ecr : name => repository.repository_url }
}

output "github_actions_role_arn" {
  description = "IAM role GitHub Actions assumes to push images"
  value       = one(aws_iam_role.github_actions[*].arn)
}

output "github_environment_variables" {
  description = "Variables to set on the GitHub environment that pushes images"
  value = local.github_actions ? {
    AWS_REGION            = data.aws_region.current.region
    AWS_ROLE_ARN          = one(aws_iam_role.github_actions[*].arn)
    ECR_REGISTRY          = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com"
    ECR_REPOSITORY_PREFIX = "${local.project}-images"
  } : null
}
