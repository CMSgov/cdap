output "service" {
  description = "The ECS service resource."
  value       = aws_ecs_service.this
}

output "ecs_service_name" {
  description = "Full name of the ECS service."
  value       = aws_ecs_service.this.name
}

output "full_name_override" {
  description = "Full name of the ECS service."
  value       = local.service_name_full
}

output "ecs_service_id" {
  description = "ID of the ECS service."
  value       = aws_ecs_service.this.id
}

output "task_definition" {
  description = "The ECS task definition resource."
  value       = aws_ecs_task_definition.this
}

output "target_group_arns" {
  description = "Map of ALB target group ARNs, keyed by alb_configuration key."
  value       = { for k, v in aws_lb_target_group.this : k => v.arn }
}

output "listener_rule_arns" {
  description = "Map of ALB listener rule ARNs, keyed by alb_configuration key."
  value       = { for k, v in aws_lb_listener_rule.this : k => v.arn }
}

output "service_connect_role_arn" {
  description = "ARN of the Service Connect IAM role (if Service Connect is enabled)."
  value       = (length(var.service_connect) > 0) ? aws_iam_role.service_connect[0].arn : null
}

output "task_security_group_id" {
  description = "ID of the ECS task security group (module-managed or first caller-provided)."
  value       = (length(var.security_groups) == 0) ? aws_security_group.task[0].id : var.security_groups[0]
}

output "task_role_arn" {
  description = "ARN of the ECS task role (module-managed or externally provided)."
  value       = aws_iam_role.task.arn
}

output "crowdstrike_falcon_enabled" {
  description = "Whether the CrowdStrike Falcon sensor is added to this service's task definition."
  value       = var.enable_crowdstrike_falcon
}
