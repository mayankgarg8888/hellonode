################################################################################
# terraform.tfvars
#
# Five EC2 instances, each with a distinct instance type, root volume type,
# root volume size, and key pair.  Every instance is tagged with Name,
# Environment, and Owner.
#
# AMI IDs below are Amazon Linux 2023 (ap-south-1) – replace for other regions.
# Key pair names must already exist in the target AWS account/region.
################################################################################

aws_region = "ap-south-1"

global_tags = {
  Project    = "multi-instance-demo"
  ManagedBy  = "Terraform"
}

instances = {

  # -------------------------------------------------------------------------
  # 1. web-server
  #    General-purpose compute for a lightweight web front-end.
  #    gp3 volume: cost-efficient, baseline 3,000 IOPS included.
  # -------------------------------------------------------------------------
  "web-server" = {
    instance_type    = "t3.micro"
    ami              = "ami-0c02fb55956c7d316"   # Amazon Linux 2023 – ap-south-1
    key_name         = "web-keypair"

    root_volume_type = "gp3"
    root_volume_size = 20
    root_volume_iops = null

    environment = "dev"
    owner       = "frontend-team"

    prevent_destroy = false
  }

  # -------------------------------------------------------------------------
  # 2. app-server
  #    Burstable compute for the application tier.
  #    gp2 volume: older general-purpose SSD, adequate for mid-tier apps.
  # -------------------------------------------------------------------------
  "app-server" = {
    instance_type    = "t3.small"
    ami              = "ami-0c02fb55956c7d316"
    key_name         = "app-keypair"

    root_volume_type = "gp2"
    root_volume_size = 30
    root_volume_iops = null

    environment = "staging"
    owner       = "backend-team"

    prevent_destroy = false
  }

  # -------------------------------------------------------------------------
  # 3. db-server  ← PROTECTED (prevent_destroy = true)
  #    Database workload – needs high, consistent IOPS.
  #    io2 volume: highest durability (99.999%) and provisioned IOPS SSD.
  #    See NOTES.md for why this instance carries the lifecycle guard.
  # -------------------------------------------------------------------------
  "db-server" = {
    instance_type    = "m5.large"
    ami              = "ami-0c02fb55956c7d316"
    key_name         = "db-keypair"

    root_volume_type = "io2"
    root_volume_size = 100
    root_volume_iops = 3000   # required for io2

    environment = "prod"
    owner       = "dba-team"

    prevent_destroy = true    # ← triggers the lifecycle guard
  }

  # -------------------------------------------------------------------------
  # 4. cache-server
  #    In-memory caching layer (Redis / Memcached).
  #    gp3 volume: cheap OS disk; cache data lives in memory, not on disk.
  # -------------------------------------------------------------------------
  "cache-server" = {
    instance_type    = "r5.large"
    ami              = "ami-0c02fb55956c7d316"
    key_name         = "cache-keypair"

    root_volume_type = "gp3"
    root_volume_size = 20
    root_volume_iops = null

    environment = "prod"
    owner       = "infra-team"

    prevent_destroy = false
  }

  # -------------------------------------------------------------------------
  # 5. analytics-server
  #    Batch analytics / data-processing workload.
  #    st1 volume: throughput-optimised HDD – ideal for large sequential reads.
  #    Note: st1 minimum size is 125 GiB.
  # -------------------------------------------------------------------------
  "analytics-server" = {
    instance_type    = "c5.xlarge"
    ami              = "ami-0c02fb55956c7d316"
    key_name         = "analytics-keypair"

    root_volume_type = "st1"
    root_volume_size = 500
    root_volume_iops = null

    environment = "prod"
    owner       = "data-team"

    prevent_destroy = false
  }

}
