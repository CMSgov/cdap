locals {
  service_name      = coalesce(var.service_name_override, var.platform.service)
  service_name_full = "${var.platform.app}-${var.platform.env}-${local.service_name}"

  app_log_group_name     = "/aws/ecs/fargate/${var.platform.app}-${var.platform.env}/${local.service_name}"
  datadog_log_group_name = "${local.app_log_group_name}/datadog-agent"

  ###############
  # Networking
  ###############

  cluster_name = element(split("/", var.cluster_arn), length(split("/", var.cluster_arn)) - 1)

  service_discovery_namespace_name = coalesce(
    var.service_discovery_namespace_name_override,
    "sc.${local.cluster_name}.internal.cms.gov"
  )

  effective_alb_configuration = {
    for k, v in var.alb_configuration : k => merge(v, {
      target_group_protocol = coalesce(v.target_group_protocol, "HTTP")
      health_check = merge(v.health_check, {
        protocol = coalesce(v.health_check.protocol, "HTTP")
        port     = coalesce(v.health_check.port, "traffic-port")
      })
    })
  }

  enable_alb_integration = var.enable_alb_integration && length(local.effective_alb_configuration) > 0

  proxy_upstream_port = var.enable_mtls_sidecar ? try(
    [for pm in coalesce(var.port_mappings, []) : pm.containerPort
      if pm.name != "proxy" && pm.containerPort != null
    ][0],
    null
  ) : null

  # Port mappings for the proxy sidecar — mTLS port + dedicated health port
  proxy_port_mapping = local.enable_mtls_sidecar ? [
    {
      name          = "proxy"
      containerPort = var.proxy_listen_port # mTLS - strict, no exceptions
      hostPort      = var.proxy_listen_port
      protocol      = "tcp"
    },
    {
      name          = "health"
      containerPort = var.proxy_healthcheck_port # plain HTTP — health checks only
      hostPort      = var.proxy_healthcheck_port
      protocol      = "tcp"
    }
  ] : []

  effective_port_mappings = concat(
    coalesce(var.port_mappings, []),
    local.proxy_port_mapping
  )

  service_connect_services = [
    for sc in var.service_connect : {
      discovery_name = sc.port_name
      dns_name       = sc.port_name
      port           = sc.port
      port_name      = sc.port_name
    }
  ]

  alb_container_ports = local.enable_alb_integration && local.effective_alb_configuration.port_name != null ? {
    for k, v in local.effective_alb_configuration : k => try(local.port_map[v.port_name], null)
  } : {}
  alb_ingress_ports = local.enable_mtls_sidecar ? {
    for k, v in local.effective_alb_configuration : k => var.proxy_listen_port
  } : local.alb_container_ports
  use_external_load_balancers = var.load_balancers != null && !local.enable_alb_integration

  ###############
  # App container
  ###############

  # Build a name to containerPort lookup from port_mappings
  port_map = {
    for pm in coalesce(local.effective_port_mappings, []) :
    pm.name => pm.containerPort
    if pm.name != null && pm.containerPort != null
  }

  sc_port_name = try(
    coalesce(
      var.service_connect[0].port_name,
      local.enable_mtls_sidecar ? "proxy" : try(
        [for pm in coalesce(var.port_mappings, []) : pm.name if pm.name != null][0],
        null
      )
    ),
    null
  )

  image_tag_service_name = coalesce(
    var.image_tag_service_name_override,
    local.service_name
  )
  ecr_repository_url = var.ecr_repository_url != null ? var.ecr_repository_url : (
    "${var.platform.account_id}.dkr.ecr.${var.platform.primary_region.name}.amazonaws.com/${var.platform.app}-${local.image_tag_service_name}"
  )

  current_image = var.image != null ? var.image : "${local.ecr_repository_url}:${data.aws_ssm_parameter.active_image_tag.value}"

  app_container = {
    name                   = local.service_name
    image                  = local.current_image
    readonlyRootFilesystem = var.readonly_root_filesystem
    portMappings           = var.port_mappings
    mountPoints            = var.mount_points
    secrets = concat(
      var.container_secrets,
      [
        {
          name      = "DD_VERSION"
          valueFrom = data.aws_ssm_parameter.active_image_tag.arn
        }
      ]
    )
    command = var.command
    environment = concat(
      var.container_environment,
      [
        { name = "DD_ENV", value = var.platform.env },
        { name = "DD_SERVICE", value = local.service_name },
        { name = "DD_TAGS", value = "environment:${var.platform.env}, application:${var.platform.app}, service:${local.service_name}" },
      ],
      var.enable_datadog_agent ? [
        { name = "DD_AGENT_HOST", value = "localhost" },
        { name = "DD_APM_ENABLED", value = "true" },
        { name = "DD_DOGSTATSD_PORT", value = "8125" },   # Default
        { name = "DD_TRACE_AGENT_PORT", value = "8126" }, # Default
      ] : []
    )
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = module.app_logs.this.name
        awslogs-region        = var.platform.primary_region.name
        awslogs-stream-prefix = "${var.platform.app}-${var.platform.env}"
      }
    }
    healthCheck = var.health_check
  }

  ###############
  # mTLS Proxy
  ###############
  enable_mtls_sidecar = var.mtls_cert_arn != null ? true : false
  mtls_image          = local.enable_mtls_sidecar ? "${var.platform.account_id}.dkr.ecr.${var.platform.primary_region.name}.amazonaws.com/cdap-mtls-sidecar:${data.aws_ssm_parameter.mtls_image_tag[0].value}" : null
  proxy_container = {
    name                   = "proxy"
    image                  = local.mtls_image != null ? local.mtls_image : ""
    essential              = true
    readonlyRootFilesystem = true

    linuxParameters = {
      tmpfs = [
        {
          containerPath = "/run/certs"
          size          = 2 # 2MB
          mountOptions  = ["noexec", "nosuid", "nodev"]
        }
      ]
    }

    portMappings = local.proxy_port_mapping

    environment = [
      { name  = "ACM_CERTIFICATE_ARN"
        value = var.mtls_cert_arn != null ? var.mtls_cert_arn : ""
      },
      {
        name  = "UPSTREAM_URL"
        value = local.proxy_upstream_port != null ? "http://localhost:${local.proxy_upstream_port}" : ""
      },
      {
        name  = "PROXY_LISTEN_PORT"
        value = tostring(var.proxy_listen_port)
      },
      {
        name  = "REQUIRE_CLIENT_CERT"
        value = tostring(var.mtls_require_client_cert)
      },
      { name = "TLS_CERT_FILE", value = "/run/certs/cert.pem" },
      { name = "TLS_KEY_FILE", value = "/run/certs/key.pem" },
      { name = "TLS_CA_FILE", value = "/run/certs/ca.pem" },
      { name = "SELFTEST_SERVER_NAME", value = var.mtls_domain },
      { name = "HEALTH_PORT", value = tostring(var.proxy_healthcheck_port) }
    ]

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = module.app_logs.this.name
        awslogs-region        = var.platform.primary_region.name
        awslogs-stream-prefix = "proxy"
      }
    }

    healthCheck = {
      command     = ["/healthcheck"] #uses the go binary built
      interval    = 30
      retries     = 3
      startPeriod = 30
      timeout     = 5
    }

    dependsOn = []
  }


  ###############
  # Datadog container
  ###############
  datadog_container = {
    name                   = "datadog-agent"
    image                  = "public.ecr.aws/datadog/agent:7.80.4"
    essential              = false # Do not impact task health if this container fails
    readonlyRootFilesystem = true

    healthCheck = {
      command     = ["CMD", "/opt/datadog-agent/bin/agent/agent", "health"]
      interval    = 30
      retries     = 3
      startPeriod = 15
      timeout     = 5
    }

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = var.enable_datadog_agent ? module.datadog_logs[0].this.name : ""
        awslogs-region        = var.platform.primary_region.name
        awslogs-stream-prefix = "${var.platform.app}-${var.platform.env}"
      }
    }

    mountPoints = [
      {
        sourceVolume  = "datadog-run"
        containerPath = "/var/run/datadog"
        readOnly      = false
      },
      {
        sourceVolume  = "datadog-tmp"
        containerPath = "/tmp"
        readOnly      = false
      },
      {
        sourceVolume  = "datadog-etc"
        containerPath = "/etc/datadog-agent"
        readOnly      = false
      },
      {
        sourceVolume  = "datadog-confd"
        containerPath = "/etc/datadog-agent/conf.d"
        readOnly      = false
      }
    ]

    environment = concat(
      [
        { name = "ECS_FARGATE", value = "true" },
        { name = "DD_APM_ENABLED", value = "true" },
        { name = "DD_APM_NON_LOCAL_TRAFFIC", value = "true" },
        { name = "DD_APM_RECEIVER_PORT", value = "8126" },
        { name = "DD_APM_TELEMETRY_ENABLED", value = "false" },
        { name = "DD_DATA_STREAMS_ENABLED", value = "false" },
        { name = "DD_DOGSTATSD_NON_LOCAL_TRAFFIC", value = "true" },
        { name = "DD_DOGSTATSD_PORT", value = "8125" }, # Default
        { name = "DD_ECS_TASK_COLLECTION_ENABLED", value = "true" },
        { name = "DD_ENV", value = var.platform.env },
        { name = "DD_LOGS_ENABLED", value = "false" }, # DD logging is currently not approved
        { name = "DD_PROCESS_AGENT_ENABLED", value = "true" },
        { name = "DD_SERVICE", value = local.service_name },
        { name = "DD_SITE", value = "ddog-gov.com" },
        { name = "DD_TAGS", value = "application:${var.platform.app}, service:${local.service_name}" },
      ],
      var.additional_dd_environment
    )

    secrets = [{ name = "DD_API_KEY", valueFrom = data.aws_ssm_parameter.datadog_api_key.name }]
  }
}

check "alb_configuration_port_names_resolvable" {
  assert {
    condition = alltrue([
      for k, v in var.alb_configuration : contains(keys(local.port_map), v.port_name)
    ])
    error_message = "Each alb_configuration[*].port_name must match a name in port_mappings, including the synthesized \"proxy\"/\"health\" entries created when enable_mtls_sidecar = true."
  }
}

##################
# Cloudwatch
##################
module "app_logs" {
  source = "../cloudwatch_log_group"

  name               = local.app_log_group_name
  env                = var.platform.env
  kms_key_id         = var.platform.kms_alias_primary.target_key_arn
  log_retention_days = var.log_retention_days

  tags = {
    Name = local.app_log_group_name
  }
}

module "datadog_logs" {
  count  = var.enable_datadog_agent ? 1 : 0
  source = "../cloudwatch_log_group"

  name               = local.datadog_log_group_name
  env                = var.platform.env
  kms_key_id         = var.platform.kms_alias_primary.target_key_arn
  log_retention_days = var.log_retention_days

  tags = {
    Name = local.datadog_log_group_name
  }
}

# Versioning
resource "aws_ssm_parameter" "image_tag" {
  name   = "/${var.platform.app}/${var.platform.env}/nonsensitive/${local.service_name}/image-tag"
  type   = "SecureString"
  key_id = var.platform.kms_alias_primary.target_key_arn
  # Placeholder — will be overwritten by the build workflow on first push
  value = "initial"

  lifecycle {
    # Never let Tofu overwrite a real tag written by the workflow
    ignore_changes = [value]
  }
}

data "aws_ssm_parameter" "active_image_tag" {
  name = "/${var.platform.app}/${var.platform.env}/nonsensitive/${local.image_tag_service_name}/image-tag"

  depends_on = [aws_ssm_parameter.image_tag]
}

##################
# ECS Service
##################
resource "aws_ecs_task_definition" "this" {
  family                   = local.service_name_full
  network_mode             = "awsvpc"
  execution_role_arn       = var.execution_role_arn != null ? var.execution_role_arn : aws_iam_role.execution[0].arn
  task_role_arn            = aws_iam_role.task.arn
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.cpu
  memory                   = var.memory

  # Concat the main container with the datadog container
  container_definitions = nonsensitive(jsonencode(
    concat(
      [local.app_container],
      var.enable_datadog_agent ? [local.datadog_container] : [],
      local.enable_mtls_sidecar ? [local.proxy_container] : [] # ← missing
    )
  ))

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  dynamic "volume" {
    for_each = var.enable_datadog_agent ? [
      "datadog-run",
      "datadog-tmp",
      "datadog-etc",
      "datadog-confd"
    ] : []
    content {
      name = volume.value
    }
  }

  dynamic "volume" {
    for_each = { for v in coalesce(var.volumes, []) : v.name => v }

    content {
      name                = volume.value.name
      configure_at_launch = volume.value.configure_at_launch

      dynamic "efs_volume_configuration" {
        for_each = volume.value.efs_volume_configuration != null ? [volume.value.efs_volume_configuration] : []

        content {
          dynamic "authorization_config" {
            for_each = efs_volume_configuration.value.authorization_config != null ? [efs_volume_configuration.value.authorization_config] : []

            content {
              access_point_id = authorization_config.value.access_point_id
              iam             = authorization_config.value.iam
            }
          }

          file_system_id     = efs_volume_configuration.value.file_system_id
          root_directory     = efs_volume_configuration.value.root_directory
          transit_encryption = "ENABLED"
        }
      }

      dynamic "s3files_volume_configuration" {
        for_each = volume.value.s3files_volume_configuration != null ? [volume.value.s3files_volume_configuration] : []

        content {
          access_point_arn        = s3files_volume_configuration.value.access_point_arn
          file_system_arn         = s3files_volume_configuration.value.file_system_arn
          root_directory          = s3files_volume_configuration.value.root_directory
          transit_encryption_port = s3files_volume_configuration.value.transit_encryption_port
        }
      }
    }
  }
}


resource "aws_security_group" "task" {
  count       = (length(var.security_groups) == 0) ? 1 : 0
  name        = "${local.service_name_full}-task-sg"
  description = "ECS task security group for ${local.service_name_full}"
  vpc_id      = var.platform.vpc_id

  # No inline ingress or egress rules — all dependent rules managed externally
  # via aws_security_group_rule in the caller to avoid conflicts.

  tags = {
    Name = "${local.service_name_full}-task-sg"
  }
}

resource "aws_ecs_service" "this" {
  name                   = local.service_name_full
  cluster                = var.cluster_arn
  task_definition        = aws_ecs_task_definition.this.arn
  desired_count          = var.desired_count
  launch_type            = "FARGATE"
  platform_version       = "1.4.0"
  force_new_deployment   = var.force_new_deployment
  propagate_tags         = "SERVICE"
  enable_execute_command = var.enable_execute_command

  network_configuration {
    subnets          = var.subnets == null ? [for s in var.platform.private_subnets : s.id] : var.subnets
    assign_public_ip = false
    security_groups  = (length(var.security_groups) == 0) ? [aws_security_group.task[0].id] : var.security_groups
  }

  dynamic "load_balancer" {
    for_each = local.enable_alb_integration ? local.effective_alb_configuration : {}
    content {
      target_group_arn = aws_lb_target_group.this[load_balancer.key].arn
      container_name   = var.service_name_override != null ? var.service_name_override : local.service_name
      container_port   = local.alb_container_ports[load_balancer.key]
    }
  }

  # Old interface: caller-provided load_balancers (deprecated, maintained for backwards compatibility)
  dynamic "load_balancer" {
    for_each = local.use_external_load_balancers ? coalesce(var.load_balancers, []) : []
    content {
      target_group_arn = load_balancer.value.target_group_arn
      container_name   = coalesce(load_balancer.value.container_name, local.service_name) #
      container_port   = load_balancer.value.container_port
    }
  }

  dynamic "service_connect_configuration" {
    for_each = var.service_connect_enabled ? [1] : []

    content {
      enabled   = var.service_connect_enabled ? true : false
      namespace = data.aws_service_discovery_http_namespace.service_discovery_namespace[0].arn

      log_configuration {
        log_driver = "awslogs"
        options = {
          "awslogs-group"         = module.app_logs.this.name
          "awslogs-stream-prefix" = "service-connect"
          "awslogs-region"        = "us-east-1"
        }
      }

      access_log_configuration {
        format                   = "TEXT"
        include_query_parameters = "ENABLED"
      }

      dynamic "service" {
        for_each = local.service_connect_services

        content {
          discovery_name = service.value.discovery_name
          port_name      = service.value.port_name

          client_alias {
            dns_name = service.value.dns_name
            port     = service.value.port
          }

          tls {
            kms_key  = var.platform.kms_alias_primary["target_key_arn"]
            role_arn = aws_iam_role.service_connect[0].arn

            issuer_cert_authority {
              aws_pca_authority_arn = one(data.aws_ram_resource_share.pace_ca.resource_arns)
            }
          }
        }
      }
    }
  }

  deployment_minimum_healthy_percent = var.deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.deployment_maximum_percent
  health_check_grace_period_seconds  = var.health_check_grace_period_seconds

  depends_on = [
    module.app_logs,
    module.datadog_logs,
    aws_lb_listener_rule.this,
    aws_iam_role.service_connect
  ]

  deployment_circuit_breaker {
    enable   = var.deployment_circuit_breaker.enable
    rollback = var.deployment_circuit_breaker.rollback
  }

  lifecycle {
    ignore_changes = [desired_count]
  }
}

# -------------------------------------------------------
# ALB and Networking
# -------------------------------------------------------
locals {
  # AWS target group name limit is 32 characters
  target_group_name = "${substr("${local.service_name_full}-tg", 0, 26)}-${substr(lower(local.effective_alb_configuration.target_group_protocol), 0, 6)}"
}

resource "aws_lb_target_group" "this" {
  for_each    = var.enable_alb_integration ? local.effective_alb_configuration : {}
  name        = local.target_group_name
  port        = local.alb_container_ports[each.key]
  protocol    = each.value.target_group_protocol
  vpc_id      = var.platform.vpc_id
  target_type = "ip"

  health_check {
    path                = each.value.health_check.path
    port                = each.value.health_check.port
    protocol            = each.value.health_check.protocol
    matcher             = each.value.health_check.matcher
    interval            = each.value.health_check.interval
    timeout             = each.value.health_check.timeout
    healthy_threshold   = each.value.health_check.healthy_threshold
    unhealthy_threshold = each.value.health_check.unhealthy_threshold
  }

  lifecycle {
    create_before_destroy = true
    precondition {
      condition     = each.value.port_name != null
      error_message = "alb_port_name is required when alb_listener_arn is set."
    }

    precondition {
      condition     = each.value.port_name == null || contains(keys(local.port_map), each.value.port_name)
      error_message = "alb_port_name '${coalesce(each.value.port_name, "(null)")}' does not match any named port in port_mappings."
    }

    # Catch accidental HTTP misconfiguration when mTLS is enabled
    precondition {
      condition     = !local.enable_mtls_sidecar || local.effective_alb_configuration.target_group_protocol == "HTTPS"
      error_message = "Target group protocol must be HTTPS when mtls_cert_arn is set."
    }

    precondition {
      condition     = !local.enable_mtls_sidecar || each.value.target_group_protocol == null
      error_message = "enable_mtls_sidecar is not supported with this ALB-integration path. The mTLS sidecar requires raw TLS pass-through, which only an NLB provides — an ALB terminates TLS before the container ever sees it. Front this service with an NLB target group instead."
    }
  }
}

resource "aws_lb_listener_rule" "this" {
  for_each = var.enable_alb_integration ? local.effective_alb_configuration : {}

  listener_arn = each.value.alb_listener_arn
  priority     = each.value.alb_priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[each.key].arn
  }

  condition {
    path_pattern {
      values = each.value.path_patterns
    }
  }
}
