# --------------------
# Execution Role IAM
#----------------------

resource "aws_iam_role" "execution" {
  count = var.execution_role_arn != null ? 0 : 1
  name  = "${local.service_name_full}-execution"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      },
    ]
  })
}

resource "aws_iam_role_policy" "execution" {
  count  = var.execution_role_arn != null ? 0 : 1
  name   = "${aws_ecs_task_definition.this.family}-execution"
  role   = aws_iam_role.execution[0].name
  policy = data.aws_iam_policy_document.execution[0].json
}

data "aws_iam_policy_document" "execution" {
  count = var.execution_role_arn != null ? 0 : 1
  statement {
    actions = [
      "ecr:GetAuthorizationToken",
      "ecr:BatchCheckLayerAvailability",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
      # No logs:CreateLogGroup. Log groups are Terraform managed to ensure long term storage compliance
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]
    resources = ["*"]
  }

  dynamic "statement" {
    for_each = length(data.aws_ssm_parameter.secrets) > 0 ? [1] : []
    content {
      sid    = "AllowSSMParameterAccess"
      effect = "Allow"
      actions = [
        "ssm:GetParameters",
        "ssm:GetParameter"
      ]
      resources = [for secret in data.aws_ssm_parameter.secrets : secret.arn]
    }
  }

  statement {
    sid    = "AllowDatadogandImageTagSSMAccess"
    effect = "Allow"
    actions = [
      "ssm:GetParameters",
      "ssm:GetParameter"
    ]
    resources = [
      data.aws_ssm_parameter.datadog_api_key.arn,
      data.aws_ssm_parameter.active_image_tag.arn
    ]
  }

  statement {
    actions = [
      "kms:Decrypt"
    ]
    resources = [var.platform.kms_alias_primary.target_key_arn]
    effect    = "Allow"
  }

  # CrowdStrike Falcon CID and provisioning token, injected as container secrets at task start
  dynamic "statement" {
    for_each = var.enable_crowdstrike_falcon ? [1] : []
    content {
      sid     = "AllowCrowdStrikeFalconSSM"
      effect  = "Allow"
      actions = ["ssm:GetParameters"]
      resources = [
        data.aws_ssm_parameter.crowdstrike_cid[0].arn,
        data.aws_ssm_parameter.crowdstrike_provisioning_token[0].arn,
      ]
    }
  }

  # The CrowdStrike parameters are encrypted with the cdap KMS key. Scope Decrypt to only those two
  # parameters (Parameter Store's PARAMETER_ARN encryption context), and only via SSM, so services
  # can't use the cdap key for anything else.
  dynamic "statement" {
    for_each = var.enable_crowdstrike_falcon ? [1] : []
    content {
      sid       = "AllowCrowdStrikeFalconKMSDecrypt"
      effect    = "Allow"
      actions   = ["kms:Decrypt"]
      resources = [data.aws_kms_alias.cdap[0].target_key_arn]

      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = ["ssm.${var.platform.primary_region.name}.amazonaws.com"]
      }

      condition {
        test     = "StringEquals"
        variable = "kms:EncryptionContext:PARAMETER_ARN"
        values = [
          data.aws_ssm_parameter.crowdstrike_cid[0].arn,
          data.aws_ssm_parameter.crowdstrike_provisioning_token[0].arn,
        ]
      }
    }
  }

  dynamic "statement" {
    for_each = (length(var.service_connect) > 0) ? [1] : []
    content {
      sid       = "AllowPassServiceConnectRole"
      actions   = ["iam:PassRole"]
      resources = [aws_iam_role.service_connect[0].arn]
    }
  }
}

# -------------------------
# Service Connect Role IAM
#---------------------------

resource "aws_iam_role" "service_connect" {
  count = var.service_connect_enabled ? 1 : 0
  name  = "${local.service_name_full}-service-connect"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "ecs.amazonaws.com" }
      },
      {
        Action    = "sts:AssumeRole"
        Effect    = "Allow"
        Principal = { Service = "ecs-tasks.amazonaws.com" }
      }
    ]
  })
}

# -------------------------------------------------------
# Service Connect Base Policy — for client and publishing services
# -------------------------------------------------------
data "aws_iam_policy_document" "service_connect_base" {
  statement {
    sid = "AllowPCATrustChainRefad"
    actions = [
      "acm-pca:GetCertificateAuthorityCertificate",
      "acm-pca:DescribeCertificateAuthority",
      "acm-pca:GetCertificate"
    ]
    resources = data.aws_ram_resource_share.pace_ca.resource_arns
  }

  statement {
    sid    = "AllowCertRead"
    effect = "Allow"
    actions = [
      "acm:DescribeCertificate",
      "acm:GetCertificate"
    ]
    resources = ["arn:aws:acm:${var.platform.primary_region.name}:${var.platform.account_id}:certificate/*"]

    condition {
      test     = "StringLike"
      variable = "acm:DomainName"
      values   = ["*.${local.service_discovery_namespace_name}"]
    }
  }

  statement {
    sid = "AllowSecretsManagerReadForTLS"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = ["arn:aws:secretsmanager:${var.platform.primary_region.name}:${var.platform.account_id}:secret:ecs-sc!*"]
  }

  statement {
    sid = "AllowKMSDecrypt"
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:GenerateDataKeyPair"
    ]
    resources = [var.platform.kms_alias_primary.target_key_arn]
  }
}

resource "aws_iam_policy" "service_connect_base" {
  count       = var.service_connect_enabled ? 1 : 0
  name        = "${local.service_name_full}-service-connect-base"
  description = "Base permissions for ECS Service Connect TLS — client and server"
  policy      = data.aws_iam_policy_document.service_connect_base.json
}

resource "aws_iam_role_policy_attachment" "service_connect_base" {
  count      = var.service_connect_enabled ? 1 : 0
  role       = aws_iam_role.service_connect[0].name
  policy_arn = aws_iam_policy.service_connect_base[0].arn
}

# -------------------------------------------------------
# Service Connect Policy — for services publishing ports
# -------------------------------------------------------
data "aws_iam_policy_document" "service_connect_publisher" {
  count = length(var.service_connect) > 0 ? 1 : 0

  statement {
    sid = "AllowPCAIssue"
    actions = [
      "acm-pca:IssueCertificate"
    ]
    resources = data.aws_ram_resource_share.pace_ca.resource_arns
  }

  statement {
    sid = "AllowCertExport"
    actions = [
      "acm:ExportCertificate"
    ]
    resources = ["arn:aws:acm:${var.platform.primary_region.name}:${var.platform.account_id}:certificate/*"]

    condition {
      test     = "StringLike"
      variable = "acm:DomainName"
      values   = ["*.${local.service_discovery_namespace_name}"]
    }
  }

  statement {
    sid = "AllowSecretsManagerLifecycleForTLS"
    actions = [
      "secretsmanager:CreateSecret",
      "secretsmanager:UpdateSecret",
      "secretsmanager:UpdateSecretVersionStage",
      "secretsmanager:DeleteSecret",
      "secretsmanager:PutSecretValue",
      "secretsmanager:TagResource",
      "secretsmanager:RotateSecret"
    ]
    resources = ["arn:aws:secretsmanager:${var.platform.primary_region.name}:${var.platform.account_id}:secret:ecs-sc!*"]
  }
}

resource "aws_iam_policy" "service_connect_publisher" {
  count       = length(var.service_connect) > 0 ? 1 : 0
  name        = "${local.service_name_full}-service-connect-publisher"
  description = "Publisher-only permissions for ECS Service Connect — cert issuance and secret lifecycle"
  policy      = data.aws_iam_policy_document.service_connect_publisher[0].json
}

resource "aws_iam_role_policy_attachment" "service_connect_publisher" {
  count      = length(var.service_connect) > 0 ? 1 : 0
  role       = aws_iam_role.service_connect[0].name
  policy_arn = aws_iam_policy.service_connect_publisher[0].arn
}

# -------------------------------------------------------
# Task Role — assumed by the running container
# -------------------------------------------------------
resource "aws_iam_role" "task" {
  name = "${local.service_name_full}-task-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "ecs-tasks.amazonaws.com" }
      }
    ]
  })

  tags = {
    Name = "${local.service_name_full}-task-role"
  }
}

resource "aws_iam_role_policy_attachment" "task_additional" {
  for_each = var.additional_task_role_policies

  role       = aws_iam_role.task.name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "task" {
  name   = "${local.service_name_full}-task-policy"
  role   = aws_iam_role.task.name
  policy = data.aws_iam_policy_document.task.json
}

locals {
  s3files_arns = distinct(compact(flatten([
    for v in coalesce(var.volumes, []) : [
      v.s3files_volume_configuration.file_system_arn,
      v.s3files_volume_configuration.access_point_arn,
    ] if v.s3files_volume_configuration != null
  ])))

  # EFS volumes keyed by volume name. Keys are known at plan time even when the
  # file system and access point IDs come from a module that has not been applied.
  efs_volumes = {
    for v in coalesce(var.volumes, []) : v.name => v.efs_volume_configuration
    if v.efs_volume_configuration != null
  }
  efs_arn_prefix = "arn:aws:elasticfilesystem:${var.platform.primary_region.name}:${var.platform.account_id}"

  efs_volumes_with_access_point = {
    for k, v in local.efs_volumes : k => v
    if v.authorization_config != null && v.authorization_config.access_point_id != null
  }
  efs_volumes_without_access_point = {
    for k, v in local.efs_volumes : k => v
    if v.authorization_config == null || v.authorization_config.access_point_id == null
  }
}

data "aws_iam_policy_document" "task" {
  dynamic "statement" {
    for_each = local.enable_mtls_sidecar ? [1] : []
    content {
      sid    = "AllowProxyACMExport"
      effect = "Allow"
      actions = [
        "acm:ExportCertificate",
        "acm:DescribeCertificate",
        "acm:GetCertificate"
      ]
      resources = [
        var.mtls_cert_arn
      ]
    }
  }

  dynamic "statement" {
    for_each = var.enable_mtls_sidecar ? [1] : []
    content {
      sid    = "AllowCDAPSidecarECRPull"
      effect = "Allow"
      actions = [
        "ecr:BatchCheckLayerAvailability",
        "ecr:GetDownloadUrlForLayer",
        "ecr:BatchGetImage"
      ]
      resources = [
        "arn:aws:ecr:${var.platform.primary_region.name}:${var.platform.account_id}:repository/cdap-mtls-sidecar"
      ]
    }
  }

  statement {
    sid = "AllowKMSDecrypt"
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey"
    ]
    resources = [var.platform.kms_alias_primary.target_key_arn]
  }

  dynamic "statement" {
    for_each = length(local.s3files_arns) > 0 ? [1] : []
    content {
      sid    = "AllowS3FilesClientAccess"
      effect = "Allow"
      actions = [
        "s3files:ClientMount",
        "s3files:ClientWrite",
        "s3files:ClientRootAccess",
      ]
      resources = local.s3files_arns
    }
  }

  # EFS client access. Only used by EFS when the volume mounts with iam = "ENABLED".
  # Access point mounts are limited to their access point.
  dynamic "statement" {
    for_each = length(local.efs_volumes_with_access_point) > 0 ? [1] : []
    content {
      sid    = "AllowEFSClientAccessViaAccessPoint"
      effect = "Allow"
      actions = [
        "elasticfilesystem:ClientMount",
        "elasticfilesystem:ClientWrite",
        "elasticfilesystem:ClientRootAccess",
      ]
      resources = [
        for k, v in local.efs_volumes_with_access_point :
        "${local.efs_arn_prefix}:file-system/${v.file_system_id}"
      ]

      condition {
        test     = "StringEquals"
        variable = "elasticfilesystem:AccessPointArn"
        values = [
          for k, v in local.efs_volumes_with_access_point :
          "${local.efs_arn_prefix}:access-point/${v.authorization_config.access_point_id}"
        ]
      }
    }
  }

  dynamic "statement" {
    for_each = length(local.efs_volumes_without_access_point) > 0 ? [1] : []
    content {
      sid    = "AllowEFSClientAccess"
      effect = "Allow"
      actions = [
        "elasticfilesystem:ClientMount",
        "elasticfilesystem:ClientWrite",
        "elasticfilesystem:ClientRootAccess",
      ]
      resources = [
        for k, v in local.efs_volumes_without_access_point :
        "${local.efs_arn_prefix}:file-system/${v.file_system_id}"
      ]
    }
  }
  # -------------------------------------------------------
  # Future: RDS IAM Authentication
  # Uncomment and fill in db-cluster-resource-id when ready
  # -------------------------------------------------------
  # statement {
  #   sid     = "AllowRDSIAMAuth"
  #   actions = ["rds-db:connect"]
  #   resources = [
  #     var.database_arn
  #   ]
  # }
}

# -------------------------------------------------------
# ECS Exec Enablement
# For use only in early testing, do not use widely
# -------------------------------------------------------
resource "aws_iam_policy" "ecs_exec" {
  count       = var.enable_execute_command ? 1 : 0
  name        = "${var.platform.app}-${var.platform.env}-${var.platform.service}-ecs-exec"
  description = "Allows ECS Exec (execute-command) for interactive debugging. Test environments only."
  policy      = data.aws_iam_policy_document.ecs_exec.json
}

data "aws_iam_policy_document" "ecs_exec" {
  statement {
    sid = "AllowECSExec"
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy_attachment" "ecs_exec" {
  count      = var.enable_execute_command ? 1 : 0
  role       = aws_iam_role.task.name
  policy_arn = aws_iam_policy.ecs_exec[0].arn
}
