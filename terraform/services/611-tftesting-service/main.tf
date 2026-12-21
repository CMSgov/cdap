data "aws_ecs_cluster" "tftesting" {
  cluster_name = local.cluster_name
}

# Exercises modules/efs in IAM only mode. The task mounts through an access
# point with iam = "ENABLED" and the app proves the volume is writable.
module "efs" {
  count  = local.services_enabled ? 1 : 0
  source = "../../modules/efs"

  platform = module.platform
  name     = "tftesting"

  allow_anonymous_access = false

  access_points = {
    app = {
      posix_user = { uid = 1000, gid = 1000 }
      root_directory = {
        path          = "/app"
        creation_info = { owner_uid = 1000, owner_gid = 1000, permissions = "0755" }
      }
    }
  }
}

module "tftesting_service" {
  count                        = local.services_enabled ? 1 : 0
  enable_execute_command       = false
  source                       = "../../modules/service/"
  enable_datadog_agent         = true
  log_retention_days           = 30
  enable_crowdstrike_falcon    = true
  command                      = ["ddtrace-run", "python", "src/main.py"]
  crowdstrike_falcon_image_tag = "8.12.0-8207" # only if CMS's tag isn't 7.40.0-7903
  cluster_arn                  = data.aws_ecs_cluster.tftesting.arn
  cpu                          = 512
  memory                       = 1024


  health_check = {
    command     = ["CMD-SHELL", "curl -f http://localhost:8080/health || exit 1"]
    interval    = 30
    retries     = 3
    startPeriod = 30
    timeout     = 5
  }

  force_new_deployment = true

  deployment_circuit_breaker = {
    enable   = true
    rollback = false
  }

  # EFS volume, see modules/efs README
  container_environment = [
    { name = "EFS_MOUNT_PATH", value = "/mnt/efs" },
  ]

  mount_points = [
    { containerPath = "/mnt/efs", sourceVolume = "efs" }
  ]

  volumes = [
    {
      name = "efs"
      efs_volume_configuration = {
        file_system_id     = module.efs[0].id
        security_group_ids = [module.efs[0].security_group_id]
        authorization_config = {
          access_point_id = module.efs[0].access_point_ids["app"]
          iam             = "ENABLED"
        }
      }
    }
  ]

  platform = module.platform
}
