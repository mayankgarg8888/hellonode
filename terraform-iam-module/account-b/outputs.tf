################################################################################
# account-b/outputs.tf
################################################################################

output "role_c_arn" {
  description = "ARN of roleC in Account B."
  value       = aws_iam_role.role_c.arn
}

output "protected_bucket_name" {
  description = "Name of the S3 bucket that roleC controls."
  value       = aws_s3_bucket.protected.bucket
}

output "protected_bucket_arn" {
  description = "ARN of the protected S3 bucket."
  value       = aws_s3_bucket.protected.arn
}
