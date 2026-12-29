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

  enable_alb_integration = length(local.effective_alb_configuration) > 0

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

  alb_container_ports = {
    for k, v in local.effective_alb_configuration : k => try(local.port_map[v.port_name], null)
  }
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
  # CrowdStrike Falcon container sensor
  ###############
  # Codifies the output of CMS's required CrowdStrike ECS Fargate patching utility
  # (CLDSPT-117168). Source of truth = the utility's output for this sensor version (run it
  # once per CPU architecture and match these locals to it). Literal CID/token values the
  # utility writes are replaced here by `secrets` references to SSM (PLT-1842).
  falcon_volume_name = "crowdstrike-falcon-volume"
  falcon_mount_path  = "/tmp/CrowdStrike"
  falcon_init_name   = "crowdstrike-falcon-init-container"

  # Writable sensor workspace, as added by the CMS patching utility. The init container (root) makes
  # it world-writable so the sensor can use it while the app's root filesystem stays read-only.
  falcon_private_volume_name = "crowdstrike-private-${local.service_name}"
  falcon_private_init_path   = "/tmp/CrowdStrike-private-${local.service_name}"
  falcon_private_app_path    = "/tmp/CrowdStrike-private"

  # The Datadog agent sidecar gets the sensor too (CMS: every container in the task). It has its own
  # writable workspace so the two sensors don't share one directory.
  falcon_patch_datadog          = var.enable_crowdstrike_falcon && var.enable_datadog_agent && var.crowdstrike_falcon_patch_datadog_agent
  falcon_dd_private_volume_name = "crowdstrike-private-${local.service_name}-datadog"
  falcon_dd_private_init_path   = "/tmp/CrowdStrike-private-${local.service_name}-datadog"
  falcon_private_chmod_paths    = join(" ", concat([local.falcon_private_init_path], local.falcon_patch_datadog ? [local.falcon_dd_private_init_path] : []))
  # The Datadog agent image (public.ecr.aws/datadog/agent:7.80.4) has no ENTRYPOINT and CMD ["/bin/entrypoint.sh"].
  # Update this if the agent image changes.
  datadog_original_cmd = ["/bin/entrypoint.sh"]

  # Init command per CPU architecture, from the CMS patching utility output (falcon-container 7.40.0-7903 and 8.12.0-8207).
  # ARM64 also copies the aarch64 loader into rootfs/lib, which the ARM64 entrypoint prefix calls.
  falcon_init_commands = {
    ARM64  = "chmod u+rwx ${local.falcon_mount_path} && mkdir -p ${local.falcon_mount_path}/rootfs/lib && cp /lib/ld-linux-aarch64.so.1 ${local.falcon_mount_path}/rootfs/lib/ && cp -r /bin /etc /lib64 /usr /entrypoint-ecs.sh ${local.falcon_mount_path}/rootfs && chmod -R a=rX ${local.falcon_mount_path} && chmod -R a=rwX ${local.falcon_private_chmod_paths}"
    X86_64 = "chmod u+rwx ${local.falcon_mount_path} && mkdir -p ${local.falcon_mount_path}/rootfs && cp -r /bin /etc /lib64 /usr /entrypoint-ecs.sh ${local.falcon_mount_path}/rootfs && chmod -R a=rX ${local.falcon_mount_path} && chmod -R a=rwX ${local.falcon_private_chmod_paths}"
  }
  falcon_repo = var.enable_crowdstrike_falcon ? data.aws_ecr_repository.crowdstrike_falcon[0].repository_url : ""
  falcon_image = (var.crowdstrike_falcon_image_digest != null
    ? "${local.falcon_repo}@${var.crowdstrike_falcon_image_digest}"
    : "${local.falcon_repo}:${var.crowdstrike_falcon_image_tag}"
  )

  # Environment variable names the sensor entrypoint reads. Confirm against the utility's
  # output; if it writes one FALCONCTL_OPTS string instead, change these to match.
  falcon_env_cid   = "FALCONCTL_OPT_CID"
  falcon_env_token = "FALCONCTL_OPT_PROVISIONING_TOKEN"
  falcon_env_tags  = "FALCONCTL_OPT_TAGS"
  # Sensor tags: CMS requires <application>,<environment>,<cluster>; we add <service>
  # (api, worker, ...) so hosts can be grouped per service in the CrowdStrike console.
  falcon_tags = "${var.platform.app},${var.platform.env},${local.cluster_name},${local.service_name}"

  # Dynamic-loader prefix that starts the sensor before the app's own entrypoint, per CPU architecture.
  # Copied from the CMS patching utility output (ARM64 verified with 7.40.0-7903 and 8.12.0-8207; X86_64 per
  # CrowdStrike's documented pattern, to be confirmed on an x86 task definition).
  falcon_entrypoint_prefixes = {
    X86_64 = [
      "${local.falcon_mount_path}/rootfs/lib64/ld-linux-x86-64.so.2",
      "--library-path", "${local.falcon_mount_path}/rootfs/lib64",
      "${local.falcon_mount_path}/rootfs/bin/bash",
      "${local.falcon_mount_path}/rootfs/entrypoint-ecs.sh",
    ]
    ARM64 = [
      "${local.falcon_mount_path}/rootfs/lib/ld-linux-aarch64.so.1",
      "--library-path", "${local.falcon_mount_path}/rootfs/lib64",
      "${local.falcon_mount_path}/rootfs/bin/bash",
      "${local.falcon_mount_path}/rootfs/entrypoint-ecs.sh",
    ]
  }
  falcon_entrypoint_prefix = lookup(local.falcon_entrypoint_prefixes, var.cpu_architecture, null)

  falcon_init_container = {
    name                   = local.falcon_init_name
    image                  = local.falcon_image
    essential              = false
    readonlyRootFilesystem = true # writes only to the shared volume
    user                   = "0:0"
    entryPoint             = ["/bin/bash", "-c", lookup(local.falcon_init_commands, var.cpu_architecture, "")]
    mountPoints = concat([
      { sourceVolume = local.falcon_volume_name, containerPath = local.falcon_mount_path, readOnly = false },
      { sourceVolume = local.falcon_private_volume_name, containerPath = local.falcon_private_init_path, readOnly = false },
      ], local.falcon_patch_datadog ? [
      { sourceVolume = local.falcon_dd_private_volume_name, containerPath = local.falcon_dd_private_init_path, readOnly = false },
    ] : [])
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = module.app_logs.this.name
        awslogs-region        = var.platform.primary_region.name
        awslogs-stream-prefix = "crowdstrike-falcon-init"
      }
    }
  }

  # Every key resolves to null / the existing value when disabled, so existing services render as before.
  app_container_final = merge(local.app_container, {
    entryPoint = var.enable_crowdstrike_falcon ? concat(coalesce(local.falcon_entrypoint_prefix, []), coalesce(var.entry_point, [])) : null
    mountPoints = var.enable_crowdstrike_falcon ? concat(
      coalesce(var.mount_points, []),
      [
        { sourceVolume = local.falcon_volume_name, containerPath = local.falcon_mount_path, readOnly = true },
        { sourceVolume = local.falcon_private_volume_name, containerPath = local.falcon_private_app_path, readOnly = false },
      ]
    ) : var.mount_points
    linuxParameters = var.enable_crowdstrike_falcon ? { capabilities = { add = ["SYS_PTRACE"] } } : null
    # SUCCESS (exit 0), not COMPLETE: the app never starts if the sensor setup failed (fail closed).
    dependsOn = var.enable_crowdstrike_falcon ? [{ containerName = local.falcon_init_name, condition = "SUCCESS" }] : null
    secrets = concat(local.app_container.secrets, var.enable_crowdstrike_falcon ? [
      { name = local.falcon_env_cid, valueFrom = data.aws_ssm_parameter.crowdstrike_cid[0].arn },
      { name = local.falcon_env_token, valueFrom = data.aws_ssm_parameter.crowdstrike_provisioning_token[0].arn },
    ] : [])
    environment = concat(local.app_container.environment, var.enable_crowdstrike_falcon ? [
      { name = local.falcon_env_tags, value = local.falcon_tags },
    ] : [])
  })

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

  # Same Falcon patch as the app container. Every key resolves to the unpatched value when disabled.
  datadog_container_final = merge(local.datadog_container, {
    entryPoint = local.falcon_patch_datadog ? concat(coalesce(local.falcon_entrypoint_prefix, []), local.datadog_original_cmd) : null
    mountPoints = local.falcon_patch_datadog ? concat(local.datadog_container.mountPoints, [
      { sourceVolume = local.falcon_volume_name, containerPath = local.falcon_mount_path, readOnly = true },
      { sourceVolume = local.falcon_dd_private_volume_name, containerPath = local.falcon_private_app_path, readOnly = false },
    ]) : local.datadog_container.mountPoints
    linuxParameters = local.falcon_patch_datadog ? { capabilities = { add = ["SYS_PTRACE"] } } : null
    dependsOn       = local.falcon_patch_datadog ? [{ containerName = local.falcon_init_name, condition = "SUCCESS" }] : null
    secrets = concat(local.datadog_container.secrets, local.falcon_patch_datadog ? [
      { name = local.falcon_env_cid, valueFrom = data.aws_ssm_parameter.crowdstrike_cid[0].arn },
      { name = local.falcon_env_token, valueFrom = data.aws_ssm_parameter.crowdstrike_provisioning_token[0].arn },
    ] : [])
    environment = concat(local.datadog_container.environment, local.falcon_patch_datadog ? [
      { name = local.falcon_env_tags, value = "${local.falcon_tags},datadog-agent" },
    ] : [])
  })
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
      var.enable_crowdstrike_falcon ? [local.falcon_init_container] : [],
      [local.app_container_final],
      var.enable_datadog_agent ? [local.datadog_container_final] : [],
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
    for_each = var.enable_crowdstrike_falcon ? concat(
      [local.falcon_volume_name, local.falcon_private_volume_name],
      local.falcon_patch_datadog ? [local.falcon_dd_private_volume_name] : []
    ) : []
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

  lifecycle {
    precondition {
      condition     = !var.enable_crowdstrike_falcon || var.entry_point != null || var.command != null
      error_message = "enable_crowdstrike_falcon requires entry_point and/or command set to the app image's original ENTRYPOINT/CMD (the Falcon wrapper replaces the entrypoint, so ECS no longer uses the image's own)."
    }
    precondition {
      condition     = !var.enable_crowdstrike_falcon || can(regex("^[A-Za-z0-9_/-]+(,[A-Za-z0-9_/-]+)*$", local.falcon_tags))
      error_message = "CrowdStrike sensor tags may contain only letters, digits, '-', '_' and '/': got '${local.falcon_tags}'."
    }
    precondition {
      condition     = !var.enable_crowdstrike_falcon || local.falcon_entrypoint_prefix != null
      error_message = "CrowdStrike Falcon wrapper paths are not yet defined for cpu_architecture ${var.cpu_architecture}. Capture them from the CrowdStrike patching utility output and add them to local.falcon_entrypoint_prefixes."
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
    for_each = local.effective_alb_configuration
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
  # AWS target group names are limited to 32 characters and must not end
  # with a hyphen. Callers may pin an exact name via
  # alb_configuration[*].target_group_name. Otherwise the module generates one.
  target_group_name_max_length = 32

  # When a service has more than one alb_configuration entry, the map key is
  # part of the name so each entry gets a distinct one.
  target_group_name_includes_key = length(local.effective_alb_configuration) > 1

  # Full generated name, before the length limit is applied.
  #   one entry:       {app}-{env}-{service}-{protocol}
  #   several entries: {app}-{env}-{service}-{key}-{protocol}
  target_group_generated_names = {
    for k, v in local.effective_alb_configuration :
    k => (
      local.target_group_name_includes_key
      ? "${local.service_name_full}-${k}-${lower(v.target_group_protocol)}"
      : "${local.service_name_full}-${lower(v.target_group_protocol)}"
    )
  }

  # Cut from the end so the result is predictable across environments, then
  # drop any hyphen the cut left at the end.
  target_group_names = {
    for k, v in local.effective_alb_configuration :
    k => "${substr("${local.service_name_full}-${k}", 0, 26)}-${substr(lower(v.target_group_protocol), 0, 6)}"
  }
}

resource "aws_lb_target_group" "this" {
  for_each    = local.effective_alb_configuration
  name        = local.target_group_names[each.key]
  port        = local.alb_container_ports[each.key]
  protocol    = each.value.target_group_protocol
  vpc_id      = var.platform.vpc_id
  target_type = "ip"

  health_check {
    path                = each.value["health_check"].path
    port                = each.value["health_check"].port
    protocol            = each.value["health_check"].protocol
    matcher             = each.value["health_check"].matcher
    interval            = each.value["health_check"].interval
    timeout             = each.value["health_check"].timeout
    healthy_threshold   = each.value["health_check"].healthy_threshold
    unhealthy_threshold = each.value["health_check"].unhealthy_threshold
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
  for_each = local.effective_alb_configuration

  listener_arn = each.value.listener_arn
  priority     = each.value.priority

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
