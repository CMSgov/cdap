# File system policy. Attaching any policy replaces the EFS default, which
# allows every anonymous client that can reach a mount target. The allow
# statement below restores that behavior when allow_anonymous_access is true
# so imported file systems keep working. The deny statement is always present.
data "aws_iam_policy_document" "file_system_policy" {
  source_policy_documents = var.additional_file_system_policies

  dynamic "statement" {
    for_each = var.allow_anonymous_access ? [1] : []
    content {
      sid    = "AllowMountTargetAccess"
      effect = "Allow"

      principals {
        type        = "AWS"
        identifiers = ["*"]
      }

      actions = [
        "elasticfilesystem:ClientMount",
        "elasticfilesystem:ClientWrite",
        "elasticfilesystem:ClientRootAccess",
      ]

      resources = [aws_efs_file_system.this.arn]

      condition {
        test     = "Bool"
        variable = "elasticfilesystem:AccessedViaMountTarget"
        values   = ["true"]
      }
    }
  }

  statement {
    sid    = "DenyUnencryptedTransport"
    effect = "Deny"

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    actions   = ["*"]
    resources = [aws_efs_file_system.this.arn]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}
