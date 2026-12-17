resource "aws_vpc_security_group_egress_rule" "https" {
  count             = (length(var.security_groups) == 0) ? 1 : 0
  security_group_id = aws_security_group.task[0].id
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "Allow HTTPS outbound (ECR, CloudWatch, SSM)"
}

# EFS
# One pair of rules per security group listed on an EFS volume, keyed
# "<volume name>-<index>" so the keys are known at plan time.
locals {
  efs_security_group_rules = length(var.security_groups) == 0 ? merge([
    for name, efs in local.efs_volumes : {
      for i, sg in efs.security_group_ids : "${name}-${i}" => {
        volume            = name
        security_group_id = sg
      }
    } if length(efs.security_group_ids) > 0
  ]...) : {}
}

resource "aws_vpc_security_group_egress_rule" "task_to_efs" {
  for_each = local.efs_security_group_rules

  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = each.value.security_group_id
  from_port                    = 2049
  to_port                      = 2049
  ip_protocol                  = "tcp"
  description                  = "Allow NFS egress to EFS mount targets for volume ${each.value.volume}"
}

resource "aws_vpc_security_group_ingress_rule" "efs_from_task" {
  for_each = local.efs_security_group_rules

  security_group_id            = each.value.security_group_id
  referenced_security_group_id = aws_security_group.task[0].id
  from_port                    = 2049
  to_port                      = 2049
  ip_protocol                  = "tcp"
  description                  = "Allow NFS ingress from ${local.service_name_full} for volume ${each.value.volume}"
}

# ALB
resource "aws_vpc_security_group_ingress_rule" "alb_to_task" {
  for_each = length(var.security_groups) == 0 ? local.effective_alb_configuration : {}

  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = each.value.security_group_id
  from_port                    = local.alb_ingress_ports[each.key]
  to_port                      = local.alb_ingress_ports[each.key]
  ip_protocol                  = "tcp"
  description                  = "Allow ALB to reach service on port ${local.alb_ingress_ports[each.key]}"
}

# Datadog

resource "aws_vpc_security_group_ingress_rule" "datadog_synthetics" {
  count                        = (var.enable_datadog_synthetics_ingress && length(var.security_groups) == 0) ? 1 : 0
  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = data.aws_ssm_parameter.datadog_private_location_sg[0].value
  ip_protocol                  = "-1"
  description                  = "Allow all traffic from Datadog private location synthetic test runner"
}

# -------------------------------------------------------
# Datadog synthetics ingress to task containers
# Allows Datadog private location to reach container ports
# directly — independent of ALB target group association
# -------------------------------------------------------

# Non-mTLS services — allow Datadog to reach app container ports
resource "aws_vpc_security_group_ingress_rule" "datadog_to_app" {
  for_each = (
    var.enable_datadog_synthetics_ingress &&
    length(var.security_groups) == 0 &&
    !local.enable_alb_integration &&
    !nonsensitive(local.enable_mtls_sidecar)
    ) ? {
    for pm in coalesce(var.port_mappings, []) :
    pm.name => pm.containerPort
    if pm.containerPort != null
  } : {}

  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = data.aws_ssm_parameter.datadog_private_location_sg[0].value
  from_port                    = each.value
  to_port                      = each.value
  ip_protocol                  = "tcp"
  description                  = "Allow Datadog synthetics to reach ${each.key} port ${each.value}"
}

# mTLS services — allow Datadog to reach proxy port and health port
resource "aws_vpc_security_group_ingress_rule" "datadog_to_proxy" {
  count = (
    local.enable_mtls_sidecar &&
    !local.enable_alb_integration &&
    length(var.security_groups) == 0 &&
    var.enable_datadog_synthetics_ingress
  ) ? 1 : 0

  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = data.aws_ssm_parameter.datadog_private_location_sg[0].value
  from_port                    = var.proxy_listen_port
  to_port                      = var.proxy_listen_port
  ip_protocol                  = "tcp"
  description                  = "Allow Datadog synthetics to reach mTLS proxy on port ${var.proxy_listen_port}"
}

resource "aws_vpc_security_group_ingress_rule" "datadog_to_health" {
  count = (
    local.enable_mtls_sidecar &&
    !local.enable_alb_integration &&
    length(var.security_groups) == 0 &&
    var.enable_datadog_synthetics_ingress
  ) ? 1 : 0

  security_group_id            = aws_security_group.task[0].id
  referenced_security_group_id = data.aws_ssm_parameter.datadog_private_location_sg[0].value
  from_port                    = var.proxy_healthcheck_port
  to_port                      = var.proxy_healthcheck_port
  ip_protocol                  = "tcp"
  description                  = "Allow Datadog synthetics to reach proxy health port ${var.proxy_healthcheck_port}"
}
