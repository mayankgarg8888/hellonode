################################################################################
# account-a/outputs.tf
################################################################################

# ---------------------------------------------------------------------------
# Users
# ---------------------------------------------------------------------------
output "group1_user_arns" {
  description = "ARNs of IAM users in group1 (engine, ci)."
  value       = { for k, v in aws_iam_user.group1_users : k => v.arn }
}

output "group2_user_arns" {
  description = "ARNs of IAM users in group2 (alice, bob)."
  value       = { for k, v in aws_iam_user.group2_users : k => v.arn }
}

# Access key IDs (never output the secret – retrieve from state or Secrets Manager)
output "group1_access_key_ids" {
  description = "Access key IDs for group1 users (engine, ci). Secrets are in Terraform state."
  value       = { for k, v in aws_iam_access_key.group1_users : k => v.id }
}

output "group2_access_key_ids" {
  description = "Access key IDs for group2 users. Secrets are in Terraform state."
  value       = { for k, v in aws_iam_access_key.group2_users : k => v.id }
}

# Temporary passwords for group2 console users (marked sensitive)
output "group2_console_passwords" {
  description = "Temporary console passwords for group2 users. Users must reset on first login."
  value       = { for k, v in aws_iam_user_login_profile.group2_users : k => v.password }
  sensitive   = true
}

# ---------------------------------------------------------------------------
# Roles
# ---------------------------------------------------------------------------
output "role_a_arn" {
  description = "ARN of roleA (admin minus IAM)."
  value       = aws_iam_role.role_a.arn
}

output "role_b_arn" {
  description = "ARN of roleB (cross-account assume-role only). Pass this to Account B's trust policy."
  value       = aws_iam_role.role_b.arn
}
