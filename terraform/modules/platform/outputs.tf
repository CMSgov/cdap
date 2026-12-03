output "app" {
  description = "The short name for the delivery team or ADO."
  sensitive   = false
  value       = local.app
}

output "service" {
  description = "The name of the current service or terraservice."
  sensitive   = false
  value       = local.service
}

output "region_name" {
  description = "**Deprecated**. Use `primary_region.name`. The region name associated with the current caller identity"
  sensitive   = false
  value       = data.aws_region.primary.name
}

output "primary_region" {
  description = "The primary data.aws_region object from the current caller identity"
  sensitive   = false
  value       = data.aws_region.primary
}

output "secondary_region" {
  description = "The secondary data.aws_region object associated with the secondary region."
  sensitive   = false
  value       = data.aws_region.secondary
}

output "account_id" {
  description = "Deprecated. Use `aws_caller_identity.account_id`. The AWS account ID associated with the current caller identity"
  sensitive   = true
  value       = data.aws_caller_identity.this.account_id
}

output "aws_caller_identity" {
  description = "The current data.aws_caller_identity object."
  sensitive   = true
  value       = data.aws_caller_identity.this
}

output "env" {
  description = "The solution's application environment name."
  sensitive   = false
  value       = local.env
}

output "sdlc_env" {
  description = "The SDLC (production vs non-production) environment."
  sensitive   = false
  value       = local.sdlc_env
}

output "is_ephemeral_env" {
  description = "Returns true when environment is _ephemeral_, false when _established_"
  sensitive   = false
  value       = local.env != local.parent_env
}

output "parent_env" {
  description = "The solution's source environment. For established environments this is equal to the environment's name"
  sensitive   = false
  value       = local.parent_env
}

output "default_tags" {
  description = "Map of tags for use in AWS provider block `default_tags`. Merges collection of standard tags with optional, user-specificed `additional_tags`"
  sensitive   = false
  value       = merge(var.additional_tags, local.static_tags)
}

output "vpc_id" {
  description = "The current environment VPC ID value"
  sensitive   = false
  value       = data.aws_vpc.this.id
}
output "cdap_vpc_name" {
  value = "cdap-${local.region_dir}-${local.env == "prod" ? "prod" : "test"}"
}

output "private_subnets" {
  description = "Map of current VPC **private** [aws_subnet data sources](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/subnet), keyed by `subnet_id`"
  sensitive   = true
  value       = data.aws_subnet.private
}

output "public_subnets" {
  description = "Map of current VPC **public** [aws_subnet data sources](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/subnet), keyed by `id`"
  sensitive   = true
  value       = data.aws_subnet.public
}

output "logging_bucket" {
  description = "The designated access log bucket [aws_s3_bucket data source](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/s3_bucket#attribute-reference) for the current environment"
  sensitive   = false
  value       = data.aws_s3_bucket.access_logs
}

output "security_groups" {
  description = "Map of current VPC's common [aws_security_group data sources](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/security_group#attribute-reference), keyed by `name`"
  sensitive   = true
  value       = data.aws_security_group.this
}

output "platform_cidr" {
  description = "The CIDR-range for the CDAP-managed VPC for CI and other administrative functions."
  sensitive   = true
  value       = data.aws_ssm_parameter.platform_cidr.value
}

output "vpc_cidr" {
  description = "The CIDR-range for the VPC."
  sensitive   = true
  value       = data.aws_vpc.cdap.cidr_block
}

output "kion_roles" {
  description = "Map of common kion/cloudtamer [aws_iam_role data sources](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_role#attributes-reference), keyed by `name`."
  sensitive   = true
  value       = data.aws_iam_role.this
}

output "nat_gateways" {
  description = "Map of current VPC **available** [aws_nat_gateway data sources](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_role#attributes-reference), keyed by `id`."
  sensitive   = true
  value       = data.aws_nat_gateway.this
}

output "kms_alias_primary" {
  description = "Primary [KMS Key Alias Data Source](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/kms_alias#attribute-reference)"
  sensitive   = true
  value       = data.aws_kms_alias.primary
}

output "kms_alias_secondary" {
  description = "Secondary [KMS Key Alias Data Source](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/kms_alias#attribute-reference)"
  sensitive   = true
  value       = data.aws_kms_alias.secondary
}

output "iam_defaults" {
  description = "Map of default permissions `boundary` and IAM resources `path`."
  sensitive   = false
  value = {
    boundary = data.aws_iam_policy.permissions_boundary.arn
    path     = "/delegatedadmin/developer/"
  }
}

output "ssm" {
  description = "SSM parameter resources available based on the `var.ssm_root_map` input variable."
  value       = { for named_root, data in data.aws_ssm_parameters_by_path.ssm : named_root => { for each in [for arn, value in zipmap(data.arns, data.values) : { "value" = value, "arn" = arn }] : reverse(split("/", each.arn))[0] => each } }
}

output "splunk_logging_bucket" {
  description = "Bucket created by the CMS Hybrid Cloud team where logs are ingested into Splunk"
  value       = data.aws_s3_bucket.logs_to_splunk
}

output "sns_topic_slack_alarms" {
  description = "SNS topic managed by CDAP for alarm action that publishes to Slack"
  value       = data.aws_sns_topic.cloudwatch_alarms
}
    
output "account_env_suffix" {
  description = "[\"prod\" or \"non-prod\"] The AWS account shorthand to distinguish environment hierarchy."
  sensitive   = false
  value       = (var.env == "prod" || var.env == "sandbox" || var.env == "stage" || var.env == "staging") ? "prod" : "non-prod"
}

output "cdap_env" {
  description = <<-EOT
  Environment is account-level, so resources generated by CDAP will
  be either  test or prod.
  EOT
  sensitive   = false
  value       = (var.env == "prod" || var.env == "sandbox" || var.env == "stage" || var.env == "staging") ? "prod" : "test"
}

output "cdap_public_ips" {
  description = "NAT Gateway IP that is used by CDAP to run core services, such as Datadog Private Location."
  sensitive   = true
  value       = [for gw in data.aws_nat_gateway.cdap : "${gw.public_ip}/32"]
}

output "vpc_name" {
  value = local.primary_vpc_name
}

output "secondary_vpc_name" {
  value = local.secondary_vpc_name
}