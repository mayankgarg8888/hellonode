################################################################################
# account-a/variables.tf
################################################################################

variable "account_a_id" {
  description = "AWS Account ID for Account A."
  type        = string
  default     = "000000000000"
}

variable "account_b_id" {
  description = "AWS Account ID for Account B (used in roleB's assume-role policy)."
  type        = string
  default     = "111111111111"
}

variable "role_b_name" {
  description = "Name of roleB in Account A. Must match the role_b_name variable in account-b."
  type        = string
  default     = "roleB"
}

# ---------------------------------------------------------------------------
# group1 – CLI / programmatic-only access
# Members are fixed per the spec: engine, ci
# ---------------------------------------------------------------------------
variable "group1_name" {
  description = "Name of the IAM group for programmatic-only access."
  type        = string
  default     = "group1"
}

# ---------------------------------------------------------------------------
# group2 – full console + CLI access
# Two named users provided here so the names are visible in one place.
# ---------------------------------------------------------------------------
variable "group2_name" {
  description = "Name of the IAM group for full console + CLI access."
  type        = string
  default     = "group2"
}

variable "group2_users" {
  description = "Exactly two named IAM users to place in group2 (console + CLI)."
  type        = list(string)
  default     = ["alice", "bob"]

  validation {
    condition     = length(var.group2_users) == 2
    error_message = "group2_users must contain exactly 2 user names."
  }
}

# ---------------------------------------------------------------------------
# roleA
# ---------------------------------------------------------------------------
variable "role_a_name" {
  description = "Name of roleA – administrative access to all services except IAM."
  type        = string
  default     = "roleA"
}

variable "role_a_trusted_arns" {
  description = <<-EOT
    List of IAM principal ARNs (users, roles, or the account root) that may
    assume roleA.  Defaults to the Account A root so any entity in the account
    can be delegated access by an administrator.
  EOT
  type        = list(string)
  default     = ["arn:aws:iam::000000000000:root"]
}

# ---------------------------------------------------------------------------
# Tagging
# ---------------------------------------------------------------------------
variable "tags" {
  description = "Tags applied to every IAM resource in Account A."
  type        = map(string)
  default = {
    ManagedBy   = "Terraform"
    Environment = "prod"
  }
}
