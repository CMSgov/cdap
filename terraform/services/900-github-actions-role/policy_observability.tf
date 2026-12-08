data "aws_iam_policy_document" "github_actions_observability" {
  # CloudWatch Read
  statement {
    sid = "CloudwatchRead"
    actions = [
      "cloudwatch:DescribeAlarms",
      "cloudwatch:DescribeAlarmsForMetric",
      "cloudwatch:ListTagsForResource",
    ]
    resources = ["*"]
  }

  # CloudWatch Write
  statement {
    sid = "CloudwatchAlarmsWrite"
    actions = [
      "cloudwatch:DeleteAlarms",
      "cloudwatch:DisableAlarmActions",
      "cloudwatch:EnableAlarmActions",
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:SetAlarmState",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
    ]
    resources = [
      "arn:aws:cloudwatch:*:*:alarm:${var.app}-${var.env}-*",
    ]
  }

  # Cloudwatch Logs Write
  statement {
    sid = "LogsWrite"
    actions = [
      "logs:AssociateKmsKey",
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:DeleteLogGroup",
      "logs:DeleteLogStream",
      "logs:DeleteMetricFilter",
      "logs:DeleteSubscriptionFilter",
      "logs:DisassociateKmsKey",
      "logs:PutMetricFilter",
      "logs:PutResourcePolicy",
      "logs:PutRetentionPolicy",
      "logs:PutSubscriptionFilter",
      "logs:TagResource",
      "logs:UntagResource",
    ]
    resources = [
      # ECS Container Insights
      # /aws/ecs/containerinsights/${app}-${env}*/performance
      "arn:aws:logs:*:*:log-group:/aws/ecs/containerinsights/${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/containerinsights/${var.app}-${var.env}*:*",

      # ECS Fargate — service level
      # /aws/ecs/fargate/${app}-${env}/${service}
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-${var.env}*:*",

      # ECS Fargate — sub-service level (e.g. datadog-agent sidecar)
      # /aws/ecs/fargate/${app}-${env}/${service}/${subservice}
      # Covered by the wildcard above since * matches the slash too...
      # actually NO — need explicit deeper pattern
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-${var.env}/*/*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-${var.env}/*/*:*",

      # ECS Fargate — ephemeral envs, whose names end with the parent env
      # /aws/ecs/fargate/${app}-<ephemeral>-${env}/${service}[/${subservice}]
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-*-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-*-${var.env}*:*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-*-${var.env}/*/*",
      "arn:aws:logs:*:*:log-group:/aws/ecs/fargate/${var.app}-*-${var.env}/*/*:*",

      # Lambda
      # /aws/lambda/${app}-${env}-*
      "arn:aws:logs:*:*:log-group:/aws/lambda/${var.app}-${var.env}-*",
      "arn:aws:logs:*:*:log-group:/aws/lambda/${var.app}-${var.env}-*:*",

      # RDS
      # /aws/rds/cluster/${app}-${env}/postgresql
      # /aws/rds/instance/${app}-${env}*/postgresql
      "arn:aws:logs:*:*:log-group:/aws/rds/cluster/${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/rds/cluster/${var.app}-${var.env}*:*",
      "arn:aws:logs:*:*:log-group:/aws/rds/instance/${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/rds/instance/${var.app}-${var.env}*:*",

      # EventBridge ECS events
      # /aws/events/ecs/${app}-${env}-*
      "arn:aws:logs:*:*:log-group:/aws/events/ecs/${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:/aws/events/ecs/${var.app}-${var.env}*:*",

      # WAF — required prefix
      "arn:aws:logs:*:*:log-group:aws-waf-logs-${var.app}-${var.env}*",
      "arn:aws:logs:*:*:log-group:aws-waf-logs-${var.app}-${var.env}*:*",

      # S3 server access logs — per-bucket log groups created by the bucket
      # module, named by generated bucket id (not app-env prefixed)
      "arn:aws:logs:*:*:log-group:/aws/s3/access-logs/*",
      "arn:aws:logs:*:*:log-group:/aws/s3/access-logs/*:*",

      # ALB access logs. Per-ALB log groups created by the lb module, named
      # by ALB name (ElbWrite already restricts ALB names to ${app}-*)
      "arn:aws:logs:*:*:log-group:/aws/alb/access-logs/${var.app}-*",
      "arn:aws:logs:*:*:log-group:/aws/alb/access-logs/${var.app}-*:*",
    ]
  }

  # Vended log delivery writes. CreateLogDelivery (used by WAF logging) is an
  # account-level action that does not support resource-level permissions.
  # Delivery source/destination/delivery resources (used for S3 server access
  # logs by the bucket module and 701-log-retention) have random IDs and
  # wildcard-only name patterns, so scoping adds nothing.
  statement {
    sid = "LogsVendedDeliveryWrite"
    actions = [
      "logs:CreateDelivery",
      "logs:CreateLogDelivery",
      "logs:DeleteDelivery",
      "logs:DeleteDeliveryDestination",
      "logs:DeleteDeliverySource",
      "logs:DeleteLogDelivery",
      "logs:PutDeliveryDestination",
      "logs:PutDeliverySource",
      "logs:PutResourcePolicy",
      "logs:TagResource",
      "logs:UntagResource",
      "logs:UpdateDeliveryConfiguration",
    ]
    resources = ["*"]
  }

  # Logs Read
  statement {
    sid = "LogsRead"
    actions = [
      "logs:Describe*",
      "logs:GetDelivery",
      "logs:GetDeliveryDestination",
      "logs:GetDeliveryDestinationPolicy",
      "logs:GetDeliverySource",
      "logs:GetLogGroupFields",
      "logs:List*",
    ]
    resources = ["*"]
  }

  statement {
    sid = "LogsCheck"
    actions = [
      "logs:PutMetricFilter",
      "logs:DeleteMetricFilter",
      "logs:DescribeMetricFilters"
    ]
    resources = [
      "arn:aws:logs:*:*:log-group:cms-cloud-cloudtrail-logs",
    ]
  }
}
