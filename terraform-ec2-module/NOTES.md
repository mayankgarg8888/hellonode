# Module Notes

---

## Remote State Backend – S3 with Native Locking

> **Note on `dynamodb_table` deprecation:** As of Terraform 1.11, the
> `dynamodb_table` backend parameter is deprecated. This module uses
> `use_lockfile = true` instead, which leverages S3's native conditional
> writes for locking. No DynamoDB table is required.

### The problem with local state and concurrent applies

By default Terraform stores state in a local `terraform.tfstate` file on disk.
If two engineers (or two CI/CD pipeline runs) execute `terraform apply` at the
same time, **both processes read the same last-known state before either has
finished writing**. The sequence looks like this:

```
Engineer A                          Engineer B
──────────────────────────────────  ──────────────────────────────────
1. terraform apply
   reads terraform.tfstate (v1)
                                    2. terraform apply
                                       reads terraform.tfstate (v1)
3. creates web-server (i-aaa)
   writes terraform.tfstate (v2)
                                    4. creates web-server (i-bbb)  ← duplicate!
                                       writes terraform.tfstate (v2)
                                       (overwrites A's v2 completely)
```

The result is **state corruption**: Engineer B's write stomps Engineer A's
write. The state file now records only `i-bbb`, but `i-aaa` is still running
in AWS with no state entry. Terraform considers it an orphan – it will never
manage or destroy it, and it silently accumulates cost and drift.

Depending on timing the outcomes can include:
- **Duplicate resources** – two instances created for the same logical resource.
- **Lost resources** – one apply's work is invisible to future plans.
- **Plan/apply disagreements** – Terraform tries to "fix" drift it caused itself.
- **Secret leakage** – two engineers with local copies of the state file each
  have a full plaintext copy of all outputs (IPs, passwords, keys).

### How the S3 backend with native locking fixes this

Two mechanisms work together:

#### 1. Shared, versioned state (S3)

The `terraform.tfstate` file lives in S3 instead of on disk. Every `terraform
init` after the first one points all operators and all CI runners at the
**same single source of truth**. S3 versioning is enabled in the bootstrap
config, so every successful apply appends a new version; any state can be
rolled back with `aws s3api get-object --version-id ...`.

#### 2. Native S3 state locking (`use_lockfile = true`)

Before writing state, Terraform attempts to create a lock file object at
`ec2-module/terraform.tfstate.tflock` in S3 using an **atomic conditional
write** (`If-None-Match: *`). S3 only creates the object if it does not already
exist — this check and write happen atomically at the S3 level.

```
terraform apply  →  PUT terraform.tfstate.tflock  (If-None-Match: *)
                    ✓ object created → lock acquired
                    → plan → apply → write state → DELETE .tflock
```

If a second operator runs apply while the lock file exists, S3 rejects the
conditional write and Terraform immediately surfaces:

```
Error: Error acquiring the state lock

  Lock Info:
    ID:        c1f2d3e4-...
    Path:      ec2-module/terraform.tfstate
    Operation: OperationTypeApply
    Who:       engineer-a@hostname
    Created:   2026-12-12 10:03:21
```

The second operator must wait until the first apply finishes (lock released) or
force-unlock after confirming the first run truly died mid-flight
(`terraform force-unlock <lock-id>`).

#### Why `use_lockfile` replaces DynamoDB

| | DynamoDB locking (`dynamodb_table`) | Native S3 locking (`use_lockfile`) |
|---|---|---|
| Status | **Deprecated** as of Terraform 1.11 | Current recommended approach |
| Extra AWS resource | DynamoDB table required | None — lock file lives in the same S3 bucket |
| Cost | DynamoDB read/write capacity units per lock op | Negligible — S3 PUT/DELETE pricing |
| Failure modes | DynamoDB outage can block all applies | S3 outage already blocks state reads anyway |
| Minimum Terraform version | Any | >= 1.11 |

#### Summary

| Scenario | Local state | S3 + native locking backend |
|---|---|---|
| Two concurrent applies | State corruption, duplicate resources | Second apply blocked until first completes |
| State shared across team | Manual file copying required | Automatic – everyone uses the same S3 object |
| State history / rollback | None (file overwritten) | Full version history via S3 versioning |
| State encryption at rest | Plaintext on disk | AES-256 encrypted in S3 |
| Audit trail | None | S3 access logs + CloudTrail |
| Extra infrastructure needed | None | S3 bucket only (no DynamoDB table) |

### First-time setup

```bash
# 1. Create the S3 bucket (run once per environment) — no DynamoDB needed
cd terraform-ec2-module/bootstrap/
terraform init
terraform apply

# 2. Initialise the main module with the remote backend
cd ..
terraform init          # Terraform will offer to migrate existing local state
terraform plan
terraform apply
```

---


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
**ap-south-1** as of this writing.  For other regions, replace the AMI IDs with
region-specific equivalents.  You can look them up with:

```bash
aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-*-x86_64" \
  --query "sort_by(Images, &CreationDate)[-1].ImageId" \
  --region <your-region>
```
