################################################################################
# bootstrap/main.tf
#
# One-time setup: provisions the S3 bucket and DynamoDB table that the
# ec2-module backend.tf references.
#
# Run this ONCE before using the main module:
#   terraform init && terraform apply
#
# This config intentionally uses a LOCAL backend so it has no chicken-and-egg
# dependency on the remote state infrastructure it is creating.
################################################################################

terraform {
  required_version = ">= 1.3.0"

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
  description = "AWS region for the state bucket and lock table."
  type        = string
  default     = "us-east-1"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform remote state. Must match the bucket value in backend.tf."
  type        = string
  default     = "my-terraform-state-bucket-ec2-module"
}

variable "dynamodb_table_name" {
  description = "DynamoDB table name for state locking. Must match the dynamodb_table value in backend.tf."
  type        = string
  default     = "terraform-state-lock-ec2-module"
}

# ---------------------------------------------------------------------------
# S3 bucket – remote state storage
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
    Purpose   = "Terraform remote state storage"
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
# DynamoDB table – state locking
# ---------------------------------------------------------------------------
resource "aws_dynamodb_table" "terraform_state_lock" {
  name         = var.dynamodb_table_name
  billing_mode = "PAY_PER_REQUEST" # no capacity planning needed for lock ops
  hash_key     = "LockID"          # exact name required by the Terraform S3 backend

  attribute {
    name = "LockID"
    type = "S" # String
  }

  # Protect the lock table itself from accidental deletion.
  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name      = var.dynamodb_table_name
    ManagedBy = "Terraform-Bootstrap"
    Purpose   = "Terraform state locking"
  }
}

# ---------------------------------------------------------------------------
# Outputs – confirm what was created
# ---------------------------------------------------------------------------
output "state_bucket_name" {
  description = "S3 bucket storing Terraform state."
  value       = aws_s3_bucket.terraform_state.bucket
}

output "state_bucket_arn" {
  description = "ARN of the S3 state bucket."
  value       = aws_s3_bucket.terraform_state.arn
}

output "dynamodb_table_name" {
  description = "DynamoDB table used for state locking."
  value       = aws_dynamodb_table.terraform_state_lock.name
}

output "dynamodb_table_arn" {
  description = "ARN of the DynamoDB lock table."
  value       = aws_dynamodb_table.terraform_state_lock.arn
}
