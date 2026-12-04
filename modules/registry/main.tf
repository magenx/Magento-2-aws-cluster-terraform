/////////////////////////////////////////////////////////[ ECR ]/////////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# One repository per image, named <name_prefix>/<image>. Scanning is set for the whole registry by the account unit.
# Lifecycle (S9): untagged images expire after 7 days; of the tagged images, the newest keep_images stay.
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_ecr_repository" "this" {
  for_each             = var.repositories
  name                 = "${local.name_prefix}/${each.key}"
  image_tag_mutability = each.value.image_tag_mutability
  force_delete         = each.value.force_delete

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = var.repositories
  repository = aws_ecr_repository.this[each.key].name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the newest ${var.keep_images} tagged images"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["*"]
          countType      = "imageCountMoreThan"
          countNumber    = var.keep_images
        }
        action = { type = "expire" }
      },
    ]
  })
}
