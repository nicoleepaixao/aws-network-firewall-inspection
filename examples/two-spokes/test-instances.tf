# Optional instances used by scripts/test.sh. No key pair and no inbound access from the internet:
# commands are sent with SSM, which itself crosses the firewall (.amazonaws.com is allowed).

variable "create_test_instances" {
  type    = bool
  default = false
}

locals {
  test_spokes = var.create_test_instances ? local.spokes : {}
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_iam_role" "test" {
  count = var.create_test_instances ? 1 : 0
  name  = "${local.name}-test-instance"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "test" {
  count      = var.create_test_instances ? 1 : 0
  role       = aws_iam_role.test[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "test" {
  count = var.create_test_instances ? 1 : 0
  name  = "${local.name}-test-instance"
  role  = aws_iam_role.test[0].name
}

resource "aws_security_group" "test" {
  #checkov:skip=CKV_AWS_382:Outbound is open on purpose, so that the firewall is what blocks it
  for_each    = local.test_spokes
  name        = "${local.name}-test-${each.key}"
  description = "Test instance: traffic between spokes and outbound"
  vpc_id      = aws_vpc.spoke[each.key].id

  # Both ports are open here on purpose, so that a blocked port 22 is the firewall's doing.
  ingress {
    description = "HTTPS port from the spokes"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = values(local.spokes)
  }
  ingress {
    description = "SSH port from the spokes"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = values(local.spokes)
  }
  egress {
    description = "All outbound, filtered by the firewall"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "test" {
  for_each      = local.test_spokes
  ami           = data.aws_ssm_parameter.al2023.value
  instance_type = "t3.micro"
  # The data instance sits in the second zone, so spoke to spoke traffic crosses zones.
  subnet_id              = aws_subnet.spoke["${each.key}-${each.key == "data" ? 1 : 0}"].id
  monitoring             = true
  ebs_optimized          = true
  vpc_security_group_ids = [aws_security_group.test[each.key].id]
  iam_instance_profile   = aws_iam_instance_profile.test[0].name

  # Listens on 443 and 22 so that the other spoke has something to reach.
  user_data = <<-EOT
    #!/bin/bash
    systemctl stop sshd
    nohup python3 -m http.server 443 >/dev/null 2>&1 &
    nohup python3 -m http.server 22 >/dev/null 2>&1 &
  EOT

  metadata_options {
    http_tokens = "required"
  }
  root_block_device {
    encrypted = true
  }

  tags = { Name = "${local.name}-test-${each.key}" }

  depends_on = [module.inspection, aws_route.spoke_default, aws_route_table_association.spoke]
}

output "test_instances" {
  value = { for k, i in aws_instance.test : k => { id = i.id, private_ip = i.private_ip } }
}
