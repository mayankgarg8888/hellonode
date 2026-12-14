################################################################################
# ci_policy.tf
#
# Least-privilege IAM policy for the `ci` user (Task 4).
#
# This policy grants ONLY what a CI pipeline needs:
#   1. Push a Docker image to a specific ECR repository (my-app)
#   2. Deploy a new task definition to a specific ECS service (my-app-service)
#   3. Read (not write) a specific S3 bucket (my-app-build-artifacts)
#
# The `ci` user is intentionally REMOVED from group1 (which carries a broad
# Allow * policy) and placed in a dedicated group that only has this policy.
# This ensures group1's wide permissions do not bleed onto ci.
################################################################################

# ---------------------------------------------------------------------------
# Dedicated group for ci — isolates it from group1's broad Allow *
# ---------------------------------------------------------------------------
resource "aws_iam_group" "ci_group" {
  name = "ci-pipeline"
}

resource "aws_iam_group_membership" "ci_group" {
  name  = "ci-pipeline-membership"
  group = aws_iam_group.ci_group.name
  users = [aws_iam_user.group1_users["ci"].name]
}

# ---------------------------------------------------------------------------
# The custom least-privilege policy (loaded from ci_policy.json)
# ---------------------------------------------------------------------------
resource "aws_iam_policy" "ci_pipeline" {
  name        = "CIPipelineLeastPrivilege"
  description = "Least-privilege policy for the ci user: ECR push, ECS deploy, S3 read-only."
  policy      = file("${path.module}/ci_policy.json")

  tags = merge(var.tags, {
    Name    = "CIPipelineLeastPrivilege"
    Purpose = "CI pipeline – ECR push, ECS deploy, S3 read"
  })
}

# ---------------------------------------------------------------------------
# Attach the policy to the ci-pipeline group
# ---------------------------------------------------------------------------
resource "aws_iam_group_policy_attachment" "ci_pipeline" {
  group      = aws_iam_group.ci_group.name
  policy_arn = aws_iam_policy.ci_pipeline.arn
}

# ---------------------------------------------------------------------------
# Output the policy ARN for reference
# ---------------------------------------------------------------------------
output "ci_pipeline_policy_arn" {
  description = "ARN of the least-privilege CI pipeline policy."
  value       = aws_iam_policy.ci_pipeline.arn
}
