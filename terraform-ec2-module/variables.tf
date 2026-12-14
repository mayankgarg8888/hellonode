################################################################################
# variables.tf
# Input variables for the EC2 multi-instance module.
################################################################################

# ---------------------------------------------------------------------------
# Core instance definitions – the single variable that drives all 5 instances
# ---------------------------------------------------------------------------
variable "instances" {
  description = <<-EOT
    Map of EC2 instance definitions.  Each key becomes the logical instance
    name used for tagging, outputs, and resource addressing.  All five
    required instances are pre-populated in terraform.tfvars; override any
    attribute for your environment.
  EOT

  type = map(object({
    # Compute
    instance_type = string # e.g. "t3.micro"
    ami           = string # region-specific AMI ID

    # Key pair (must already exist in the target AWS account/region)
    key_name = string

    # Root block device
    root_volume_type = string # gp2 | gp3 | io1 | io2 | sc1 | st1
    root_volume_size = number # GiB

    # io1/io2 require explicit IOPS; set to null for other volume types
    root_volume_iops = optional(number, null)

    # Networking (optional – defaults leave subnet/SG to the default VPC)
    subnet_id              = optional(string, null)
    vpc_security_group_ids = optional(list(string), [])

    # Tagging
    environment = string # e.g. "dev" | "staging" | "prod"
    owner       = string # team or individual responsible for the instance

    # Lifecycle – set true to attach prevent_destroy on this instance
    prevent_destroy = optional(bool, false)
  }))

  validation {
    condition = alltrue([
      for k, v in var.instances :
      contains(["gp2", "gp3", "io1", "io2", "sc1", "st1"], v.root_volume_type)
    ])
    error_message = "root_volume_type must be one of: gp2, gp3, io1, io2, sc1, st1."
  }

  validation {
    condition = alltrue([
      for k, v in var.instances :
      v.root_volume_type != "io1" && v.root_volume_type != "io2"
      ? true
      : v.root_volume_iops != null && v.root_volume_iops >= 100
    ])
    error_message = "root_volume_iops must be set (>= 100) when root_volume_type is io1 or io2."
  }
}

# ---------------------------------------------------------------------------
# Global tags applied to every instance in addition to per-instance tags
# ---------------------------------------------------------------------------
variable "global_tags" {
  description = "Additional tags merged onto every instance (do not include Name/Environment/Owner here)."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# AWS region (informational – configure your provider separately)
# ---------------------------------------------------------------------------
variable "aws_region" {
  description = "AWS region where instances are launched.  Used only for documentation/outputs."
  type        = string
  default     = "ap-south-1"
}
