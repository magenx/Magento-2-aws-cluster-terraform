terraform {
  required_version = ">= 1.11.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.16.0"
      # CloudFront certificates and web ACLs. live/root.hcl generates this provider.
      configuration_aliases = [aws.us-east-1]
    }
  }
}
