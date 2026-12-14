################################################################################
# account-b/main.tf
# Account B (111111111111) IAM + S3 resources
#
# Resources created:
#   • S3 bucket  – the single named bucket roleC controls
#   • roleC      – full S3 access to that bucket, assumable ONLY by roleB
#                  from Account A (not by any other principal in Account A)
################################################################################

terraform {
  required_version = ">= 1.3.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"

  # In a real multi-account setup:
  # assume_role { role_arn = "arn:aws:iam::111111111111:role/TerraformDeployer" }
}

# ===========================================================================
# S3 bucket – the single resource roleC controls
# ===========================================================================
resource "aws_s3_bucket" "protected" {
  bucket = var.protected_bucket_name

  tags = merge(var.tags, {
    Name    = var.protected_bucket_name
    Purpose = "Protected app data – accessible only via roleC"
  })
}

resource "aws_s3_bucket_versioning" "protected" {
  bucket = aws_s3_bucket.protected.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "protected" {
  bucket                  = aws_s3_bucket.protected.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "protected" {
  bucket = aws_s3_bucket.protected.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ===========================================================================
# ROLE C – full S3 access to the named bucket
#           Trust: ONLY roleB from Account A
# ===========================================================================

# ---------------------------------------------------------------------------
# Trust policy – the critical part
#
# We trust the SPECIFIC ARN of roleB, NOT the Account A root.
#
# arn:aws:iam::000000000000:role/roleB   ← trusted (roleB only)
# arn:aws:iam::000000000000:root         ← NOT trusted (would allow any
#                                            Account A principal that has
#                                            sts:AssumeRole permission)
#
# See NOTES.md Q2 for the full explanation of why this distinction matters.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "role_c_trust" {
  statement {
    sid     = "AllowOnlyRoleBFromAccountA"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type = "AWS"
      # Hardcode the full ARN of roleB – do not use the account root.
      identifiers = [
        "arn:aws:iam::${var.account_a_id}:role/${var.role_b_name}"
      ]
    }

    # Belt-and-suspenders condition: require the external ID or session tag
    # pattern could go here.  For now the specific ARN already limits trust
    # to exactly one principal.
  }
}

resource "aws_iam_role" "role_c" {
  name               = var.role_c_name
  assume_role_policy = data.aws_iam_policy_document.role_c_trust.json

  tags = merge(var.tags, {
    Name    = var.role_c_name
    Purpose = "Full S3 access to ${var.protected_bucket_name} via cross-account assume"
  })
}

# ---------------------------------------------------------------------------
# Permission policy – full access to the named S3 bucket (and only that bucket)
# ---------------------------------------------------------------------------
resource "aws_iam_role_policy" "role_c_s3_access" {
  name = "FullAccessToProtectedBucket"
  role = aws_iam_role.role_c.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "BucketLevelActions"
        Effect = "Allow"
        Action = [
          "s3:ListBucket",
          "s3:GetBucketLocation",
          "s3:GetBucketVersioning",
          "s3:ListBucketVersions",
          "s3:ListBucketMultipartUploads"
        ]
        Resource = "arn:aws:s3:::${var.protected_bucket_name}"
      },
      {
        Sid    = "ObjectLevelActions"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:GetObjectVersion",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:DeleteObjectVersion",
          "s3:RestoreObject",
          "s3:AbortMultipartUpload",
          "s3:ListMultipartUploadParts",
          "s3:GetObjectTagging",
          "s3:PutObjectTagging",
          "s3:DeleteObjectTagging"
        ]
        Resource = "arn:aws:s3:::${var.protected_bucket_name}/*"
      }
    ]
  })
}

# ---------------------------------------------------------------------------
# Bucket policy – enforce that only roleC (via its assumed-role session) may
# access the bucket.  This adds a resource-based guard on top of the
# identity-based policy above, closing the gap if the bucket is ever made
# accessible to other Account B principals.
# ---------------------------------------------------------------------------
resource "aws_s3_bucket_policy" "protected" {
  bucket = aws_s3_bucket.protected.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "DenyAllExceptRoleC"
        Effect = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          "arn:aws:s3:::${var.protected_bucket_name}",
          "arn:aws:s3:::${var.protected_bucket_name}/*"
        ]
        Condition = {
          ArnNotLike = {
            "aws:PrincipalArn" = "arn:aws:iam::${var.account_b_id}:role/${var.role_c_name}"
          }
        }
      }
    ]
  })
}
