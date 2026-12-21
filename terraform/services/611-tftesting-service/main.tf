data "aws_ecs_cluster" "tftesting" {
  cluster_name = local.cluster_name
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

  platform = module.platform
}
