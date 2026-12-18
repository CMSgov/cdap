##
# Cluster
##
module "cdap_cluster" {
  # TODO set commit hash for version
  source                = "../../modules/cluster"
  platform              = module.platform
  cluster_name_override = "${module.platform.app}-${module.platform.env}-datadog"
}

##
# Service
###
module "ecs_datadog_synthetics" {
  source                   = "../../modules/service"
  cluster_arn              = module.cdap_cluster.this.arn
  readonly_root_filesystem = false # Write permission required by Datadog private location worker

  platform = module.platform

  image            = "datadog/synthetics-private-location-worker:1.68.0"
  cpu              = 512
  memory           = 1024
  cpu_architecture = "X86_64" # Datadog worker image is x86 only — do not use ARM64
  desired_count    = 1

  container_secrets = [
    {
      name      = "DATADOG_ACCESS_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_access_key.arn
    },
    {
      name      = "DATADOG_API_KEY",
      valueFrom = module.platform.ssm.datadog.api_key.arn
    },
    {
      name      = "DATADOG_PUBLIC_KEY_PEM",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_public_key_pem.arn
    },
    {
      name      = "DATADOG_PRIVATE_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_private_key.arn
    },
    {
      name      = "DATADOG_SECRET_ACCESS_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_secret_access_key.arn
    },
    {
      name      = "DATADOG_SITE",
      valueFrom = module.platform.ssm.dd_common.site.arn
    }
  ]

  container_environment = [
    {
      name  = "LOG_LEVEL"
      value = "info"
    },
    {
      name  = "DATADOG_WORKER_ENABLE_STATUS_PROBES"
      value = "true"
    }

  ]

  health_check = {
    command     = ["CMD", "wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
    interval    = 30
    retries     = 3
    startPeriod = 60
    timeout     = 5
  }


  # No ALB needed as this service makes outbound calls only
  alb_listener_arn = null

  # No inbound ports needed, Datadog private location is a pull based service
  port_mappings = null

  enable_datadog_agent = false # Don't run a DD agent sidecar inside the DD agent itself

  deployment_circuit_breaker = {
    enable   = true
    rollback = true # Auto-rollback is safe here — no stateful issues
  }
}

resource "aws_ssm_parameter" "task_security_group_id" {
  name        = "/cdap/${var.env}/datadog/nonsensitive/private_location_task_security_group_id"
  value       = module.ecs_datadog_synthetics.task_security_group_id
  type        = "String"
  description = "Security group ID for the Datadog private location ECS task"
}

## Create new Datadog PL for testing CA

##
# Service
###
module "ecs_datadog_synthetics_ca" {
  source                   = "../../modules/service"
  cluster_arn              = module.cdap_cluster.this.arn
  readonly_root_filesystem = false # Write permission required by Datadog private location worker

  platform = module.platform

  image            = "cdap-datadog-private-location"
  cpu              = 512
  memory           = 1024
  cpu_architecture = "X86_64" # Datadog worker image is x86 only — do not use ARM64
  desired_count    = 1

  container_secrets = [
    {
      name      = "DATADOG_ACCESS_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_access_key.arn
    },
    {
      name      = "DATADOG_API_KEY",
      valueFrom = module.platform.ssm.datadog.api_key.arn
    },
    {
      name      = "DATADOG_PUBLIC_KEY_PEM",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_public_key_pem.arn
    },
    {
      name      = "DATADOG_PRIVATE_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_private_key.arn
    },
    {
      name      = "DATADOG_SECRET_ACCESS_KEY",
      valueFrom = module.platform.ssm.dd_pl_sensitive.private_location_config_secret_access_key.arn
    },
    {
      name      = "DATADOG_SITE",
      valueFrom = module.platform.ssm.dd_common.site.arn
    }
  ]

  container_environment = [
    {
      name  = "LOG_LEVEL"
      value = "info"
    },
    {
      name  = "DATADOG_WORKER_ENABLE_STATUS_PROBES"
      value = "true"
    }

  ]

  health_check = {
    command     = ["CMD", "wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
    interval    = 30
    retries     = 3
    startPeriod = 60
    timeout     = 5
  }


  # No ALB needed as this service makes outbound calls only
  alb_listener_arn = null

  # No inbound ports needed, Datadog private location is a pull based service
  port_mappings = null

  enable_datadog_agent = false # Don't run a DD agent sidecar inside the DD agent itself

  deployment_circuit_breaker = {
    enable   = true
    rollback = true # Auto-rollback is safe here — no stateful issues
  }
}

resource "aws_ssm_parameter" "task_security_group_id_ca" {
  name        = "/cdap/${var.env}/datadog/nonsensitive/private_location_task_security_group_id_ca"
  value       = module.ecs_datadog_synthetics_ca.task_security_group_id
  type        = "String"
  description = "Security group ID for the Datadog private location ECS task"
}