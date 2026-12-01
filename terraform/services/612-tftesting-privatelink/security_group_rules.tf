# Consumer to PrivateLink endpoint
resource "aws_vpc_security_group_egress_rule" "consumer_to_endpoint" {
  count                        = local.services_enabled ? 1 : 0
  security_group_id            = module.service_consumer[0].task_security_group_id
  referenced_security_group_id = module.privatelink_endpoint[0].security_group_id
  from_port                    = 443
  to_port                      = 443
  ip_protocol                  = "tcp"
  description                  = "Consumer to PrivateLink endpoint, port 443"
}

resource "aws_vpc_security_group_ingress_rule" "endpoint_from_consumer" {
  count                        = local.services_enabled ? 1 : 0
  security_group_id            = module.privatelink_endpoint[0].security_group_id
  referenced_security_group_id = module.service_consumer[0].task_security_group_id
  from_port                    = 443
  to_port                      = 443
  ip_protocol                  = "tcp"
  description                  = "Consumer to PrivateLink endpoint, port 443"
}

