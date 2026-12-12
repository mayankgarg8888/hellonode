################################################################################
# providers.tf
# AWS provider configuration.
# Credentials are resolved through the standard chain:
#   environment variables → ~/.aws/credentials → instance profile / IRSA
################################################################################

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      ManagedBy = "Terraform"
    }
  }
}
