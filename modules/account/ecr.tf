/////////////////////////////////////////////////////[ ECR REGISTRY ]//////////////////////////////////////////////////////

# # ---------------------------------------------------------------------------------------------------------------------#
# Image scanning is a registry setting: one per account and region, shared by every environment in the account.
# # ---------------------------------------------------------------------------------------------------------------------#
resource "aws_ecr_registry_scanning_configuration" "this" {
  scan_type = var.ecr_scan_type

  rule {
    scan_frequency = var.ecr_scan_type == "ENHANCED" ? "CONTINUOUS_SCAN" : "SCAN_ON_PUSH"
    repository_filter {
      filter      = "*"
      filter_type = "WILDCARD"
    }
  }
}
