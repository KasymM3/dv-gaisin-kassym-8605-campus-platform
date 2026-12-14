locals {
  mysql_data_device = "/dev/sdf"
  nodes = {
    k3s = {
      instance_type = var.k3s_instance_type
      subnet_id     = var.public_subnet_id
      root_size     = 40
      user_data = templatefile("${path.module}/k3s-user-data.sh.tftpl", {
        k3s_version = var.k3s_version
      })
    }
    db = {
      instance_type = var.db_instance_type
      subnet_id     = var.private_subnet_id
      root_size     = 12
      user_data = templatefile("${path.module}/mysql-user-data.sh.tftpl", {
        aws_region          = var.region
        db_root_secret_name = var.db_root_secret_name
        mysql_image         = var.mysql_image
        data_device         = local.mysql_data_device
      })
    }
    nat = {
      instance_type = var.nat_instance_type
      subnet_id     = var.public_subnet_id
      root_size     = 8
      user_data = templatefile("${path.module}/nat-user-data.sh.tftpl", {
        private_subnet_cidr = var.private_subnet_cidr
      })
    }
  }
}

resource "aws_instance" "server" {
  for_each = local.nodes

  ami           = var.ami_id
  instance_type = each.value.instance_type
  subnet_id     = each.value.subnet_id
  # AWS reports the EIP as a public address. Enforce private addressing for MySQL.
  associate_public_ip_address = each.key == "db" ? false : null
  source_dest_check           = each.key != "nat"
  vpc_security_group_ids      = [var.security_groups[each.key]]
  iam_instance_profile        = var.instance_profiles[each.key]
  user_data                   = each.value.user_data
  user_data_replace_on_change = true
  ebs_optimized               = true

  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = each.value.root_size
    tags        = { Name = "${var.prefix}-${each.key}-root" }
  }

  tags = { Name = "${var.prefix}-${each.key}" }
}

resource "aws_eip" "public" {
  for_each = toset(["k3s", "nat"])

  domain   = "vpc"
  instance = aws_instance.server[each.key].id

  tags = { Name = "${var.prefix}-${each.key}-ipv4" }
}

resource "aws_ebs_volume" "mysql" {
  availability_zone = var.availability_zone
  encrypted         = true
  size              = 20
  type              = "gp3"

  tags = { Name = "${var.prefix}-mysql-data" }
}

resource "aws_volume_attachment" "mysql" {
  device_name = local.mysql_data_device
  instance_id = aws_instance.server["db"].id
  volume_id   = aws_ebs_volume.mysql.id
}

output "instance_ids" {
  value = { for name, instance in aws_instance.server : name => instance.id }
}

output "k3s_public_ip" {
  value = aws_eip.public["k3s"].public_ip
}

output "nat_public_ip" {
  value = aws_eip.public["nat"].public_ip
}

output "nat_network_interface_id" {
  value = aws_instance.server["nat"].primary_network_interface_id
}

output "mysql_private_ip" {
  value = aws_instance.server["db"].private_ip
}
