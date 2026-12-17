output "id" {
  description = "ID of the EFS file system (pass this to the service module volumes efs_volume_configuration.file_system_id)"
  value       = aws_efs_file_system.this.id
}

output "arn" {
  description = "ARN of the EFS file system"
  value       = aws_efs_file_system.this.arn
}

output "dns_name" {
  description = "DNS name of the EFS file system"
  value       = aws_efs_file_system.this.dns_name
}

output "kms_key_arn" {
  description = "ARN of the KMS key encrypting the file system"
  value       = aws_efs_file_system.this.kms_key_id
}

output "security_group_id" {
  description = "ID of the security group attached to the mount targets (pass this to the service module volumes efs_volume_configuration.security_group_id)"
  value       = aws_security_group.mount_targets.id
}

output "access_point_ids" {
  description = "Map of access point IDs keyed by the access_points map key"
  value       = { for k, v in aws_efs_access_point.this : k => v.id }
}

output "access_point_arns" {
  description = "Map of access point ARNs keyed by the access_points map key"
  value       = { for k, v in aws_efs_access_point.this : k => v.arn }
}

output "mount_target_ids" {
  description = "Map of mount target IDs keyed by subnet ID"
  value       = { for k, v in aws_efs_mount_target.this : k => v.id }
}
