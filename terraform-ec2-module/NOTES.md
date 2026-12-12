# Module Notes

## Which instance has `prevent_destroy` and why

The **`db-server`** instance carries the `prevent_destroy = true` lifecycle
guard.

### Rationale

| Concern | Why it matters for `db-server` |
|---|---|
| **Data integrity** | The database instance stores persistent application data. Accidental destruction would cause immediate data loss unless a fresh snapshot restore is performed – a costly, time-consuming recovery path. |
| **Production criticality** | `db-server` is tagged `environment = "prod"`. Downtime propagates to every dependent service (app-server, cache-server, analytics-server). |
| **High-durability storage** | The io2 root volume at 100 GiB / 3,000 IOPS represents a deliberate investment in performance; destroying the instance also destroys the volume (delete_on_termination = true). |
| **Blast-radius asymmetry** | Accidentally destroying a web or cache tier causes degraded service; accidentally destroying the database tier causes a full outage and potential permanent data loss. |

### How the guard works in this module

Terraform does not support dynamic `lifecycle` blocks – they cannot be
interpolated at runtime. To work around this constraint without writing five
separate hardcoded resource blocks, the module splits the `instances` input
variable into two local maps at plan time:

```
local.normal_instances    → aws_instance.normal    (no lifecycle guard)
local.protected_instances → aws_instance.protected (prevent_destroy = true)
```

The separation happens entirely in `locals {}` inside `main.tf`, so the
**caller still provides one single variable** (`var.instances`). Setting
`prevent_destroy = true` on exactly one entry in `terraform.tfvars` is all
that is needed; the module routes it to the correct resource automatically.

An input validation block ensures at most one instance carries the flag
(having multiple protected instances would require multiple isolated resource
blocks, defeating the single-variable design).

---

## Volume type quick reference

| Instance | Volume type | Rationale |
|---|---|---|
| `web-server` | gp3 | Cost-efficient; 3,000 IOPS baseline suits a lightly loaded web front-end |
| `app-server` | gp2 | General-purpose SSD; adequate for mid-tier application workloads |
| `db-server` | **io2** | Provisioned IOPS SSD (3,000 IOPS); highest durability (99.999%) for production databases |
| `cache-server` | gp3 | Cheap OS disk; actual cache data lives in RAM |
| `analytics-server` | st1 | Throughput-optimised HDD; ideal for large sequential batch reads |

---

## Outputs

After `terraform apply`, retrieve instance details with:

```bash
# All instance IDs (name → ID)
terraform output -json instance_ids

# All private IPs (name → IP)
terraform output -json private_ips

# Combined summary
terraform output -json instance_summary
```

---

## Extending the module

To add a sixth instance, append one more entry to the `instances` map in
`terraform.tfvars`.  No changes to `main.tf`, `variables.tf`, or `outputs.tf`
are required.  To move the lifecycle guard to a different instance, set
`prevent_destroy = false` on the current holder and `prevent_destroy = true`
on the new one, then run `terraform plan` to confirm the change.

---

## Region / AMI note

The AMI IDs in `terraform.tfvars` are Amazon Linux 2023 images valid for
**us-east-1** as of this writing.  For other regions, replace the AMI IDs with
region-specific equivalents.  You can look them up with:

```bash
aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-*-x86_64" \
  --query "sort_by(Images, &CreationDate)[-1].ImageId" \
  --region <your-region>
```
