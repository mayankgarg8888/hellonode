################################################################################
# bootstrap/main.tf
#
# One-time setup: provisions the S3 bucket that the ec2-module backend.tf
# references for remote state storage and native S3 locking.
#
# As of Terraform 1.11, DynamoDB is no longer needed for state locking.
# S3 native locking (use_lockfile = true) uses S3 conditional writes instead.
# This bootstrap config therefore only creates the S3 bucket.
#
# Run this ONCE before using the main module:
#   terraform init && terraform apply
#
# This config intentionally uses a LOCAL backend so it has no chicken-and-egg
# dependency on the remote state infrastructure it is creating.
################################################################################

terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
  # No backend block → uses local state (bootstrap/ dir only)
}

provider "aws" {
  region = var.aws_region
}

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------
variable "aws_region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "ap-south-1"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform remote state. Must match the bucket value in backend.tf."
  type        = string
  default     = "my-terraform-state-bucket-ec2-module"
}

# ---------------------------------------------------------------------------
# S3 bucket – remote state storage + native locking
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "terraform_state" {
  bucket = var.state_bucket_name

  # Prevent accidental destruction of the bucket that holds your state.
  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name      = var.state_bucket_name
    ManagedBy = "Terraform-Bootstrap"
    Purpose   = "Terraform remote state storage with native S3 locking"
  }
}

# Enable versioning so every state file write is preserved.
# Allows rollback to any previous state if corruption or bad apply occurs.
resource "aws_s3_bucket_versioning" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Block ALL public access – state files must never be publicly readable.
resource "aws_s3_bucket_public_access_block" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Enforce AES-256 server-side encryption by default.
resource "aws_s3_bucket_server_side_encryption_configuration" "terraform_state" {
  bucket = aws_s3_bucket.terraform_state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------
output "state_bucket_name" {
  description = "S3 bucket storing Terraform state."
  value       = aws_s3_bucket.terraform_state.bucket
}

output "state_bucket_arn" {
  description = "ARN of the S3 state bucket."
  value       = aws_s3_bucket.terraform_state.arn
}
