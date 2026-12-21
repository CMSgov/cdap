# CDAP ECS Cluster Module
## Design Decisions

- **ACM certificates are not created here.** Use the `acm_certificate`
  module and pass ARNs explicitly. See architectural decision:
  *Explicit `acm_certificate` Module Instantiation*.
- **mTLS passphrase is ephemeral.** The proxy sidecar generates a
  one-time in-memory passphrase at startup, exports the cert from ACM,
  decrypts the private key to tmpfs, and discards the passphrase.
  No passphrase is stored in SSM or Terraform state.
- **ALB always targets the proxy when mTLS is enabled.** The proxy
  container receives ALB traffic on `proxy_listen_port` and forwards
  plain HTTP to the app container on localhost.
- **Image tag is managed via SSM.** The build workflow writes the image
  tag to SSM after a successful push. Terraform never overwrites it.

- **CrowdStrike Falcon is opt-in per service.** 'enable_crowdstrike_falcon = true'
  adds an init container that copies the Falcon sensor into a shared volume,
  wraps the app container's entrypoint so the sensor starts first, adds
  'SYS_PTRACE', and injects the CID and provisioning token from SSM. 

- **EFS volumes get IAM and network rules from the module.** Any volume with
  'efs_volume_configuration' always mounts with transit encryption enabled and
  the task role is granted 'elasticfilesystem:ClientMount', 'ClientWrite', and
  'ClientRootAccess' on that file system, limited to the access point when one
  is set. Listing the mount target security group in 'security_group_ids'
  also creates the task egress and mount target ingress rules on TCP 2049.
  See the 'modules/efs' README for provisioning and import guidance.


## Usage
A demo example is available in `services/611-tftesting-service`. 
A demo with use of ALB and ACM is in `services/612-tftesting-ecs-stack`

### EFS volume

```hcl
module "efs" {
  source   = "../../modules/efs"
  platform = module.platform
  name     = "efs"

  access_points = {
    app = {
      posix_user     = { uid = 1000, gid = 1000 }
      root_directory = {
        path          = "/app"
        creation_info = { owner_uid = 1000, owner_gid = 1000, permissions = "0755" }
      }
    }
  }
}

module "service" {
  source = "../../modules/service"
  # ...

  mount_points = [
    { containerPath = "/mnt/efs", sourceVolume = "efs" }
  ]

  volumes = [
    {
      name = "efs"
      efs_volume_configuration = {
        file_system_id     = module.efs.id
        security_group_ids = [module.efs.security_group_id]
        authorization_config = {
          access_point_id = module.efs.access_point_ids["app"]
          iam             = "ENABLED"
        }
      }
    }
  ]
}
```

Teams with an existing file system (for example BCDA) can keep passing the
file system and access point IDs from data sources. Adding 'security_group_ids'
with the module managed mount target security group is what switches the
network rules over to the module. Setting 'iam = "ENABLED"' makes the mount use
the task role, which the module already grants. 'transit_encryption' is still
accepted for backwards compatibility but is always ENABLED.

<!-- BEGIN_TF_DOCS -->
<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.40.0 |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.40.0 |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cluster_arn"></a> [cluster\_arn](#input\_cluster\_arn) | The ecs cluster ARN hosting the service and task. | `string` | n/a | yes |
| <a name="input_cpu"></a> [cpu](#input\_cpu) | Number of cpu units used by the task. | `number` | n/a | yes |
| <a name="input_memory"></a> [memory](#input\_memory) | Amount (in MiB) of memory used by the task. | `number` | n/a | yes |
| <a name="input_platform"></a> [platform](#input\_platform) | Object representing the CDAP plaform module. | <pre>object({<br/>    app                = string<br/>    cdap_env           = string<br/>    env                = string<br/>    kms_alias_primary  = object({ target_key_arn = string })<br/>    primary_region     = object({ name = string })<br/>    private_subnets    = map(object({ id = string }))<br/>    service            = string<br/>    account_id         = string<br/>    vpc_id             = string<br/>    account_env_suffix = string<br/>  })</pre> | n/a | yes |
| <a name="input_additional_dd_environment"></a> [additional\_dd\_environment](#input\_additional\_dd\_environment) | A list of additional environment variables to append to the default Datadog environment. | <pre>list(object({<br/>    name  = string,<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_additional_task_role_policies"></a> [additional\_task\_role\_policies](#input\_additional\_task\_role\_policies) | List of IAM managed policy ARNs to attach to the module-managed task role.<br/>Use this to grant the running container access to AWS resources<br/>(e.g., S3 buckets, DynamoDB tables, SQS queues) without modifying the module.<br/>Has no effect when task\_role\_arn is set (external role). | `map(string)` | `{}` | no |
| <a name="input_alb_configuration"></a> [alb\_configuration](#input\_alb\_configuration) | Map of ALB integrations.<br/>Each entry creates an aws\_lb\_target\_group and aws\_lb\_listener\_rule and wires<br/>one ECS service port mapping to that listener. Leave empty ({}) for no ALB<br/>integration.<br/><br/>listener\_arn            - ARN of the ALB HTTPS listener to attach a rule to<br/>port\_name               - Name of the entry in var.port\_mappings to route to<br/>priority                - Listener rule priority (1-50000), unique per entry<br/>path\_patterns           - Path pattern conditions for the listener rule<br/>target\_group\_protocol   - Protocol for the target group (HTTP or HTTPS)<br/>target\_group\_name       - Explicit target group name (max 32 chars). Defaults to<br/>                          "{app}-{env}-{service}-{protocol}" truncated from the end<br/>                          to 32 characters. Required when multiple entries would<br/>                          otherwise generate the same default name.<br/>security\_group\_id       - Security group ID for the ALB<br/>health\_check            - Target group health check settings | <pre>map(object({<br/>    listener_arn          = string<br/>    port_name             = string<br/>    priority              = number<br/>    path_patterns         = optional(list(string), ["/*"])<br/>    target_group_protocol = optional(string, "HTTP")<br/>    target_group_name     = optional(string, null)<br/>    security_group_id     = optional(string, null)<br/><br/>    health_check = optional(object({<br/>      path                = optional(string, "/health")<br/>      port                = optional(string, "traffic-port")<br/>      protocol            = optional(string, null)<br/>      matcher             = optional(string, "200-299")<br/>      interval            = optional(number, 30)<br/>      timeout             = optional(number, 5)<br/>      healthy_threshold   = optional(number, 2)<br/>      unhealthy_threshold = optional(number, 3)<br/>    }), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_alb_security_group_id"></a> [alb\_security\_group\_id](#input\_alb\_security\_group\_id) | Security group ID of the ALB. Required for enable\_alb\_integration are both set. Used to create security group rules allowing ALB traffic to reach the mTLS proxy. | `string` | `null` | no |
| <a name="input_command"></a> [command](#input\_command) | Only for testing. Setting this will trigger a SecurityHub alert. Overrides the default container command. | `list(string)` | `null` | no |
| <a name="input_container_environment"></a> [container\_environment](#input\_container\_environment) | The environment variables to pass to the container | <pre>list(object({<br/>    name  = string<br/>    value = string<br/>  }))</pre> | `[]` | no |
| <a name="input_container_secrets"></a> [container\_secrets](#input\_container\_secrets) | The secrets to pass to the container. For more information, see [Specifying Sensitive Data](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/specifying-sensitive-data.html) in the Amazon Elastic Container Service Developer Guide | <pre>list(object({<br/>    name      = string<br/>    valueFrom = string<br/>  }))</pre> | `[]` | no |
| <a name="input_cpu_architecture"></a> [cpu\_architecture](#input\_cpu\_architecture) | The cpu architecture needed. | `string` | `"ARM64"` | no |
| <a name="input_crowdstrike_falcon_image_digest"></a> [crowdstrike\_falcon\_image\_digest](#input\_crowdstrike\_falcon\_image\_digest) | Optional sha256 digest of the mirrored sensor image ("sha256:..."). When set, tasks pull by digest, proving it is the identical CMS Artifactory image. | `string` | `null` | no |
| <a name="input_crowdstrike_falcon_image_tag"></a> [crowdstrike\_falcon\_image\_tag](#input\_crowdstrike\_falcon\_image\_tag) | Tag of the Falcon container sensor image in the account's cdap-crowdstrike-falcon ECR repo, mirrored from CMS Artifactory (crowdstrike-remote/falcon-container/release). Use the tag CMS currently recommends on the onboarding ticket. | `string` | `"8.12.0-8207"` | no |
| <a name="input_dd_version"></a> [dd\_version](#input\_dd\_version) | Version of the application reported to Datadog APM | `string` | `"1.0.0"` | no |
| <a name="input_deployment_circuit_breaker"></a> [deployment\_circuit\_breaker](#input\_deployment\_circuit\_breaker) | Deployment circuit breaker configuration. Stops a failing deployment. Set rollback = true to automatically revert to the previous task definition on failure. | <pre>object({<br/>    enable   = optional(bool, true)<br/>    rollback = optional(bool, false)<br/>  })</pre> | `{}` | no |
| <a name="input_deployment_maximum_percent"></a> [deployment\_maximum\_percent](#input\_deployment\_maximum\_percent) | Upper limit (as a percentage of desired\_count) of the number of running tasks<br/>that can exist during a deployment.<br/>Default is 200 — allows doubling the task count during a rolling deploy. | `number` | `200` | no |
| <a name="input_deployment_minimum_healthy_percent"></a> [deployment\_minimum\_healthy\_percent](#input\_deployment\_minimum\_healthy\_percent) | Lower limit (as a percentage of desired\_count) of the number of running tasks<br/>that must remain healthy during a deployment.<br/>Default is 100 — no tasks are taken down before new ones are healthy. | `number` | `100` | no |
| <a name="input_desired_count"></a> [desired\_count](#input\_desired\_count) | Number of instances of the task definition to place and keep running. | `number` | `1` | no |
| <a name="input_ecr_repository_url"></a> [ecr\_repository\_url](#input\_ecr\_repository\_url) | ECR repository URL. If not provided, will be constructed from<br/>platform and service variables using the standard naming convention:<br/>{account}.dkr.ecr.{region}.amazonaws.com/{app}-{env}-{service} | `string` | `null` | no |
| <a name="input_enable_crowdstrike_falcon"></a> [enable\_crowdstrike\_falcon](#input\_enable\_crowdstrike\_falcon) | Adds CrowdStrike Falcon runtime protection to the app container (required by CMS for all<br/>container workloads). Adds an init container that copies the sensor into a shared volume,<br/>wraps the app container's entrypoint so the sensor starts first, and grants SYS\_PTRACE.<br/>Requires entry\_point and/or command to be set to the image's original ENTRYPOINT/CMD. | `bool` | `false` | no |
| <a name="input_enable_datadog_agent"></a> [enable\_datadog\_agent](#input\_enable\_datadog\_agent) | Whether to include the Datadog agent sidecar container. Disable for batch/job tasks, tasks with tight resource limits, or tasks without Datadog network access. | `bool` | `true` | no |
| <a name="input_enable_datadog_synthetics_ingress"></a> [enable\_datadog\_synthetics\_ingress](#input\_enable\_datadog\_synthetics\_ingress) | Whether to include the security group ingress rule allowing traffic from the CDAP Datadog private location synthetic test runner. | `bool` | `false` | no |
| <a name="input_enable_execute_command"></a> [enable\_execute\_command](#input\_enable\_execute\_command) | Used only for testing. Requires task role to have ssm Permissions for ECS Exec. | `bool` | `false` | no |
| <a name="input_enable_mtls_sidecar"></a> [enable\_mtls\_sidecar](#input\_enable\_mtls\_sidecar) | Retrieves the mTLS proxy sidecar from CDAP ECR.<br/>This flag is required separately because the data source count must be<br/>determinable at plan time, before the cert ARN is known. | `bool` | `false` | no |
| <a name="input_entry_point"></a> [entry\_point](#input\_entry\_point) | The app image's original ENTRYPOINT. Only used when enable\_crowdstrike\_falcon is true, because<br/>the Falcon wrapper replaces the entrypoint and ECS then ignores the image's ENTRYPOINT and CMD.<br/>Find it with: docker inspect --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' <image>. | `list(string)` | `null` | no |
| <a name="input_execution_role_arn"></a> [execution\_role\_arn](#input\_execution\_role\_arn) | Deprecated. Do not set. ARN of the role that grants Fargate agents permission to make AWS API calls to pull images for containers, get SSM params in the task definition, etc. Defaults to creation of a new role. | `string` | `null` | no |
| <a name="input_force_new_deployment"></a> [force\_new\_deployment](#input\_force\_new\_deployment) | When *changed* to `true`, trigger a new deployment of the ECS Service even when a deployment wouldn't otherwise be triggered by other changes. **Note**: This has no effect when the value is `false`, changed to `false`, or set to `true` between consecutive applies. | `bool` | `false` | no |
| <a name="input_health_check"></a> [health\_check](#input\_health\_check) | Health check that monitors the service. | <pre>object({<br/>    command     = list(string),<br/>    interval    = optional(number),<br/>    retries     = optional(number),<br/>    startPeriod = optional(number),<br/>    timeout     = optional(number)<br/>  })</pre> | `null` | no |
| <a name="input_health_check_grace_period_seconds"></a> [health\_check\_grace\_period\_seconds](#input\_health\_check\_grace\_period\_seconds) | Seconds to ignore failing load balancer health checks on newly instantiated tasks to prevent premature shutdown, up to 2147483647. Only valid for services configured to use load balancers. | `number` | `null` | no |
| <a name="input_image"></a> [image](#input\_image) | Optional image URI override. If not provided, the service module will<br/>use the image\_tag SSM parameter written by the build pipeline.<br/>NOTE: Direct image injection via this variable may be removed in a<br/>future release. Migrate to the build-and-push-docker workflow. | `string` | `null` | no |
| <a name="input_image_tag_service_name_override"></a> [image\_tag\_service\_name\_override](#input\_image\_tag\_service\_name\_override) | Override the service name used to construct the image tag SSM path.<br/>Use when the ECR repo and image tag SSM parameter belong to a different<br/>service than platform.service — for example, in test stacks that share<br/>a common test image. The service referenced by image\_tag must exist already.<br/>Defaults to local.service\_name.<br/>Resolves to: /<app>/<env>/nonsensitive/<override>/image-tag | `string` | `null` | no |
| <a name="input_load_balancers"></a> [load\_balancers](#input\_load\_balancers) | DEPRECATED. Use alb\_listener\_arn and related variables. container\_name is optional — defaults to the module's resolved service name. | <pre>list(object({<br/>    target_group_arn = string<br/>    container_name   = optional(string)<br/>    container_port   = number<br/>  }))</pre> | `null` | no |
| <a name="input_log_retention_days"></a> [log\_retention\_days](#input\_log\_retention\_days) | Number of days to retain ECS task logs in CloudWatch. Required for production is minimum 180. | `number` | `180` | no |
| <a name="input_mount_points"></a> [mount\_points](#input\_mount\_points) | The mount points for data volumes in your container | <pre>list(object({<br/>    containerPath = optional(string)<br/>    readOnly      = optional(bool)<br/>    sourceVolume  = optional(string)<br/>  }))</pre> | `null` | no |
| <a name="input_mtls_cert_arn"></a> [mtls\_cert\_arn](#input\_mtls\_cert\_arn) | ARN of the PCA-backed private certificate used by the mTLS sidecar.<br/>When provided, enables mtls sidecar. | `string` | `null` | no |
| <a name="input_mtls_domain"></a> [mtls\_domain](#input\_mtls\_domain) | FQDN the mTLS cert is issued for. Used by the startup self-test for hostname verification. | `string` | `null` | no |
| <a name="input_mtls_require_client_cert"></a> [mtls\_require\_client\_cert](#input\_mtls\_require\_client\_cert) | Not yet available. Whether to require client certificates on the mTLS proxy. Set to true only when client cert issuance is configured. | `bool` | `false` | no |
| <a name="input_port_mappings"></a> [port\_mappings](#input\_port\_mappings) | The list of port mappings for the container. Port mappings allow containers to access ports on the host container instance to send or receive traffic. For task definitions that use the awsvpc network mode, only specify the containerPort. | <pre>list(object({<br/>    appProtocol        = optional(string)<br/>    containerPort      = optional(number)<br/>    containerPortRange = optional(string)<br/>    hostPort           = optional(number)<br/>    name               = optional(string)<br/>    protocol           = optional(string)<br/>  }))</pre> | `null` | no |
| <a name="input_proxy_healthcheck_port"></a> [proxy\_healthcheck\_port](#input\_proxy\_healthcheck\_port) | Port for the proxy health check server (plain HTTP, no mTLS) | `number` | `8081` | no |
| <a name="input_proxy_listen_port"></a> [proxy\_listen\_port](#input\_proxy\_listen\_port) | Port the mTLS proxy sidecar listens on.<br/><br/>Traffic flow when enable\_mtls\_sidecar = true:<br/>  NLB --> proxy container :proxy\_listen\_port (mTLS)<br/>      --> app container   :first port in port\_mappings (plain HTTP, localhost)<br/><br/>The NLB target group is automatically pointed at this port.<br/>The caller does not need to set alb\_port\_name. | `number` | `8443` | no |
| <a name="input_proxy_sidecar_upstream_port"></a> [proxy\_sidecar\_upstream\_port](#input\_proxy\_sidecar\_upstream\_port) | Port the primary app container listens on. The proxy forwards to this port on localhost. | `number` | `8080` | no |
| <a name="input_readonly_root_filesystem"></a> [readonly\_root\_filesystem](#input\_readonly\_root\_filesystem) | Whether to set the container root filesystem as read-only. ONLY set to false for containers that require write access (e.g., Datadog Private Location worker). | `bool` | `true` | no |
| <a name="input_security_groups"></a> [security\_groups](#input\_security\_groups) | For most use cases, leave this empty. List of additional security group IDs to attach to the ECS task alongside the<br/>module-managed task security group.<br/><br/>By default, the module creates and manages its own security group for the ECS task,<br/>with a scoped HTTPS egress rule. Ingress rules and any additional egress rules<br/>(e.g., service-to-service via Service Connect) should be managed in the caller<br/>using aws\_vpc\_security\_group\_ingress\_rule / aws\_vpc\_security\_group\_egress\_rule<br/>referencing module.service.task\_security\_group\_id. | `list(string)` | `[]` | no |
| <a name="input_service_connect"></a> [service\_connect](#input\_service\_connect) | List of ports this service exposes via Service Connect. | <pre>list(object({<br/>    port      = number<br/>    port_name = string<br/>  }))</pre> | `[]` | no |
| <a name="input_service_connect_enabled"></a> [service\_connect\_enabled](#input\_service\_connect\_enabled) | Boolean value determining whether service connect is enabled | `bool` | `false` | no |
| <a name="input_service_discovery_namespace_name_override"></a> [service\_discovery\_namespace\_name\_override](#input\_service\_discovery\_namespace\_name\_override) | Override the Service Connect namespace name this service looks up.<br/>Defaults to the shared sc.<env>.<app>.internal.cms.gov namespace.<br/>Use only for a dedicated/isolated namespace (e.g. a test stack with its<br/>own cluster) that intentionally does not share the app+env namespace or a <br/>broader namespace we may move to for shared backend.<br/>Misuse risk: a service pointed at the wrong namespace will silently fail<br/>to resolve its Service Connect peers rather than erroring at plan time. | `string` | `null` | no |
| <a name="input_service_name_override"></a> [service\_name\_override](#input\_service\_name\_override) | Desired service name for the service tag on the aws ecs service.  Defaults to var.platform.app-var.platform.env-var.platform.service. | `string` | `null` | no |
| <a name="input_subnets"></a> [subnets](#input\_subnets) | Optional list of subnets associated with the service. Defaults to private subnets as specified by the platform module. | `list(string)` | `null` | no |
| <a name="input_volumes"></a> [volumes](#input\_volumes) | Configuration block for volumes that containers in your task may use.<br/><br/>For EFS volumes the module always enables transit encryption and grants the<br/>task role elasticfilesystem:ClientMount, ClientWrite, and ClientRootAccess on<br/>the file system. When authorization\_config.access\_point\_id is set the grant is<br/>limited to that access point. Set authorization\_config.iam = "ENABLED" so the<br/>mount uses the task role.<br/><br/>efs\_volume\_configuration.security\_group\_ids takes the EFS mount target security<br/>group(s), normally [module.efs.security\_group\_id]. For each entry the module<br/>creates a task egress rule and a mount target ingress rule on TCP 2049. It is a<br/>list so the number of rules is known at plan time even when the ID comes from a<br/>module that has not been applied yet. Pass a list literal, not a list output. | <pre>list(object({<br/>    configure_at_launch = optional(bool)<br/>    efs_volume_configuration = optional(object({<br/>      authorization_config = optional(object({<br/>        access_point_id = optional(string)<br/>        iam             = optional(string)<br/>      }))<br/>      file_system_id     = string<br/>      root_directory     = optional(string)<br/>      security_group_ids = optional(list(string), [])<br/>      transit_encryption = optional(string) # deprecated: accepted but ignored, always ENABLED<br/>    }))<br/>    s3files_volume_configuration = optional(object({<br/>      access_point_arn        = optional(string)<br/>      file_system_arn         = string<br/>      root_directory          = optional(string)<br/>      transit_encryption_port = optional(number)<br/>    }))<br/>    host_path = optional(string)<br/>    name      = string<br/>  }))</pre> | `null` | no |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_app_logs"></a> [app\_logs](#module\_app\_logs) | ../cloudwatch_log_group | n/a |
| <a name="module_datadog_logs"></a> [datadog\_logs](#module\_datadog\_logs) | ../cloudwatch_log_group | n/a |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Resources

| Name | Type |
| ---- | ---- |
| [aws_ecs_service.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_service) | resource |
| [aws_ecs_task_definition.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_task_definition) | resource |
| [aws_iam_policy.ecs_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_policy.service_connect_base](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_policy.service_connect_publisher](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_role.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.service_connect](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.ecs_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.service_connect_base](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.service_connect_publisher](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.task_additional](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_lb_listener_rule.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_listener_rule) | resource |
| [aws_lb_target_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_target_group) | resource |
| [aws_security_group.task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_ssm_parameter.image_tag](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ssm_parameter) | resource |
| [aws_vpc_security_group_egress_rule.https](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_egress_rule.task_to_efs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_egress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.alb_to_task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.datadog_synthetics](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.datadog_to_app](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.datadog_to_health](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.datadog_to_proxy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_vpc_security_group_ingress_rule.efs_from_task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_security_group_ingress_rule) | resource |
| [aws_ecr_repository.crowdstrike_falcon](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ecr_repository) | data source |
| [aws_iam_policy_document.ecs_exec](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.execution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.service_connect_base](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.service_connect_publisher](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.task](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_kms_alias.cdap](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/kms_alias) | data source |
| [aws_ram_resource_share.pace_ca](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ram_resource_share) | data source |
| [aws_service_discovery_http_namespace.service_discovery_namespace](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/service_discovery_http_namespace) | data source |
| [aws_ssm_parameter.active_image_tag](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.crowdstrike_cid](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.crowdstrike_provisioning_token](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.datadog_api_key](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.datadog_private_location_sg](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.mtls_image_tag](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_ssm_parameter.secrets](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |

<!--WARNING: GENERATED CONTENT with terraform-docs, e.g.
     'terraform-docs --config "$(git rev-parse --show-toplevel)/.terraform-docs.yml" .'
     Manually updating sections between TF_DOCS tags may be overwritten.
     See https://terraform-docs.io/user-guide/configuration/ for more information.
-->
## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_crowdstrike_falcon_enabled"></a> [crowdstrike\_falcon\_enabled](#output\_crowdstrike\_falcon\_enabled) | Whether the CrowdStrike Falcon sensor is added to this service's task definition. |
| <a name="output_ecs_service_id"></a> [ecs\_service\_id](#output\_ecs\_service\_id) | ID of the ECS service. |
| <a name="output_ecs_service_name"></a> [ecs\_service\_name](#output\_ecs\_service\_name) | Full name of the ECS service. |
| <a name="output_full_name_override"></a> [full\_name\_override](#output\_full\_name\_override) | Full name of the ECS service. |
| <a name="output_listener_rule_arns"></a> [listener\_rule\_arns](#output\_listener\_rule\_arns) | Map of ALB listener rule ARNs, keyed by alb\_configuration key. |
| <a name="output_service"></a> [service](#output\_service) | The ECS service resource. |
| <a name="output_service_connect_role_arn"></a> [service\_connect\_role\_arn](#output\_service\_connect\_role\_arn) | ARN of the Service Connect IAM role (if Service Connect is enabled). |
| <a name="output_target_group_arns"></a> [target\_group\_arns](#output\_target\_group\_arns) | Map of ALB target group ARNs, keyed by alb\_configuration key. |
| <a name="output_task_definition"></a> [task\_definition](#output\_task\_definition) | The ECS task definition resource. |
| <a name="output_task_role_arn"></a> [task\_role\_arn](#output\_task\_role\_arn) | ARN of the ECS task role (module-managed or externally provided). |
| <a name="output_task_security_group_id"></a> [task\_security\_group\_id](#output\_task\_security\_group\_id) | ID of the ECS task security group (module-managed or first caller-provided). |
<!-- END_TF_DOCS -->