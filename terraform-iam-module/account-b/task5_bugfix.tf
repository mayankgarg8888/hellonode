################################################################################
# task5_bugfix.tf
#
# Fixed version of the broken snippet from Task 5.
#
# Two bugs were present in the original:
#
#  BUG 1 (trust policy):
#    identifiers = ["arn:aws:iam::000000000000:user/roleB"]
#    roleB is a ROLE, not a user. The principal type segment must be
#    "role/", not "user/". Using the wrong type means the calling principal
#    (arn:...:role/roleB) never matches the trust policy entry
#    (arn:...:user/roleB) → AccessDenied on every AssumeRole call.
#
#  BUG 2 (permissions policy):
#    Version = "2012-10-
#    17"
#    The Version string was split across two lines. In HCL a string literal
#    must be on a single line. This is a parse error — terraform validate
#    refuses to read the file. Even if accepted, the resulting JSON value
#    "2012-10-" is not a valid IAM policy version → MalformedPolicyDocument.
#
# See NOTES.md → "Task 5" for the full explanation of each bug.
################################################################################

# ---------------------------------------------------------------------------
# FIXED trust policy — principal type corrected: user/ → role/
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "role_c_trust_fixed" {
  statement {
    sid     = "AllowOnlyRoleBFromAccountA"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type = "AWS"
      identifiers = [
        # FIXED: "user/roleB" → "role/roleB"
        # roleB is an IAM role. Using user/ pointed at a non-existent (or
        # wrong) principal — the ARN type must match the actual resource type.
        "arn:aws:iam::${var.account_a_id}:role/${var.role_b_name}"
      ]
    }
  }
}

# ---------------------------------------------------------------------------
# FIXED role
# ---------------------------------------------------------------------------
resource "aws_iam_role" "role_c_fixed" {
  name               = "${var.role_c_name}-fixed"
  assume_role_policy = data.aws_iam_policy_document.role_c_trust_fixed.json

  tags = merge(var.tags, {
    Name    = "${var.role_c_name}-fixed"
    Purpose = "Task 5 bug-fixed roleC"
  })
}

# ---------------------------------------------------------------------------
# FIXED permissions policy — Version string is complete on one line
# Also scoped to the specific bucket ARN, not Resource: "*"
# (s3:* on * is itself a least-privilege violation — fixed here too)
# ---------------------------------------------------------------------------
resource "aws_iam_role_policy" "role_c_s3_fixed" {
  name = "roleC-s3-access-fixed"
  role = aws_iam_role.role_c_fixed.id

  policy = jsonencode({
    # FIXED: "2012-10-17" on a single line — was split across two lines causing
    # an HCL parse error and an invalid JSON Version value.
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "BucketAccess"
        Effect   = "Allow"
        Action   = "s3:*"
        Resource = [
          "arn:aws:s3:::${var.protected_bucket_name}",
          "arn:aws:s3:::${var.protected_bucket_name}/*"
        ]
      }
    ]
  })
}
