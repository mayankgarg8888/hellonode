################################################################################
# outputs.tf
# Exposes two maps keyed by instance name:
#   • instance_ids   – instance name → AWS instance ID
#   • private_ips    – instance name → private IP address
################################################################################

output "instance_ids" {
  description = "Map of instance name to EC2 instance ID."
  value = {
    for name, inst in local.all_instances : name => inst.id
  }
}

output "private_ips" {
  description = "Map of instance name to private IP address."
  value = {
    for name, inst in local.all_instances : name => inst.private_ip
  }
}

# ---------------------------------------------------------------------------
# Bonus: a convenience summary combining both maps into a single object per
# instance – handy for quick inspection with `terraform output -json`.
# ---------------------------------------------------------------------------
output "instance_summary" {
  description = "Map of instance name to an object containing id and private_ip."
  value = {
    for name, inst in local.all_instances : name => {
      id         = inst.id
      private_ip = inst.private_ip
      public_ip  = inst.public_ip
      tags       = inst.tags
    }
  }
}
