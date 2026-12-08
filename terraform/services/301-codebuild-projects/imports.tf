# CodeBuild auto-created these log groups before they were managed here.
# Importing preserves build log history. Safe to remove once applied in
# both accounts.
import {
  for_each = toset(local.repos)

  to = module.codebuild_logs[each.key].aws_cloudwatch_log_group.this
  id = "/aws/codebuild/${each.key}-${module.standards.account_env_suffix}"
}
