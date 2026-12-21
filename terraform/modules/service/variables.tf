variable "cluster_arn" {
  description = "The ecs cluster ARN hosting the service and task."
  type        = string
}

variable "image" {
  description = <<-EOT
    Optional image URI override. If not provided, the service module will
    use the image_tag SSM parameter written by the build pipeline.
    NOTE: Direct image injection via this variable may be removed in a
    future release. Migrate to the build-and-push-docker workflow.
  EOT
  type        = string
  default     = null
}

variable "image_tag_service_name_override" {
  type        = string
  default     = null
  description = <<-EOT
    Override the service name used to construct the image tag SSM path.
    Use when the ECR repo and image tag SSM parameter belong to a different
    service than platform.service — for example, in test stacks that share
    a common test image. The service referenced by image_tag must exist already.
    Defaults to local.service_name.
    Resolves to: /<app>/<env>/nonsensitive/<override>/image-tag
  EOT
}

variable "ecr_repository_url" {
  description = <<-EOT
    ECR repository URL. If not provided, will be constructed from
    platform and service variables using the standard naming convention:
    {account}.dkr.ecr.{region}.amazonaws.com/{app}-{env}-{service}
  EOT
  type        = string
  default     = null
}

#
# mTLS Sidecar
#

variable "mtls_require_client_cert" {
  description = "Not yet available. Whether to require client certificates on the mTLS proxy. Set to true only when client cert issuance is configured."
  type        = bool
  default     = false
}

variable "enable_mtls_sidecar" {
  type        = bool
  default     = false
  description = <<-EOT
    Retrieves the mTLS proxy sidecar from CDAP ECR.
    This flag is required separately because the data source count must be
    determinable at plan time, before the cert ARN is known.
  EOT
}

variable "mtls_cert_arn" {
  type        = string
  default     = null
  description = <<-EOT
    ARN of the PCA-backed private certificate used by the mTLS sidecar.
    When provided, enables mtls sidecar.
  EOT
}

variable "mtls_domain" {
  description = "FQDN the mTLS cert is issued for. Used by the startup self-test for hostname verification."
  type        = string
  default     = null
}

variable "proxy_listen_port" {
  type        = number
  default     = 8443
  description = <<-EOT
    Port the mTLS proxy sidecar listens on.

    Traffic flow when enable_mtls_sidecar = true:
      NLB --> proxy container :proxy_listen_port (mTLS)
          --> app container   :first port in port_mappings (plain HTTP, localhost)

    The NLB target group is automatically pointed at this port.
    The caller does not need to set alb_port_name.
  EOT
}

variable "proxy_healthcheck_port" {
  description = "Port for the proxy health check server (plain HTTP, no mTLS)"
  type        = number
  default     = 8081
}

variable "proxy_sidecar_upstream_port" {
  type        = number
  default     = 8080
  description = "Port the primary app container listens on. The proxy forwards to this port on localhost."
}

variable "alb_security_group_id" {
  description = "Security group ID of the ALB. Required for enable_alb_integration are both set. Used to create security group rules allowing ALB traffic to reach the mTLS proxy."
  type        = string
  default     = null


  validation {
    condition = !(
      var.mtls_cert_arn != null &&
      var.alb_configuration.alb_listener_arn != null &&
      var.alb_security_group_id == null
    )
    error_message = "alb_security_group_id is required when mtls_cert_arn and alb_listener_arn are both set."
  }
}

# -------------------------------------------------------
# ECS Service Connect (optional)
# -------------------------------------------------------

variable "service_connect" {
  default     = []
  description = "List of ports this service exposes via Service Connect."
  type = list(object({
    port      = number
    port_name = string
  }))

  validation {
    condition     = length(distinct([for sc in var.service_connect : sc.port_name])) == length(var.service_connect)
    error_message = "port_name must be unique within a single service's service_connect list."
  }
}

variable "service_connect_enabled" {
  default     = false
  description = "Boolean value determining whether service connect is enabled"
  type        = bool
}

variable "service_discovery_namespace_name_override" {
  type        = string
  default     = null
  description = <<-EOT
    Override the Service Connect namespace name this service looks up.
    Defaults to the shared sc.<env>.<app>.internal.cms.gov namespace.
    Use only for a dedicated/isolated namespace (e.g. a test stack with its
    own cluster) that intentionally does not share the app+env namespace or a 
    broader namespace we may move to for shared backend.
    Misuse risk: a service pointed at the wrong namespace will silently fail
    to resolve its Service Connect peers rather than erroring at plan time.
  EOT
}

variable "deployment_circuit_breaker" {
  type = object({
    enable   = optional(bool, true)
    rollback = optional(bool, false)
  })
  default     = {}
  description = "Deployment circuit breaker configuration. Stops a failing deployment. Set rollback = true to automatically revert to the previous task definition on failure."
}

variable "enable_execute_command" {
  type        = bool
  default     = false
  description = "Used only for testing. Requires task role to have ssm Permissions for ECS Exec."
}

variable "command" {
  description = "Only for testing. Setting this will trigger a SecurityHub alert. Overrides the default container command."
  type        = list(string)
  default     = null
}

# -------------------------------------------------------
# ECS Task (optional)
# -------------------------------------------------------

variable "container_environment" {
  description = "The environment variables to pass to the container"
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}

variable "container_secrets" {
  description = "The secrets to pass to the container. For more information, see [Specifying Sensitive Data](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/specifying-sensitive-data.html) in the Amazon Elastic Container Service Developer Guide"
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []
}

variable "cpu" {
  description = "Number of cpu units used by the task."
  type        = number
}

variable "health_check_grace_period_seconds" {
  default     = null
  description = "Seconds to ignore failing load balancer health checks on newly instantiated tasks to prevent premature shutdown, up to 2147483647. Only valid for services configured to use load balancers."
  type        = number
}

variable "deployment_minimum_healthy_percent" {
  type        = number
  default     = 100
  description = <<-EOT
    Lower limit (as a percentage of desired_count) of the number of running tasks
    that must remain healthy during a deployment.
    Default is 100 — no tasks are taken down before new ones are healthy.
  EOT
}

variable "deployment_maximum_percent" {
  type        = number
  default     = 200
  description = <<-EOT
    Upper limit (as a percentage of desired_count) of the number of running tasks
    that can exist during a deployment.
    Default is 200 — allows doubling the task count during a rolling deploy.
  EOT
}

variable "desired_count" {
  description = "Number of instances of the task definition to place and keep running."
  type        = number
  default     = 1
}

variable "execution_role_arn" {
  description = "Deprecated. Do not set. ARN of the role that grants Fargate agents permission to make AWS API calls to pull images for containers, get SSM params in the task definition, etc. Defaults to creation of a new role."
  type        = string
  default     = null
}

variable "force_new_deployment" {
  description = "When *changed* to `true`, trigger a new deployment of the ECS Service even when a deployment wouldn't otherwise be triggered by other changes. **Note**: This has no effect when the value is `false`, changed to `false`, or set to `true` between consecutive applies."
  type        = bool
  default     = false
}

variable "cpu_architecture" {
  description = "The cpu architecture needed."
  type        = string
  default     = "ARM64"
}

variable "load_balancers" {
  description = "DEPRECATED. Use alb_listener_arn and related variables. container_name is optional — defaults to the module's resolved service name."
  type = list(object({
    target_group_arn = string
    container_name   = optional(string)
    container_port   = number
  }))
  default = null
}

#--------------------
# ALB Connection
#--------------------

variable "alb_configuration" {
  description = <<-EOT
    Map of ALB integrations.
    Each entry creates an aws_lb_target_group and aws_lb_listener_rule and wires
    one ECS service port mapping to that listener. Leave empty ({}) for no ALB
    integration.

    listener_arn            - ARN of the ALB HTTPS listener to attach a rule to
    port_name               - Name of the entry in var.port_mappings to route to
    priority                - Listener rule priority (1-50000), unique per entry
    path_patterns           - Path pattern conditions for the listener rule
    target_group_protocol   - Protocol for the target group (HTTP or HTTPS)
    target_group_name       - Explicit target group name (max 32 chars). Defaults to
                              "{app}-{env}-{service}-{protocol}" truncated from the end
                              to 32 characters. Required when multiple entries would
                              otherwise generate the same default name.
    security_group_id       - Security group ID for the ALB
    health_check            - Target group health check settings
  EOT

  type = map(object({
    listener_arn          = string
    port_name             = string
    priority              = number
    path_patterns         = optional(list(string), ["/*"])
    target_group_protocol = optional(string, "HTTP")
    target_group_name     = optional(string, null)
    security_group_id     = optional(string, null)

    health_check = optional(object({
      path                = optional(string, "/health")
      port                = optional(string, "traffic-port")
      protocol            = optional(string, null)
      matcher             = optional(string, "200-299")
      interval            = optional(number, 30)
      timeout             = optional(number, 5)
      healthy_threshold   = optional(number, 2)
      unhealthy_threshold = optional(number, 3)
    }), {})
  }))

  default = {}

  validation {
    condition = alltrue([
      for k, v in var.alb_configuration : v.priority >= 1 && v.priority <= 50000
    ])
    error_message = "Each alb_configuration[*].priority must be between 1 and 50000."
  }

  validation {
    condition     = length(distinct([for k, v in var.alb_configuration : v.priority])) == length(var.alb_configuration)
    error_message = "alb_configuration priorities must be unique across all entries."
  }

  validation {
    condition = alltrue([
      for k, v in var.alb_configuration :
      v.target_group_name == null || can(regex("^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", v.target_group_name))
    ])
    error_message = "alb_configuration[*].target_group_name must be 1-32 alphanumeric characters or hyphens and must not begin or end with a hyphen."
  }

  validation {
    condition = alltrue([
      for k, v in var.alb_configuration :
      !(var.mtls_cert_arn != null && v.security_group_id == null)
    ])
    error_message = "security_group_id is required for every alb_configuration entry when mtls_cert_arn is set."
  }
}

# reference:  https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task_definition_parameters.html#task_size
variable "memory" {
  description = "Amount (in MiB) of memory used by the task."
  type        = number
}

variable "readonly_root_filesystem" {
  description = "Whether to set the container root filesystem as read-only. ONLY set to false for containers that require write access (e.g., Datadog Private Location worker)."
  type        = bool
  default     = true
}

variable "mount_points" {
  description = "The mount points for data volumes in your container"
  type = list(object({
    containerPath = optional(string)
    readOnly      = optional(bool)
    sourceVolume  = optional(string)
  }))
  default = null
}

variable "platform" {
  description = "Object representing the CDAP plaform module."
  type = object({
    app                = string
    cdap_env           = string
    env                = string
    kms_alias_primary  = object({ target_key_arn = string })
    primary_region     = object({ name = string })
    private_subnets    = map(object({ id = string }))
    service            = string
    account_id         = string
    vpc_id             = string
    account_env_suffix = string
  })
}

variable "port_mappings" {
  description = "The list of port mappings for the container. Port mappings allow containers to access ports on the host container instance to send or receive traffic. For task definitions that use the awsvpc network mode, only specify the containerPort."
  type = list(object({
    appProtocol        = optional(string)
    containerPort      = optional(number)
    containerPortRange = optional(string)
    hostPort           = optional(number)
    name               = optional(string)
    protocol           = optional(string)
  }))
  default = null

  validation {
    condition = (
      !var.enable_mtls_sidecar ||
      var.port_mappings != null && length([
        for pm in coalesce(var.port_mappings, []) : pm
        if pm.name != "proxy" && pm.containerPort != null
      ]) > 0
    )
    error_message = "port_mappings must contain at least one non-proxy named port when enable_mtls_sidecar = true."
  }
}

variable "health_check" {
  description = "Health check that monitors the service."
  type = object({
    command     = list(string),
    interval    = optional(number),
    retries     = optional(number),
    startPeriod = optional(number),
    timeout     = optional(number)
  })
  default = null
}

# FIXME Remove option for external security groups in PLT-1824
variable "security_groups" {
  description = <<-EOT
    For most use cases, leave this empty. List of additional security group IDs to attach to the ECS task alongside the
    module-managed task security group.

    By default, the module creates and manages its own security group for the ECS task,
    with a scoped HTTPS egress rule. Ingress rules and any additional egress rules
    (e.g., service-to-service via Service Connect) should be managed in the caller
    using aws_vpc_security_group_ingress_rule / aws_vpc_security_group_egress_rule
    referencing module.service.task_security_group_id.
  EOT
  type        = list(string)
  default     = []
}

variable "service_name_override" {
  description = "Desired service name for the service tag on the aws ecs service.  Defaults to var.platform.app-var.platform.env-var.platform.service."
  type        = string
  default     = null
}

variable "subnets" {
  description = "Optional list of subnets associated with the service. Defaults to private subnets as specified by the platform module."
  type        = list(string)
  default     = null
}

variable "volumes" {
  description = <<-EOT
    Configuration block for volumes that containers in your task may use.

    For EFS volumes the module always enables transit encryption and grants the
    task role elasticfilesystem:ClientMount, ClientWrite, and ClientRootAccess on
    the file system. When authorization_config.access_point_id is set the grant is
    limited to that access point. Set authorization_config.iam = "ENABLED" so the
    mount uses the task role.

    efs_volume_configuration.security_group_ids takes the EFS mount target security
    group(s), normally [module.efs.security_group_id]. For each entry the module
    creates a task egress rule and a mount target ingress rule on TCP 2049. It is a
    list so the number of rules is known at plan time even when the ID comes from a
    module that has not been applied yet. Pass a list literal, not a list output.
  EOT
  type = list(object({
    configure_at_launch = optional(bool)
    efs_volume_configuration = optional(object({
      authorization_config = optional(object({
        access_point_id = optional(string)
        iam             = optional(string)
      }))
      file_system_id     = string
      root_directory     = optional(string)
      security_group_ids = optional(list(string), [])
      transit_encryption = optional(string) # deprecated: accepted but ignored, always ENABLED
    }))
    s3files_volume_configuration = optional(object({
      access_point_arn        = optional(string)
      file_system_arn         = string
      root_directory          = optional(string)
      transit_encryption_port = optional(number)
    }))
    host_path = optional(string)
    name      = string
  }))
  default = null
}

variable "log_retention_days" {
  type        = number
  default     = 180
  description = "Number of days to retain ECS task logs in CloudWatch. Required for production is minimum 180."

  validation {
    condition = contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731,
      1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.log_retention_days
    )
    error_message = "log_retention_days must be a value supported by CloudWatch Logs (e.g. 30, 90, 180, 365, 731). See: https://docs.aws.amazon.com/AmazonCloudWatchLogs/latest/APIReference/API_PutRetentionPolicy.html"
  }
}

## IAM
variable "additional_task_role_policies" {
  type        = map(string)
  default     = {}
  description = <<-EOT
    List of IAM managed policy ARNs to attach to the module-managed task role.
    Use this to grant the running container access to AWS resources
    (e.g., S3 buckets, DynamoDB tables, SQS queues) without modifying the module.
    Has no effect when task_role_arn is set (external role).
  EOT
}


## Monitoring
variable "enable_datadog_agent" {
  description = "Whether to include the Datadog agent sidecar container. Disable for batch/job tasks, tasks with tight resource limits, or tasks without Datadog network access."
  type        = bool
  default     = true
}

variable "enable_datadog_synthetics_ingress" {
  description = "Whether to include the security group ingress rule allowing traffic from the CDAP Datadog private location synthetic test runner."
  type        = bool
  default     = false
}

variable "dd_version" {
  description = "Version of the application reported to Datadog APM"
  type        = string
  default     = "1.0.0"
}

variable "additional_dd_environment" {
  default     = []
  description = "A list of additional environment variables to append to the default Datadog environment."
  type = list(object({
    name  = string,
    value = string
  }))
}

# -------------------------------------------------------
# CrowdStrike Falcon container sensor (CLDSPT-117168)
# -------------------------------------------------------
variable "enable_crowdstrike_falcon" {
  description = <<-EOT
    Adds CrowdStrike Falcon runtime protection to the app container (required by CMS for all
    container workloads). Adds an init container that copies the sensor into a shared volume,
    wraps the app container's entrypoint so the sensor starts first, and grants SYS_PTRACE.
    Requires entry_point and/or command to be set to the image's original ENTRYPOINT/CMD.
  EOT
  type        = bool
  default     = false
}

variable "crowdstrike_falcon_image_tag" {
  description = "Tag of the Falcon container sensor image in the account's cdap-crowdstrike-falcon ECR repo, mirrored from CMS Artifactory (crowdstrike-remote/falcon-container/release). Use the tag CMS currently recommends on the onboarding ticket."
  type        = string
  default     = "8.12.0-8207"
}

variable "crowdstrike_falcon_image_digest" {
  description = "Optional sha256 digest of the mirrored sensor image (\"sha256:...\"). When set, tasks pull by digest, proving it is the identical CMS Artifactory image."
  type        = string
  default     = null
  validation {
    condition     = var.crowdstrike_falcon_image_digest == null || can(regex("^sha256:[0-9a-f]{64}$", var.crowdstrike_falcon_image_digest))
    error_message = "crowdstrike_falcon_image_digest must look like sha256:<64 hex characters>."
  }
}

variable "entry_point" {
  description = <<-EOT
    The app image's original ENTRYPOINT. Only used when enable_crowdstrike_falcon is true, because
    the Falcon wrapper replaces the entrypoint and ECS then ignores the image's ENTRYPOINT and CMD.
    Find it with: docker inspect --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' <image>.
  EOT
  type        = list(string)
  default     = null
}
