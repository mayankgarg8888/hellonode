################################################################################
# backend.tf
#
# Configures the S3 remote backend with DynamoDB state locking.
#
# IMPORTANT – bootstrap first:
#   The S3 bucket and DynamoDB table referenced here must exist before you run
#   `terraform init` with this backend.  Use the companion Terraform config in
#   the bootstrap/ directory to create them once:
#
#     cd bootstrap/
#     terraform init && terraform apply
#     cd ..
#     terraform init          # migrates local state → S3
#
# To use a different bucket/table name, change the values below AND the
# corresponding variables in bootstrap/main.tf to match.
################################################################################

terraform {
  backend "s3" {
    # -------------------------------------------------------------------------
    # S3 bucket – stores the terraform.tfstate file
    # -------------------------------------------------------------------------
    bucket = "my-terraform-state-bucket-ec2-module"   # must be globally unique
    key    = "ec2-module/terraform.tfstate"            # path inside the bucket
    region = "us-east-1"

    # -------------------------------------------------------------------------
    # Encryption at rest – always enable for state files (they contain secrets)
    # -------------------------------------------------------------------------
    encrypt = true

    # -------------------------------------------------------------------------
    # DynamoDB table – provides state locking and consistency checking
    # The table must have a primary key attribute named exactly "LockID" (String)
    # -------------------------------------------------------------------------
    dynamodb_table = "terraform-state-lock-ec2-module"
  }
}
