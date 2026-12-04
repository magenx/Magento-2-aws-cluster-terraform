# ECR repositories and the GitHub Actions image push role. No dependencies: the
# GitHub OIDC provider comes from the account unit, which is applied first.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules//registry"
}

locals {
  config = include.root.locals.config
}

inputs = {
  repositories = local.config.ecr.repository
  keep_images  = try(local.config.ecr.keep_images, 10)
  image_push   = try(local.config.image_push, {})
}
