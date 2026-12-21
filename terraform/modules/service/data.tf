data "aws_ssm_parameter" "secrets" {
  for_each = nonsensitive({
    for index, secret in coalesce(var.container_secrets, []) :
    tostring(index) => secret
    if secret != null
  })

  name = can(regex("^arn:aws:ssm:", each.value.valueFrom)) ? regex("parameter(/[^:]+)$", each.value.valueFrom)[0] : each.value.valueFrom
}

data "aws_ram_resource_share" "pace_ca" {
  resource_owner = "OTHER-ACCOUNTS"
  name           = "pace-ca-g1"
}

data "aws_ssm_parameter" "datadog_api_key" {
  name = "/${var.platform.app}/${var.platform.env}/datadog/agents/api_key"
}

data "aws_ssm_parameter" "datadog_private_location_sg" {
  count = var.enable_datadog_synthetics_ingress ? 1 : 0
  name  = "/cdap/${var.platform.cdap_env}/datadog/nonsensitive/private_location_task_security_group_id"
}

data "aws_ssm_parameter" "mtls_image_tag" {
  count = var.enable_mtls_sidecar ? 1 : 0
  name  = "/cdap/${var.platform.cdap_env}/nonsensitive/mtls-sidecar/image-tag"
}

data "aws_service_discovery_http_namespace" "service_discovery_namespace" {
  count = var.service_connect_enabled ? 1 : 0
  name  = local.service_discovery_namespace_name
}

# CrowdStrike Falcon credentials, stored by 010-config (SOPS) and encrypted with the cdap KMS key.
# with_decryption = false keeps the secret values out of Terraform state; only the ARNs are used.
data "aws_ssm_parameter" "crowdstrike_cid" {
  count           = var.enable_crowdstrike_falcon ? 1 : 0
  name            = "/cdap/common/sensitive/crowdstrike/cid"
  with_decryption = false
}

data "aws_ssm_parameter" "crowdstrike_provisioning_token" {
  count           = var.enable_crowdstrike_falcon ? 1 : 0
  name            = "/cdap/common/sensitive/crowdstrike/provisioning-token"
  with_decryption = false
}

data "aws_kms_alias" "cdap" {
  count = var.enable_crowdstrike_falcon ? 1 : 0
  name  = "alias/cdap-${var.platform.cdap_env}"
}

data "aws_ecr_repository" "crowdstrike_falcon" {
  count = var.enable_crowdstrike_falcon ? 1 : 0
  name  = "cdap-crowdstrike-falcon"
}
