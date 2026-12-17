variable "platform" {
  description = "Object representing the CDAP platform module."
  type = object({
    app               = string
    env               = string
    kms_alias_primary = object({ target_key_arn = string })
    vpc_id            = string
    private_subnets   = map(object({ id = string }))
  })
}

variable "name" {
  description = "Identifier suffix for the EFS resources (e.g. 'efs' or 'shared-files'). Resources are named <app>-<env>-<name>."
  type        = string
}

# -------------------------------------------------------
# File system
# -------------------------------------------------------

variable "kms_key_arn" {
  description = <<-EOT
    Optional KMS key ARN used to encrypt the file system at rest. Defaults to the
    platform primary key. Only set this when importing an existing file system that
    was created with a different key. Changing the key on an existing file system
    forces replacement, so moving to the platform key later requires a new file
    system and a data copy.
  EOT
  type        = string
  default     = null
}

variable "performance_mode" {
  description = "File system performance mode. generalPurpose is recommended. Changing this forces replacement."
  type        = string
  default     = "generalPurpose"

  validation {
    condition     = contains(["generalPurpose", "maxIO"], var.performance_mode)
    error_message = "performance_mode must be generalPurpose or maxIO."
  }
}

variable "throughput_mode" {
  description = "File system throughput mode. bursting matches the AWS default, which keeps imports of older file systems in place."
  type        = string
  default     = "bursting"

  validation {
    condition     = contains(["bursting", "elastic", "provisioned"], var.throughput_mode)
    error_message = "throughput_mode must be bursting, elastic, or provisioned."
  }
}

variable "provisioned_throughput_in_mibps" {
  description = "Throughput in MiB/s. Required when throughput_mode is provisioned and ignored otherwise."
  type        = number
  default     = null

  validation {
    condition     = var.throughput_mode != "provisioned" || var.provisioned_throughput_in_mibps != null
    error_message = "provisioned_throughput_in_mibps is required when throughput_mode is provisioned."
  }
}

variable "lifecycle_policy" {
  description = <<-EOT
    Optional lifecycle management settings. Each value is an AWS transition
    string such as AFTER_30_DAYS or AFTER_1_ACCESS. Leave unset to disable
    lifecycle management, which also matches most existing file systems.
  EOT
  type = object({
    transition_to_ia                    = optional(string)
    transition_to_archive               = optional(string)
    transition_to_primary_storage_class = optional(string)
  })
  default = {}
}

variable "enable_automatic_backups" {
  description = "Whether to enable AWS Backup automatic backups for the file system."
  type        = bool
  default     = true
}

# -------------------------------------------------------
# Access points
# -------------------------------------------------------

variable "access_points" {
  description = <<-EOT
    Map of access points to create, keyed by a short name (e.g. 'api', 'worker').
    posix_user sets the identity used for all file operations through the access point.
    root_directory.path is the directory exposed as the root of the mount.
    root_directory.creation_info creates that directory on first mount when it does
    not exist. All of these settings force replacement when changed, so match the
    existing values exactly when importing.
  EOT
  type = map(object({
    posix_user = optional(object({
      uid            = number
      gid            = number
      secondary_gids = optional(list(number))
    }))
    root_directory = optional(object({
      path = optional(string, "/")
      creation_info = optional(object({
        owner_uid   = number
        owner_gid   = number
        permissions = string
      }))
    }))
  }))
  default = {}
}

# -------------------------------------------------------
# Networking
# -------------------------------------------------------

variable "allowed_security_group_ids" {
  description = <<-EOT
    List of security group IDs permitted to mount the file system over NFS (TCP port 2049).
    Use this when client security groups are known upfront. When the client is the CDAP
    service module, pass this module's security_group_id in the volume configuration
    instead and the service module creates the rules.
  EOT
  type        = list(string)
  default     = []
}

variable "additional_mount_target_security_group_ids" {
  description = <<-EOT
    Additional security group IDs to attach to every mount target alongside the
    module managed security group. Intended for migrations. Keep the legacy EFS
    security group here until all clients reference the module security group,
    then remove it.
  EOT
  type        = list(string)
  default     = []
}

# -------------------------------------------------------
# File system policy
# -------------------------------------------------------

variable "allow_anonymous_access" {
  description = <<-EOT
    Whether clients may mount without IAM authorization. When true the file system
    policy allows ClientMount, ClientWrite, and ClientRootAccess for any principal
    that connects through a mount target. This matches the EFS default behavior
    and keeps existing ECS mounts working when a file system is imported. Set to
    false once every client mounts with iam = "ENABLED" and has the EFS client
    actions in its task or function role. The deny for unencrypted transport is
    always applied regardless of this setting.
  EOT
  type        = bool
  default     = true
}

variable "additional_file_system_policies" {
  description = "List of additional IAM policy documents (JSON) merged into the file system policy."
  type        = list(string)
  default     = []
}
