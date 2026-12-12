################################################################################
# account-b/variables.tf
################################################################################

variable "account_a_id" {
  description = "AWS Account ID for Account A."
  type        = string
  default     = "000000000000"
}

variable "account_b_id" {
  description = "AWS Account ID for Account B."
  type        = string
  default     = "111111111111"
}

variable "role_b_name" {
  description = "Name of roleB in Account A. Used to build its ARN in roleC's trust policy."
  type        = string
  default     = "roleB"
}

variable "role_c_name" {
  description = "Name of roleC in Account B."
  type        = string
  default     = "roleC"
}

variable "protected_bucket_name" {
  description = "Name of the S3 bucket that roleC has full access to."
  type        = string
  default     = "my-protected-app-data-bucket"
}

variable "tags" {
  description = "Tags applied to every resource in Account B."
  type        = map(string)
  default = {
    ManagedBy   = "Terraform"
    Environment = "prod"
  }
}
