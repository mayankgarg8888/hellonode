# IAM Module Notes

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
