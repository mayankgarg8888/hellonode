################################################################################
# backend.tf
#
# Configures the S3 remote backend with native S3 state locking.
#
# Requires Terraform >= 1.11.
# As of Terraform 1.11, the `dynamodb_table` parameter is deprecated.
# State locking is now handled natively by S3 using conditional writes
# (introduced by AWS in August 2024). No DynamoDB table is needed.
# Terraform writes a `.tflock` file alongside the state object in S3;
# a concurrent apply sees that file and is blocked until the lock is released.
#
# IMPORTANT – bootstrap first:
#   The S3 bucket referenced here must exist before you run `terraform init`.
#   Use the companion config in the bootstrap/ directory to create it once:
#
#     cd bootstrap/
#     terraform init && terraform apply
#     cd ..
#     terraform init          # migrates local state → S3
################################################################################

terraform {
  backend "s3" {
    # -------------------------------------------------------------------------
    # S3 bucket – stores the terraform.tfstate file
    # -------------------------------------------------------------------------
    bucket = "my-terraform-state-bucket-ec2-module"   # must be globally unique
    key    = "ec2-module/terraform.tfstate"            # path inside the bucket
    region = "ap-south-1"

    # -------------------------------------------------------------------------
    # Encryption at rest – always enable for state files (they contain secrets)
    # -------------------------------------------------------------------------
    encrypt = true

    # -------------------------------------------------------------------------
    # Native S3 state locking (replaces deprecated dynamodb_table parameter)
    # Terraform 1.11+ writes a <key>.tflock object using S3 conditional writes.
    # A second apply that finds the lock object present is immediately blocked.
    # -------------------------------------------------------------------------
    use_lockfile = true
  }
}
