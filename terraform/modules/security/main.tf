locals {
  groups = {
    k3s = "Public application ingress and private MySQL access"
    db  = "Private MySQL access from the k3s security group"
    nat = "Outbound internet access for the private subnet"
  }
  public_web_ports = var.enable_https_ingress ? toset(["80", "443"]) : toset(["80"])
}

resource "aws_security_group" "server" {
  for_each = local.groups

  name        = "${var.prefix}-${each.key}-sg"
  description = each.value
  vpc_id      = var.vpc_id

  tags = { Name = "${var.prefix}-${each.key}-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "app" {
  for_each = local.public_web_ports

  security_group_id = aws_security_group.server["k3s"].id
  description       = "Public Traefik ingress"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "mysql" {
  security_group_id            = aws_security_group.server["db"].id
  description                  = "MySQL from the k3s instance security group"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = aws_security_group.server["k3s"].id
}

resource "aws_vpc_security_group_egress_rule" "mysql" {
  security_group_id            = aws_security_group.server["k3s"].id
  description                  = "MySQL in the private subnet"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = aws_security_group.server["db"].id
}

resource "aws_vpc_security_group_ingress_rule" "nat_https" {
  security_group_id = aws_security_group.server["nat"].id
  description       = "Private-subnet outbound HTTPS forwarded by NAT"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.private_subnet_cidr
}

# Public registries and AWS APIs have changing IPs. Limit egress to HTTPS.
#trivy:ignore:AWS-0104
resource "aws_vpc_security_group_egress_rule" "https" {
  for_each          = local.groups
  security_group_id = aws_security_group.server[each.key].id
  description       = "HTTPS for AWS APIs, package and container repositories"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "s3" {
  for_each          = toset(["k3s", "db"])
  security_group_id = aws_security_group.server[each.key].id
  description       = "HTTPS to regional S3 via the gateway endpoint"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = var.s3_prefix_list_id
}
