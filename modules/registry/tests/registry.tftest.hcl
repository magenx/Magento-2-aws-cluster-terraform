# Mocked tests: no AWS credentials needed. Run with `tofu test` in modules/registry.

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
  mock_data "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com" }
  }
}

variables {
  project     = "magenx-cloud"
  environment = "developer"
  repositories = {
    backend = {}
    varnish = { image_tag_mutability = "MUTABLE", force_delete = true }
  }
  image_push = { repository = "magenx/Magento-2-aws-cluster-terraform" }
}

run "repositories_and_push_role" {
  command = plan

  assert {
    condition     = aws_ecr_repository.this["backend"].name == "magenx-cloud-developer/backend"
    error_message = "Repositories are named <name_prefix>/<image>."
  }
  assert {
    condition     = aws_ecr_repository.this["backend"].image_tag_mutability == "IMMUTABLE" && !aws_ecr_repository.this["backend"].force_delete
    error_message = "S9: immutable tags and no force_delete by default."
  }
  assert {
    condition     = aws_ecr_repository.this["varnish"].image_tag_mutability == "MUTABLE"
    error_message = "Per-repository settings apply."
  }
  assert {
    condition     = jsondecode(aws_ecr_lifecycle_policy.this["backend"].policy).rules[0].selection.tagStatus == "untagged" && jsondecode(aws_ecr_lifecycle_policy.this["backend"].policy).rules[1].selection.countNumber == 10
    error_message = "S9: untagged images expire first; the newest tagged images stay."
  }
  assert {
    condition     = local.image_push_subject == "repo:magenx/Magento-2-aws-cluster-terraform:environment:developer-images"
    error_message = "Image jobs run in <environment>-images, apart from the CI apply jobs."
  }
  assert {
    condition     = aws_iam_role.image_push[0].name == "magenx-cloud-developer-image-push"
    error_message = "Push role name."
  }
}

run "no_push_role" {
  command = plan

  variables {
    image_push = {}
  }

  assert {
    condition     = length(aws_iam_role.image_push) == 0 && length(data.aws_iam_openid_connect_provider.github) == 0 && output.image_push_subject == null
    error_message = "Without image_push.repository there is no role and no OIDC lookup."
  }
}

run "rejects_bad_input" {
  command = plan

  variables {
    repositories = { Backend = { image_tag_mutability = "SOMETIMES" } }
    keep_images  = 1
    image_push   = { repository = "no-owner" }
  }

  expect_failures = [var.repositories, var.keep_images, var.image_push]
}
