locals {
  app         = var.platform.app
  env         = var.platform.env
  full_name   = "${local.app}-${local.env}-${var.name}"
  vpc_id      = var.platform.vpc_id
  subnet_ids  = nonsensitive([for s in var.platform.private_subnets : s.id])
  kms_key_arn = coalesce(var.kms_key_arn, var.platform.kms_alias_primary.target_key_arn)

  # Only the transitions that were set become lifecycle_policy blocks
  lifecycle_policies = {
    for k, v in {
      transition_to_ia                    = var.lifecycle_policy.transition_to_ia
      transition_to_archive               = var.lifecycle_policy.transition_to_archive
      transition_to_primary_storage_class = var.lifecycle_policy.transition_to_primary_storage_class
    } : k => v if v != null
  }
}

# -------------------------------------------------------
# File system
# -------------------------------------------------------

resource "aws_efs_file_system" "this" {
  # creation_token is left unset on purpose. AWS generates one for new file
  # systems, and an imported file system keeps its existing token with no diff.
  encrypted                       = true
  kms_key_id                      = local.kms_key_arn
  performance_mode                = var.performance_mode
  throughput_mode                 = var.throughput_mode
  provisioned_throughput_in_mibps = var.throughput_mode == "provisioned" ? var.provisioned_throughput_in_mibps : null

  dynamic "lifecycle_policy" {
    for_each = local.lifecycle_policies
    content {
      transition_to_ia                    = lifecycle_policy.key == "transition_to_ia" ? lifecycle_policy.value : null
      transition_to_archive               = lifecycle_policy.key == "transition_to_archive" ? lifecycle_policy.value : null
      transition_to_primary_storage_class = lifecycle_policy.key == "transition_to_primary_storage_class" ? lifecycle_policy.value : null
    }
  }

  tags = {
    Name = local.full_name
  }
}

resource "aws_efs_backup_policy" "this" {
  file_system_id = aws_efs_file_system.this.id

  backup_policy {
    status = var.enable_automatic_backups ? "ENABLED" : "DISABLED"
  }
}

resource "aws_efs_file_system_policy" "this" {
  file_system_id = aws_efs_file_system.this.id
  policy         = data.aws_iam_policy_document.file_system_policy.json
}

# -------------------------------------------------------
# Mount targets
# -------------------------------------------------------

resource "aws_efs_mount_target" "this" {
  for_each = toset(local.subnet_ids)

  file_system_id = aws_efs_file_system.this.id
  subnet_id      = each.value
  security_groups = concat(
    [aws_security_group.mount_targets.id],
    var.additional_mount_target_security_group_ids
  )

  # Make sure the module security group already allows the known clients
  # before it is attached to an imported mount target.
  depends_on = [aws_vpc_security_group_ingress_rule.nfs_from_allowed_sgs]
}

# -------------------------------------------------------
# Access points
# -------------------------------------------------------

resource "aws_efs_access_point" "this" {
  for_each = var.access_points

  file_system_id = aws_efs_file_system.this.id

  # The file system DNS name only resolves once a mount target is available.
  # Waiting here keeps consumers from starting tasks before they can mount.
  depends_on = [aws_efs_mount_target.this]

  dynamic "posix_user" {
    for_each = each.value.posix_user != null ? [each.value.posix_user] : []
    content {
      uid            = posix_user.value.uid
      gid            = posix_user.value.gid
      secondary_gids = posix_user.value.secondary_gids
    }
  }

  dynamic "root_directory" {
    for_each = each.value.root_directory != null ? [each.value.root_directory] : []
    content {
      path = root_directory.value.path

      dynamic "creation_info" {
        for_each = root_directory.value.creation_info != null ? [root_directory.value.creation_info] : []
        content {
          owner_uid   = creation_info.value.owner_uid
          owner_gid   = creation_info.value.owner_gid
          permissions = creation_info.value.permissions
        }
      }
    }
  }

  tags = {
    Name = "${local.full_name}-${each.key}"
  }
}
