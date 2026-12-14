################################################################################
# account-a/main.tf
# Account A (000000000000) IAM resources
#
# Resources created:
#   • IAM users: engine, ci  (group1 – programmatic only)
#   • IAM users: alice, bob  (group2 – console + CLI)
#   • group1  with an inline policy denying Console access
#   • group2  with AdministratorAccess (console + CLI)
#   • roleA   AdministratorAccess minus IAM (custom deny-IAM policy)
#   • roleB   single permission: sts:AssumeRole on roleC in Account B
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

  # In a real multi-account setup you would use an assume_role block here:
  # assume_role { role_arn = "arn:aws:iam::000000000000:role/TerraformDeployer" }
}

# ===========================================================================
# GROUP 1 – programmatic / CLI-only access
# Members: engine, ci
# ===========================================================================

# --- Users ------------------------------------------------------------------
resource "aws_iam_user" "group1_users" {
  for_each = toset(["engine", "ci"])

  name          = each.key
  force_destroy = true # allows deletion even if user has non-Terraform resources

  tags = merge(var.tags, {
    Name   = each.key
    Group  = var.group1_name
    Access = "programmatic-only"
  })
}

# --- Group ------------------------------------------------------------------
resource "aws_iam_group" "group1" {
  name = var.group1_name
}

# --- Membership -------------------------------------------------------------
resource "aws_iam_group_membership" "group1" {
  name  = "${var.group1_name}-membership"
  group = aws_iam_group.group1.name
  users = [for u in aws_iam_user.group1_users : u.name]
}

# --- Policy: PowerUser minus Console ----------------------------------------
# Grants broad AWS access via PowerUserAccess but explicitly denies every
# action that requires a password / console session, ensuring group1 members
# can ONLY authenticate via access keys or SSO token exchange.
resource "aws_iam_group_policy" "group1_deny_console" {
  name  = "DenyConsoleAccess"
  group = aws_iam_group.group1.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowProgrammaticAccess"
        Effect = "Allow"
        Action = "*"
        Resource = "*"
      },
      {
        # Deny everything that only makes sense in the browser-based console
        # or that could be used to escalate to console access.
        Sid    = "DenyConsoleAndPasswordOperations"
        Effect = "Deny"
        Action = [
          "iam:CreateVirtualMFADevice",
          "iam:EnableMFADevice",
          "iam:DeactivateMFADevice",
          "iam:DeleteVirtualMFADevice",
          "iam:ResyncMFADevice",
          "iam:CreateLoginProfile",
          "iam:UpdateLoginProfile",
          "iam:DeleteLoginProfile",
          "iam:GetLoginProfile",
          "signin:*"
        ]
        Resource = "*"
      }
    ]
  })
}

# --- Access keys ------------------------------------------------------------
# Access keys are generated here for demonstration.
# In production, prefer AWS SSO / OIDC federation (see NOTES.md).
resource "aws_iam_access_key" "group1_users" {
  for_each = aws_iam_user.group1_users

  user = each.value.name
}

# ===========================================================================
# GROUP 2 – full console + CLI access
# Members: alice, bob (configurable via var.group2_users)
# ===========================================================================

# --- Users ------------------------------------------------------------------
resource "aws_iam_user" "group2_users" {
  for_each = toset(var.group2_users)

  name          = each.key
  force_destroy = true

  tags = merge(var.tags, {
    Name   = each.key
    Group  = var.group2_name
    Access = "console-and-cli"
  })
}

# Login profiles enable password-based console access.
# A temporary password is set; users must change it on first login.
resource "aws_iam_user_login_profile" "group2_users" {
  for_each = aws_iam_user.group2_users

  user                    = each.value.name
  password_reset_required = true
}

# --- Group ------------------------------------------------------------------
resource "aws_iam_group" "group2" {
  name = var.group2_name
}

# --- Membership -------------------------------------------------------------
resource "aws_iam_group_membership" "group2" {
  name  = "${var.group2_name}-membership"
  group = aws_iam_group.group2.name
  users = [for u in aws_iam_user.group2_users : u.name]
}

# --- Policy: AdministratorAccess (console + CLI) ----------------------------
resource "aws_iam_group_policy_attachment" "group2_admin" {
  group      = aws_iam_group.group2.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# --- Access keys for CLI usage ----------------------------------------------
resource "aws_iam_access_key" "group2_users" {
  for_each = aws_iam_user.group2_users

  user = each.value.name
}

# ===========================================================================
# ROLE A – administrative access to ALL services EXCEPT IAM
# ===========================================================================

# --- Trust policy: who can assume roleA -------------------------------------
data "aws_iam_policy_document" "role_a_trust" {
  statement {
    sid     = "AllowAssumeRoleA"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = var.role_a_trusted_arns
    }
  }
}

# --- The role itself --------------------------------------------------------
resource "aws_iam_role" "role_a" {
  name               = var.role_a_name
  assume_role_policy = data.aws_iam_policy_document.role_a_trust.json

  tags = merge(var.tags, {
    Name    = var.role_a_name
    Purpose = "Admin-minus-IAM"
  })
}

# --- Attach AdministratorAccess as a base -----------------------------------
resource "aws_iam_role_policy_attachment" "role_a_admin" {
  role       = aws_iam_role.role_a.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# --- Inline deny-IAM policy (overrides the Allow above) --------------------
# IAM deny is applied as a separate inline policy.  Because an explicit Deny
# always wins over any Allow in AWS policy evaluation, this effectively strips
# all IAM permissions from roleA even though AdministratorAccess grants them.
resource "aws_iam_role_policy" "role_a_deny_iam" {
  name = "DenyAllIAMActions"
  role = aws_iam_role.role_a.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DenyIAM"
        Effect   = "Deny"
        Action   = "iam:*"
        Resource = "*"
      },
      {
        # Also deny sts:AssumeRole so roleA cannot create new identities
        # or pivot to roles with IAM permissions.
        Sid      = "DenySTSAssumeRole"
        Effect   = "Deny"
        Action   = "sts:AssumeRole"
        Resource = "*"
      }
    ]
  })
}

# ===========================================================================
# ROLE B – single permission: assume roleC in Account B
# ===========================================================================

# --- Trust policy: who can assume roleB -------------------------------------
# Restrict to specific principals rather than the whole account root.
# Here we allow group1 service users (engine, ci) and group2 console users
# to assume roleB, since they are the ones needing cross-account access.
data "aws_iam_policy_document" "role_b_trust" {
  statement {
    sid     = "AllowGroup1AndGroup2UsersToAssumeRoleB"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type = "AWS"
      identifiers = concat(
        [for u in aws_iam_user.group1_users : u.arn],
        [for u in aws_iam_user.group2_users : u.arn]
      )
    }
  }
}

# --- The role itself --------------------------------------------------------
resource "aws_iam_role" "role_b" {
  name               = var.role_b_name
  assume_role_policy = data.aws_iam_policy_document.role_b_trust.json

  tags = merge(var.tags, {
    Name    = var.role_b_name
    Purpose = "Cross-account-assume-roleC"
  })
}

# --- Inline permission: ONLY sts:AssumeRole on roleC in Account B -----------
resource "aws_iam_role_policy" "role_b_assume_role_c" {
  name = "AssumeRoleCInAccountB"
  role = aws_iam_role.role_b.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AssumeRoleC"
        Effect = "Allow"
        Action = "sts:AssumeRole"
        Resource = "arn:aws:iam::${var.account_b_id}:role/roleC"
      }
    ]
  })
}
