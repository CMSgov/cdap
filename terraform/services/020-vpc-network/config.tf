locals {
  config_dir = "${path.module}/config"

  default_config = yamldecode(file("${local.config_dir}/default.yml"))

  env_config_path        = "${local.config_dir}/${module.platform.app}/${module.platform.env}.yml"
  env_config_path_exists = fileexists(local.env_config_path)
  env_config_path_config = local.env_config_path_exists ? yamldecode(file(local.env_config_path)) : {}

  config = merge(local.default_config, local.env_config_path_config)

  enable_interface_endpoints = local.config.enable_interface_endpoints
  region                     = module.platform.primary_region.name

  all_interface_services = local.enable_interface_endpoints ? [
    for s in local.config.all_interface_services : replace(s, "{region}", local.region)
  ] : []

  build_interface_services = local.enable_interface_endpoints ? [
    for s in concat(
      local.config.build_interface_services,
      try(local.config.build_global_interface_services, [])
    ) : replace(s, "{region}", local.region)
  ] : []

  # Short name for tags, e.g. "ecr.api", "iam", "s3files"
  service_short_names = {
    for s in concat(local.all_interface_services, local.build_interface_services) :
    s => replace(s, "/^(com\\.amazonaws|aws\\.api)\\.(${local.region}\\.)?/", "")
  }
}

