# IAM Module Notes

---

## Task 5 — Bug Fix: roleB → roleC Trust Policy

### The broken snippet (as given)

```hcl
data "aws_iam_policy_document" "roleC_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::000000000000:user/roleB"]  # BUG 1
    }
  }
}

resource "aws_iam_role" "roleC" {
  name               = "roleC"
  assume_role_policy = data.aws_iam_policy_document.roleC_trust.json
}

resource "aws_iam_role_policy" "roleC_s3" {
  name = "roleC-s3-access"
  role = aws_iam_role.roleC.id
  policy = jsonencode({
    Version = "2012-10-     # BUG 2 — string broken across lines
    17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:*"
      Resource = "*"
    }]
  })
}
```

---

### Bug 1 — Wrong principal type in the trust policy: `user/roleB` should be `role/roleB`

**Location:** `data.aws_iam_policy_document.roleC_trust`, inside `identifiers`.

**The broken line:**
```
"arn:aws:iam::000000000000:user/roleB"
```

**The fix:**
```
"arn:aws:iam::000000000000:role/roleB"
```

**Why it was failing:**

IAM ARNs encode the principal *type* in the path segment between the account ID and the name. `user/roleB` and `role/roleB` are entirely different ARNs pointing at entirely different AWS resource types — an IAM user vs. an IAM role. When AWS STS evaluates a cross-account `AssumeRole` call, it looks at the ARN of the actual calling principal and checks whether it matches any entry in the role's trust policy. The calling principal is `arn:aws:iam::000000000000:role/roleB` (a role). The trust policy listed `arn:aws:iam::000000000000:user/roleB` (a user). Those two ARNs do not match — AWS does exact string comparison on ARNs in trust policies. The result is an immediate `AccessDenied` on every `sts:AssumeRole` call, regardless of what permissions roleB has in Account A, because the trust boundary in Account B never opens.

An additional effect: if no IAM user named `roleB` exists in Account A, AWS may also throw a validation warning at policy creation time, or silently store an unresolvable principal — either way, the cross-account assume can never succeed.

---

### Bug 2 — Broken `Version` string in the permissions policy: `"2012-10-17"` split across two lines

**Location:** `resource.aws_iam_role_policy.roleC_s3`, inside the `jsonencode({...})` block.

**The broken lines:**
```hcl
Version = "2012-10-
17"
```

**The fix:**
```hcl
Version = "2012-10-17"
```

**Why it was failing:**

In HCL, a string literal must open and close on the same line (unless you use a heredoc). The fragment `"2012-10-` closes the string at the quote after `10-`, leaving `17"` as a bare, unquoted token on the next line — this is a **syntax error** and `terraform validate` will refuse to parse the file at all.

Even if the parser somehow accepted it (e.g. in a tool that tried to reconstruct the intent), the resulting JSON would contain `"Version": "2012-10-"` with `17` as a dangling token. AWS IAM recognises only two valid `Version` values:

| Value | Meaning |
|---|---|
| `"2012-10-17"` | Current version — supports policy variables like `${aws:username}` |
| `"2008-10-17"` | Legacy version — no policy variables |

Any other value causes IAM to reject the policy document outright with a `MalformedPolicyDocument` error. The permissions policy would never be created, so roleC would exist as a shell with no permissions — `s3:*` would be denied even after a successful assume.

---

### Fixed snippet

```hcl
data "aws_iam_policy_document" "roleC_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::000000000000:role/roleB"]  # FIXED: user/ → role/
    }
  }
}

resource "aws_iam_role" "roleC" {
  name               = "roleC"
  assume_role_policy = data.aws_iam_policy_document.roleC_trust.json
}

resource "aws_iam_role_policy" "roleC_s3" {
  name = "roleC-s3-access"
  role = aws_iam_role.roleC.id
  policy = jsonencode({
    Version = "2012-10-17"   # FIXED: string is complete on one line
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:*"
      Resource = "*"
    }]
  })
}
```

See `account-b/task5_bugfix.tf` for the production-quality fixed version scoped to a specific bucket (using `s3:*` on `Resource = "*"` is itself bad practice — see that file for the correct resource ARN).

---



### Policy files

| File | Purpose |
|---|---|
| `account-a/ci_policy.json` | The raw policy document — every statement justified below |
| `account-a/ci_policy.tf` | Terraform that creates the policy, a dedicated `ci-pipeline` group, and attaches it to the `ci` user |

### Why ci is moved out of group1

`group1` carries a broad `Allow *` policy (with only console actions denied).
Attaching a tight least-privilege policy on top of that would be meaningless —
the `Allow *` from group1 would already permit everything. So `ci` is moved
into its own dedicated `ci-pipeline` group that has **only** the
`CIPipelineLeastPrivilege` policy attached. `engine` remains in group1.

---

### Statement-by-statement justification

#### `ECRAuth` — `ecr:GetAuthorizationToken` on `Resource: "*"`

The Docker CLI calls `aws ecr get-login-password` before every push. This
action returns a temporary token for authenticating to any ECR registry — it
does not scope to a specific repository. AWS requires `Resource: "*"` for this
action; there is no way to restrict it to a single repo. This is a known AWS
limitation, not a policy looseness.

#### `ECRPushToSpecificRepo` — push actions on one repository ARN

Scoped to `arn:aws:ecr:ap-south-1:000000000000:repository/my-app` only.

The push workflow requires this exact sequence of API calls:
`BatchCheckLayerAvailability` → `InitiateLayerUpload` → `UploadLayerPart` →
`CompleteLayerUpload` → `PutImage`. All five are included; removing any one
breaks the push mid-flight. `BatchGetImage`, `GetDownloadUrlForLayer`,
`DescribeImages`, `DescribeRepositories`, and `ListImages` are included because
the Docker CLI and many CI tools call them to check whether a layer already
exists before re-uploading (layer deduplication), and to verify the push
succeeded. They are read-only actions.

#### `ECSRegisterTaskDefinition` — on `Resource: "*"`

ECS task definitions are not associated with a cluster or service ARN — they
are account-level resources named by family and revision
(`arn:aws:ecs:...:task-definition/my-app:42`). AWS does not support scoping
`ecs:RegisterTaskDefinition` to a specific task definition family ARN at the
time of registration (you don't know the revision number before you register
it). `Resource: "*"` is therefore required. `DescribeTaskDefinition` and
`ListTaskDefinitions` are read-only and needed to confirm the registration
succeeded and to find the new revision ARN to pass to `UpdateService`.

#### `ECSDeployToSpecificService` — `ecs:UpdateService` + `ecs:DescribeServices` on one service ARN

Scoped to `arn:aws:ecs:ap-south-1:000000000000:service/my-cluster/my-app-service`
only. `UpdateService` is the single call that triggers a new deployment by
pointing the service at the newly registered task definition revision.
`DescribeServices` is read-only and needed to poll deployment status (did the
new tasks reach RUNNING?). No other service in the account can be touched.

#### `ECSDescribeCluster` — read-only on one cluster ARN

Many CI tools call `DescribeClusters` to validate the cluster exists before
deploying. Scoped to the specific cluster ARN. Read-only.

#### `IAMPassRoleForECS` — `iam:PassRole` on the two ECS task roles, conditioned to `ecs-tasks.amazonaws.com`

`ecs:RegisterTaskDefinition` requires the caller to pass an execution role (and
optionally a task role) to ECS. Without `iam:PassRole`, the registration call
fails with `AccessDenied` even though the ECS permissions are present. The
Condition `iam:PassedToService: ecs-tasks.amazonaws.com` ensures this
permission can **only** be used to pass roles to ECS — not to EC2, Lambda, or
any other service. The two ARNs are explicitly named; the ci user cannot pass
any other role.

#### `S3ReadBuildArtifacts` — read-only on one bucket

Scoped to `arn:aws:s3:::my-app-build-artifacts` and its objects. Five
read-only actions: `GetObject` (download a file), `GetObjectVersion` (download
a specific version), `GetObjectTagging` (read tags), `ListBucket` (list
contents), `GetBucketLocation` (required by the AWS SDK before every bucket
operation to resolve the correct endpoint). No write, delete, or ACL actions.

---

### What was deliberately left out and why

| Omitted action | Why it was excluded |
|---|---|
| `ecr:DeleteRepository`, `ecr:BatchDeleteImage` | CI only needs to push new images, never delete old ones. Deletion should require a human or a separate lifecycle-management role. |
| `ecr:SetRepositoryPolicy`, `ecr:PutLifecyclePolicy` | Policy and lifecycle changes are infrastructure changes — they belong in Terraform, not in a CI pipeline. |
| `ecr:CreateRepository` | Repositories are provisioned by Terraform. CI only pushes to an already-existing one. Allowing creation would let a misconfigured pipeline create arbitrary new repos. |
| `ecs:DeleteService`, `ecs:DeregisterTaskDefinition`, `ecs:StopTask` | Destructive operations. A buggy pipeline should not be able to tear down the service it is deploying to. |
| `ecs:CreateService`, `ecs:DeleteCluster`, `ecs:CreateCluster` | Infrastructure provisioning. These belong in Terraform, not in a deploy step. |
| `ecs:RunTask`, `ecs:StartTask` | The CI pipeline deploys via `UpdateService`, not by launching one-off tasks. Granting `RunTask` would allow arbitrary workloads to be launched on the cluster. |
| `s3:PutObject`, `s3:DeleteObject` | The CI pipeline **reads** build artifacts, it does not produce them in this bucket. Write access is left to the build step that populates the bucket (a separate role). |
| `s3:PutBucketPolicy`, `s3:PutBucketAcl`, `s3:DeleteBucket` | Bucket management operations. No CI pipeline should be able to modify the security posture of a bucket. |
| `s3:*` on all buckets | All S3 permissions are scoped to the single named artifact bucket. The ci user cannot list or access any other bucket in the account. |
| `iam:*` (except the scoped PassRole) | The CI user has no need to create, modify, or inspect IAM resources. The only IAM action needed is the narrowly conditioned `iam:PassRole`. |
| `sts:AssumeRole` | CI does not need to assume any other role. If OIDC federation were used instead of IAM users, the OIDC token exchange would handle identity — no AssumeRole needed from the user itself. |
| `logs:*`, `cloudwatch:*` | CI does not need to read or write logs — the ECS agent handles that via the task execution role. Granting it here would expand the blast radius for no benefit. |
| Wildcard resources (`Resource: "*"`) | Used only where AWS itself requires it (`ecr:GetAuthorizationToken`, `ecs:RegisterTaskDefinition`). Every other statement is scoped to a specific ARN. |

---

## Module layout

```
terraform-iam-module/
├── account-a/          # Account A (000000000000)
│   ├── main.tf         # users, groups, roleA, roleB
│   ├── variables.tf
│   └── outputs.tf
├── account-b/          # Account B (111111111111)
│   ├── main.tf         # S3 bucket, roleC
│   ├── variables.tf
│   └── outputs.tf
└── NOTES.md            ← you are here
```

Run Account A first (roleB's ARN is an input to Account B):

```bash
cd account-a && terraform init && terraform apply
# copy role_b_arn output, then:
cd ../account-b && terraform init && terraform apply
```

---

## Identity and access design at a glance

### Account A (000000000000)

| Principal | Type | Auth method | Permissions |
|---|---|---|---|
| `engine` | IAM user | Access key only | group1 policy (programmatic PowerUser, console denied) |
| `ci` | IAM user | Access key only | group1 policy (programmatic PowerUser, console denied) |
| `alice` | IAM user | Password + access key | group2 (AdministratorAccess) |
| `bob` | IAM user | Password + access key | group2 (AdministratorAccess) |
| `roleA` | IAM role | sts:AssumeRole | AdministratorAccess **minus** all `iam:*` actions |
| `roleB` | IAM role | sts:AssumeRole | Only `sts:AssumeRole` on roleC in Account B |

### Account B (111111111111)

| Principal | Type | Trusted by | Permissions |
|---|---|---|---|
| `roleC` | IAM role | roleB ARN only | Full access to `my-protected-app-data-bucket` |

---

## Q1 — Would you actually give `engine` and `ci` IAM users with long-lived access keys in production? No. Here is what you would do instead.

**Short answer:** Long-lived IAM access keys are a significant security liability.
In a real production environment you would eliminate them entirely for both
`engine` (application/service workload) and `ci` (CI/CD pipeline).

### Why long-lived keys are dangerous

A static access key never expires on its own.  If it leaks — through a
mis-committed `.env` file, a compromised artifact store, a public S3 bucket, or
even a job log — an attacker has indefinite, undetected access until someone
manually rotates or deletes the key.  AWS credential scanners find millions of
exposed keys every year.  The blast radius of a leaked key is bounded only by
whatever IAM permissions are attached to it.

### What to use instead

**For `engine` (application running on AWS infrastructure):**

Use an **IAM role attached directly to the compute resource**, never a user.

| Compute surface | Mechanism |
|---|---|
| EC2 instance | Instance Profile (attached IAM role) |
| ECS / Fargate task | Task Role |
| Lambda function | Execution Role |
| EKS pod | IRSA (IAM Roles for Service Accounts) |

The AWS SDK automatically retrieves and rotates short-lived credentials from the
instance metadata service (IMDS) or the token projection.  No key to store, no
key to rotate, no key to leak.

**For `ci` (CI/CD pipeline — e.g., GitHub Actions, Jenkins, GitLab CI):**

Use **OIDC federation** (OpenID Connect), never an access key.

The CI provider acts as an OIDC identity provider.  The pipeline exchanges a
short-lived OIDC token (issued per-job, valid for minutes) for temporary AWS
credentials via `sts:AssumeRoleWithWebIdentity`.  The credentials expire when
the job ends.

```
GitHub Actions job
  → presents OIDC token to AWS STS
  → STS verifies token against GitHub's JWKS endpoint
  → returns temporary credentials (15 min – 1 hr)
  → pipeline uses credentials, they expire automatically
```

No secrets stored in CI environment variables.  No rotation required.  An
attacker who steals the token after the job ends gets nothing useful.  You can
also lock the trust policy to a specific repository and branch:

```json
"Condition": {
  "StringLike": {
    "token.actions.githubusercontent.com:sub":
      "repo:myorg/myrepo:ref:refs/heads/main"
  }
}
```

**Summary:**

| User | Production replacement | Why better |
|---|---|---|
| `engine` | IAM Instance Profile / Task Role / IRSA | No static secret exists; credentials auto-rotate via IMDS |
| `ci` | OIDC federation (AssumeRoleWithWebIdentity) | Per-job short-lived creds; no secret stored in CI |

The IAM users with access keys in this Terraform config are intentionally
present **to satisfy the spec** and to demonstrate how groups and programmatic
access are modeled.  In a real deployment, delete the `aws_iam_user`,
`aws_iam_access_key`, and `aws_iam_group_membership` resources for `engine` and
`ci`, and replace them with the appropriate role-based mechanism above.

---

## Q2 — In roleC's trust policy, why does it matter whether you trust the whole Account A root vs. roleB's specific ARN?

### How AWS evaluates cross-account trust

A cross-account `sts:AssumeRole` call requires **two independent Allow
decisions** to succeed:

1. **The role's trust policy** (resource-based, in Account B) must Allow the
   calling principal to assume the role.
2. **The caller's identity policy** (in Account A) must Allow
   `sts:AssumeRole` on the target role ARN.

Both must say Allow.  One Deny anywhere kills the call.

### Trusting the Account A root

```json
"Principal": { "AWS": "arn:aws:iam::000000000000:root" }
```

Trusting the root **does not** mean only the root user can assume the role.
In AWS, the account root principal in a trust policy means:
*"I delegate the allow/deny decision entirely to Account A's identity
policies."*

The practical effect: **any IAM principal in Account A** that has been granted
`sts:AssumeRole` on `roleC`'s ARN — whether by an inline policy, a group
policy, a permission boundary, or an SCP — can assume roleC.

That is a wide trust surface.  Today it might only be roleB.  But if an
administrator later attaches `sts:AssumeRole` to a developer's policy, a
Lambda execution role, or a misconfigured automation account, roleC becomes
accessible to all of them too — without any change to Account B.  Account B
has effectively outsourced its security boundary entirely to Account A's IAM
hygiene.

### Trusting roleB's specific ARN

```json
"Principal": {
  "AWS": "arn:aws:iam::000000000000:role/roleB"
}
```

This locks the trust to **exactly one principal**.  AWS evaluates this as a
direct ARN match.  No other principal in Account A — not an admin, not a
service role, not even the account root user — can assume roleC, regardless of
what permissions they have in Account A.

The two-account security model becomes:

```
Account A controls: who can assume roleB
Account B controls: only roleB can assume roleC
```

Each account retains its own security boundary.  A misconfiguration or
privilege escalation in Account A cannot automatically propagate to Account B
resources.

### Concrete attack scenario showing the difference

Suppose a developer in Account A has `AdministratorAccess` and therefore has
`sts:AssumeRole` on `*`.

| Trust policy in roleC | Can that developer access the S3 bucket in Account B? |
|---|---|
| `"AWS": "arn:aws:iam::000000000000:root"` | **Yes** — Account A's identity policy allows it, Account B's trust policy delegates to Account A, so the call succeeds. |
| `"AWS": "arn:aws:iam::000000000000:role/roleB"` | **No** — The developer's user ARN does not match roleB's ARN.  Account B's trust policy rejects the call before Account A's policy is even relevant. |

### Recommendation

Always trust the **most specific ARN** you can in a cross-account trust policy.
Use the account root only when you intentionally want to delegate the full
trust decision to the other account — which is rarely the right choice for
sensitive resources.

---

## Usage

### Cross-account assume flow (end-to-end)

```bash
# 1. Assume roleB in Account A (from engine or ci)
aws sts assume-role \
  --role-arn arn:aws:iam::000000000000:role/roleB \
  --role-session-name my-session

# 2. Export the returned temporary credentials, then assume roleC in Account B
aws sts assume-role \
  --role-arn arn:aws:iam::111111111111:role/roleC \
  --role-session-name cross-account-session

# 3. Export those credentials and access the S3 bucket
aws s3 ls s3://my-protected-app-data-bucket/
```

### Verify roleA cannot perform IAM actions

```bash
# After assuming roleA:
aws iam list-users
# Expected: AccessDenied – the DenyAllIAMActions inline policy blocks this.
```
