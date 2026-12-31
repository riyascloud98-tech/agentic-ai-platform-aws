output "github_variables" {
  description = "Repository variables the deploy workflows read (Settings → Secrets and variables → Actions → Variables). None of them is secret."
  value = {
    AWS_REGION               = var.region
    AWS_ROLE_ARN             = aws_iam_role.deploy.arn
    TF_STATE_BUCKET          = aws_s3_bucket.state.bucket
    TF_STATE_KEY             = local.state_key
    PERMISSIONS_BOUNDARY_ARN = aws_iam_policy.task_boundary.arn
  }
}

output "gh_commands" {
  description = "Or set them with the GitHub CLI."
  value = join("\n", [
    "gh variable set AWS_REGION -R ${var.github_repository} --body '${var.region}'",
    "gh variable set AWS_ROLE_ARN -R ${var.github_repository} --body '${aws_iam_role.deploy.arn}'",
    "gh variable set TF_STATE_BUCKET -R ${var.github_repository} --body '${aws_s3_bucket.state.bucket}'",
    "gh variable set TF_STATE_KEY -R ${var.github_repository} --body '${local.state_key}'",
    "gh variable set PERMISSIONS_BOUNDARY_ARN -R ${var.github_repository} --body '${aws_iam_policy.task_boundary.arn}'",
  ])
}
