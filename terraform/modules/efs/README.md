# Terraform module for Amazon EFS resources

This module provisions an **Amazon EFS** file system with VPC mount targets, optional access points, automatic backups, a dedicated security group, and a file system policy that rejects any client that does not encrypt traffic in transit.

## Architecture

```text
+-----------------------------------------------------------------+
|                  ECS Task / Lambda Compute (VPC)                 |
|      task role: elasticfilesystem:ClientMount / ClientWrite      |
+-----------------------------------------------------------------+
                                 |
                                 | NFS over TLS (TCP port 2049)
                                 v
+-----------------------------------------------------------------+
|     Mount Targets (aws_efs_mount_target) in Private Subnets      |
|     Security group: <app>-<env>-<name>-mount-target              |
+-----------------------------------------------------------------+
                                 |
                                 v
+-----------------------------------------------------------------+
|          Access Points (aws_efs_access_point), optional          |
+-----------------------------------------------------------------+
                                 |
                                 v
+-----------------------------------------------------------------+
|              File System (aws_efs_file_system)                   |
|   Encrypted at rest with the platform KMS key                    |
|   File system policy: deny when aws:SecureTransport is false     |
+-----------------------------------------------------------------+
```

## Features

- Encrypts the file system at rest with the CDAP `platform` primary KMS key. An override is available only for importing file systems that already use a different key.
- Applies a file system policy to every file system it creates. The policy denies any mount that does not use TLS (`aws:SecureTransport` is false), so encryption in transit is enforced by the file system itself. Callers of this module do not need to write this policy.
- Creates mount targets in every private subnet resolved from the `platform` module.
- Creates a dedicated security group for the mount targets. NFS (TCP 2049) rules are created by the CDAP service module when the security group ID is passed in a volume, or by the caller through `allowed_security_group_ids`.
- Enables EFS automatic backups by default.
- Creates access points from a simple map so each consumer can get its own POSIX identity and root directory.

## Usage with the service module

```hcl
module "efs" {
  source = "github.com/CMSgov/cdap//terraform/modules/efs?ref=<TAG>"

  platform = module.platform
  name     = "efs"

  access_points = {
    api = {
      posix_user = { uid = 1000, gid = 1000 }
      root_directory = {
        path = "/api"
        creation_info = { owner_uid = 1000, owner_gid = 1000, permissions = "0755" }
      }
    }
  }
}

module "api" {
  source = "github.com/CMSgov/cdap//terraform/modules/service?ref=<TAG>"

  platform    = module.platform
  cluster_arn = data.aws_ecs_cluster.this.arn
  cpu         = 512
  memory      = 1024

  mount_points = [
    { containerPath = "/mnt/efs", sourceVolume = "efs" }
  ]

  volumes = [
    {
      name = "efs"
      efs_volume_configuration = {
        file_system_id    = module.efs.id
        security_group_id = module.efs.security_group_id
        authorization_config = {
          access_point_id = module.efs.access_point_ids["api"]
          iam             = "ENABLED"
        }
      }
    }
  ]
}
```

When `security_group_id` is set on the volume the service module creates the task egress rule and the mount target ingress rule on port 2049. It also adds `elasticfilesystem:ClientMount`, `ClientWrite`, and `ClientRootAccess` for the file system to the task role, scoped to the access point when one is used. Transit encryption is always enabled on the ECS volume.

For clients outside the service module, such as Lambda, pass the client security group in `allowed_security_group_ids` or write a standalone `aws_vpc_security_group_ingress_rule` against `module.efs.security_group_id`, and grant the EFS client actions in the client role yourself.

## Anonymous access and IAM authorization

EFS allows every anonymous client that can reach a mount target until a file system policy is attached. Because this module always attaches a policy, it includes an explicit allow for mount target access when `allow_anonymous_access` is true (the default). This keeps existing ECS tasks that mount without `iam = "ENABLED"` working after an import.

Once every client mounts with `iam = "ENABLED"` and has the EFS client actions in its role, set `allow_anonymous_access = false`. From then on, only principals granted access in IAM can mount the file system. The `services/611-tftesting-service` example runs in this mode.

## KMS key

New file systems always use the platform primary key. `kms_key_id` cannot be changed on an existing file system, so a file system that was created with a different key must be imported with `kms_key_arn` set to that key. Moving it to the platform key later means creating a new file system with this module and copying the data (for example with AWS DataSync), then switching consumers over.

## Importing an existing file system

The module is written so an existing file system, its mount targets, and its access points can be imported without replacement. Settings that force replacement are exposed as variables and default to the AWS defaults.

### 1. Collect the current values

```sh
FS_ID=fs-0123456789abcdef0
aws efs describe-file-systems --file-system-id "$FS_ID" \
  --query 'FileSystems[0].{Name:Name,Token:CreationToken,Kms:KmsKeyId,Perf:PerformanceMode,Throughput:ThroughputMode,Provisioned:ProvisionedThroughputInMibps}'
aws efs describe-lifecycle-configuration --file-system-id "$FS_ID"
aws efs describe-backup-policy --file-system-id "$FS_ID"
aws efs describe-file-system-policy --file-system-id "$FS_ID"
aws efs describe-mount-targets --file-system-id "$FS_ID" \
  --query 'MountTargets[].{Id:MountTargetId,Subnet:SubnetId}'
aws efs describe-access-points --file-system-id "$FS_ID" \
  --query 'AccessPoints[].{Id:AccessPointId,Name:Name,Posix:PosixUser,Root:RootDirectory}'
```

### 2. Write the module block to match

- `name` must produce the existing `Name` tag (`<app>-<env>-<name>`), otherwise the tag is updated in place. This is safe but worth knowing.
- The creation token is not managed by the module. The imported token stays in state and does not cause a diff.
- Set `kms_key_arn` if the file system does not use the platform key.
- Set `performance_mode`, `throughput_mode`, and `lifecycle_policy` to the current values.
- Add one `access_points` entry per existing access point and copy `posix_user` and `root_directory` exactly, including `creation_info` when present.
- Keep `allow_anonymous_access = true` until every consumer mounts with IAM.
- Put the legacy EFS security group in `additional_mount_target_security_group_ids` so the mount targets keep accepting traffic from clients that still reference it.

### 3. Import

```sh
tofu import 'module.efs.aws_efs_file_system.this' "$FS_ID"
tofu import 'module.efs.aws_efs_backup_policy.this' "$FS_ID"
tofu import 'module.efs.aws_efs_mount_target.this["subnet-aaaa"]' fsmt-1111
tofu import 'module.efs.aws_efs_mount_target.this["subnet-bbbb"]' fsmt-2222
tofu import 'module.efs.aws_efs_access_point.this["api"]' fsap-3333
```

Only import `aws_efs_file_system_policy.this` if a policy already exists. The module replaces its contents with the standard policy on the next apply.

### 4. Check the plan

The expected plan contains:

- Creates: `aws_security_group.mount_targets`, `aws_efs_file_system_policy.this`, and any `nfs_from_allowed_sgs` rules.
- In place updates: mount target security groups gain the module security group, tags may change, and the backup policy may change if it differed.
- No destroys and no replacements. If a replacement is planned, compare the forcing attribute against step 1 and adjust the variable.

### 5. Cut consumers over

1. Point the service module volumes at `module.efs.id`, `module.efs.access_point_ids[...]`, and `module.efs.security_group_id`, and set `iam = "ENABLED"`. Apply.
2. Remove the legacy security group from `additional_mount_target_security_group_ids` and delete it once nothing references it. Apply.
3. Set `allow_anonymous_access = false`. Apply and confirm the tasks still mount.

<!-- BEGIN_TF_DOCS -->
<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.40.0 |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.40.0 |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_name"></a> [name](#input\_name) | Identifier suffix for the EFS resources (e.g. 'efs' or 'shared-files'). Resources are named <app>-<env>-<name>. | `string` | n/a | yes |
| <a name="input_platform"></a> [platform](#input\_platform) | Object representing the CDAP platform module. | <pre>object({<br/>    app               = string<br/>    env               = string<br/>    kms_alias_primary = object({ target_key_arn = string })<br/>    vpc_id            = string<br/>    private_subnets   = map(object({ id = string }))<br/>  })</pre> | n/a | yes |
| <a name="input_access_points"></a> [access\_points](#input\_access\_points) | Map of access points to create, keyed by a short name (e.g. 'api', 'worker').<br/>posix\_user sets the identity used for all file operations through the access point.<br/>root\_directory.path is the directory exposed as the root of the mount.<br/>root\_directory.creation\_info creates that directory on first mount when it does<br/>not exist. All of these settings force replacement when changed, so match the<br/>existing values exactly when importing. | <pre>map(object({<br/>    posix_user = optional(object({<br/>      uid            = number<br/>      gid            = number<br/>      secondary_gids = optional(list(number))<br/>    }))<br/>    root_directory = optional(object({<br/>      path = optional(string, "/")<br/>      creation_info = optional(object({<br/>        owner_uid   = number<br/>        owner_gid   = number<br/>        permissions = string<br/>      }))<br/>    }))<br/>  }))</pre> | `{}` | no |
| <a name="input_additional_file_system_policies"></a> [additional\_file\_system\_policies](#input\_additional\_file\_system\_policies) | List of additional IAM policy documents (JSON) merged into the file system policy. | `list(string)` | `[]` | no |
| <a name="input_additional_mount_target_security_group_ids"></a> [additional\_mount\_target\_security\_group\_ids](#input\_additional\_mount\_target\_security\_group\_ids) | Additional security group IDs to attach to every mount target alongside the<br/>module managed security group. Intended for migrations. Keep the legacy EFS<br/>security group here until all clients reference the module security group,<br/>then remove it. | `list(string)` | `[]` | no |
| <a name="input_allow_anonymous_access"></a> [allow\_anonymous\_access](#input\_allow\_anonymous\_access) | Whether clients may mount without IAM authorization. When true the file system<br/>policy allows ClientMount, ClientWrite, and ClientRootAccess for any principal<br/>that connects through a mount target. This matches the EFS default behavior<br/>and keeps existing ECS mounts working when a file system is imported. Set to<br/>false once every client mounts with iam = "ENABLED" and has the EFS client<br/>actions in its task or function role. The deny for unencrypted transport is<br/>always applied regardless of this setting. | `bool` | `true` | no |
| <a name="input_allowed_security_group_ids"></a> [allowed\_security\_group\_ids](#input\_allowed\_security\_group\_ids) | List of security group IDs permitted to mount the file system over NFS (TCP port 2049).<br/>Use this when client security groups are known upfront. When the client is the CDAP<br/>service module, pass this module's security\_group\_id in the volume configuration<br/>instead and the service module creates the rules. | `list(string)` | `[]` | no |
| <a name="input_enable_automatic_backups"></a> [enable\_automatic\_backups](#input\_enable\_automatic\_backups) | Whether to enable AWS Backup automatic backups for the file system. | `bool` | `true` | no |
| <a name="input_kms_key_arn"></a> [kms\_key\_arn](#input\_kms\_key\_arn) | Optional KMS key ARN used to encrypt the file system at rest. Defaults to the<br/>platform primary key. Only set this when importing an existing file system that<br/>was created with a different key. Changing the key on an existing file system<br/>forces replacement, so moving to the platform key later requires a new file<br/>system and a data copy. | `string` | `null` | no |
| <a name="input_lifecycle_policy"></a> [lifecycle\_policy](#input\_lifecycle\_policy) | Optional lifecycle management settings. Each value is an AWS transition<br/>string such as AFTER\_30\_DAYS or AFTER\_1\_ACCESS. Leave unset to disable<br/>lifecycle management, which also matches most existing file systems. | <pre>object({<br/>    transition_to_ia                    = optional(string)<br/>    transition_to_archive               = optional(string)<br/>    transition_to_primary_storage_class = optional(string)<br/>  })</pre> | `{}` | no |
| <a name="input_performance_mode"></a> [performance\_mode](#input\_performance\_mode) | File system performance mode. generalPurpose is recommended. Changing this forces replacement. | `string` | `"generalPurpose"` | no |
| <a name="input_provisioned_throughput_in_mibps"></a> [provisioned\_throughput\_in\_mibps](#input\_provisioned\_throughput\_in\_mibps) | Throughput in MiB/s. Required when throughput\_mode is provisioned and ignored otherwise. | `number` | `null` | no |
| <a name="input_throughput_mode"></a> [throughput\_mode](#input\_throughput\_mode) | File system throughput mode. bursting matches the AWS default, which keeps imports of older file systems in place. | `string` | `"bursting"` | no |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Modules

No modules.

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Resources

| Name | Type |
| ---- | ---- |
| [aws_efs_access_point.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_access_point) | resource |
| [aws_efs_backup_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_backup_policy) | resource |
| [aws_efs_file_system.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_file_system) | resource |
| [aws_efs_file_system_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_file_system_policy) | resource |
| [aws_efs_mount_target.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_mount_target) | resource |
| [aws_security_group.mount_targets](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_vpc_security_group_ingress_rule.nfs_from_allowed_sgs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_iam_policy_document.file_system_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_access_point_arns"></a> [access\_point\_arns](#output\_access\_point\_arns) | Map of access point ARNs keyed by the access\_points map key |
| <a name="output_access_point_ids"></a> [access\_point\_ids](#output\_access\_point\_ids) | Map of access point IDs keyed by the access\_points map key |
| <a name="output_arn"></a> [arn](#output\_arn) | ARN of the EFS file system |
| <a name="output_dns_name"></a> [dns\_name](#output\_dns\_name) | DNS name of the EFS file system |
| <a name="output_id"></a> [id](#output\_id) | ID of the EFS file system (pass this to the service module volumes efs\_volume\_configuration.file\_system\_id) |
| <a name="output_kms_key_arn"></a> [kms\_key\_arn](#output\_kms\_key\_arn) | ARN of the KMS key encrypting the file system |
| <a name="output_mount_target_ids"></a> [mount\_target\_ids](#output\_mount\_target\_ids) | Map of mount target IDs keyed by subnet ID |
| <a name="output_security_group_id"></a> [security\_group\_id](#output\_security\_group\_id) | ID of the security group attached to the mount targets (pass this to the service module volumes efs\_volume\_configuration.security\_group\_id) |
<!-- END_TF_DOCS -->
