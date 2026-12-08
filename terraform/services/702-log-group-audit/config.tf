locals {
  default_config  = yamldecode(file("${path.module}/config/default.yml"))
  env_config_file = "${path.module}/config/${var.env}.yml"
  env_config      = fileexists(local.env_config_file) ? yamldecode(file(local.env_config_file)) : {}

  default_audit = try(local.default_config.audit, {})
  env_audit     = try(local.env_config.audit, {})

  # exceptions accumulate across default and env, deduplicated
  exceptions = distinct(concat(
    try(local.default_audit.exceptions, []),
    try(local.env_audit.exceptions, [])
  ))

  # name prefixes excluded from the audit entirely, accumulated the same way
  exception_prefixes = distinct(concat(
    try(local.default_audit.exception_prefixes, []),
    try(local.env_audit.exception_prefixes, [])
  ))

  # Apps whose findings alerts are published to the alarm topic. null (key
  # absent in yml) alerts every app, [] alerts none. The audit always runs
  # and writes results to S3. env.yml wins over default.yml.
  notification_apps = try(
    local.env_audit.notification_apps,
    local.default_audit.notification_apps,
    null
  )
}
