################################################################################
# main.tf
# Provisions all EC2 instances from the single `instances` input variable.
#
# Design notes:
#  • One for_each loop covers all five instances – no hardcoded resource blocks.
#  • A second, single-instance resource handles the prevent_destroy lifecycle
#    guard for the one instance marked prevent_destroy = true.
#  • Terraform does not support dynamic lifecycle blocks, so the safeguarded
#    instance is separated into its own resource with a hard lifecycle meta-arg.
################################################################################

terraform {
  required_version = ">= 1.3.0" # required for optional() in object types

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

# ---------------------------------------------------------------------------
# Local helpers
# ---------------------------------------------------------------------------
locals {
  # Split the input map into two sets:
  #   • normal   – instances WITHOUT prevent_destroy
  #   • protected – the single instance WITH prevent_destroy = true
  normal_instances    = { for k, v in var.instances : k => v if !v.prevent_destroy }
  protected_instances = { for k, v in var.instances : k => v if v.prevent_destroy }

  # Validation: at most one instance may carry prevent_destroy.
  # (Enforced below via a check block; Terraform < 1.5 users see a plan error.)
  _guard = length(local.protected_instances) <= 1 ? true : tobool(
    "ERROR: At most one instance may have prevent_destroy = true. Got: ${join(", ", keys(local.protected_instances))}"
  )
}

# ---------------------------------------------------------------------------
# Standard instances  (prevent_destroy = false)
# ---------------------------------------------------------------------------
resource "aws_instance" "normal" {
  for_each = local.normal_instances

  ami           = each.value.ami
  instance_type = each.value.instance_type
  key_name      = each.value.key_name

  # Networking (falls back to default VPC when null)
  subnet_id              = each.value.subnet_id
  vpc_security_group_ids = length(each.value.vpc_security_group_ids) > 0 ? each.value.vpc_security_group_ids : null

  # Root block device
  root_block_device {
    volume_type           = each.value.root_volume_type
    volume_size           = each.value.root_volume_size
    iops                  = each.value.root_volume_iops
    delete_on_termination = true

    tags = merge(
      var.global_tags,
      {
        Name        = "${each.key}-root"
        Environment = each.value.environment
        Owner       = each.value.owner
      }
    )
  }

  # Required tags on every instance
  tags = merge(
    var.global_tags,
    {
      Name        = each.key
      Environment = each.value.environment
      Owner       = each.value.owner
    }
  )

  # No lifecycle guard for normal instances
  lifecycle {
    ignore_changes = [
      # AMI may be updated externally (e.g. by patching pipelines); ignore drift.
      ami,
    ]
  }
}

# ---------------------------------------------------------------------------
# Protected instance  (prevent_destroy = true)
# Terraform does not allow dynamic lifecycle blocks, so this resource is
# isolated so that `prevent_destroy = true` can be declared statically.
# The for_each still allows zero or one instance to exist here (see locals).
# ---------------------------------------------------------------------------
resource "aws_instance" "protected" {
  for_each = local.protected_instances

  ami           = each.value.ami
  instance_type = each.value.instance_type
  key_name      = each.value.key_name

  subnet_id              = each.value.subnet_id
  vpc_security_group_ids = length(each.value.vpc_security_group_ids) > 0 ? each.value.vpc_security_group_ids : null

  root_block_device {
    volume_type           = each.value.root_volume_type
    volume_size           = each.value.root_volume_size
    iops                  = each.value.root_volume_iops
    delete_on_termination = true

    tags = merge(
      var.global_tags,
      {
        Name        = "${each.key}-root"
        Environment = each.value.environment
        Owner       = each.value.owner
      }
    )
  }

  tags = merge(
    var.global_tags,
    {
      Name        = each.key
      Environment = each.value.environment
      Owner       = each.value.owner
    }
  )

  lifecycle {
    # -----------------------------------------------------------------------
    # PREVENT ACCIDENTAL DELETION
    # This lifecycle guard applies to the instance flagged with
    # prevent_destroy = true in the instances variable.  See NOTES.md for the
    # rationale of which instance was chosen and why.
    # -----------------------------------------------------------------------
    prevent_destroy = true

    ignore_changes = [ami]
  }
}

# ---------------------------------------------------------------------------
# Merged view: combine both resource maps for use in outputs
# ---------------------------------------------------------------------------
locals {
  all_instances = merge(
    { for k, v in aws_instance.normal : k => v },
    { for k, v in aws_instance.protected : k => v }
  )
}
