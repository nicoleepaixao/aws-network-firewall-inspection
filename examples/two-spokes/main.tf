terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { Project = "network-firewall-inspection" }
  }
}

locals {
  name   = "nfw-demo"
  azs    = ["us-east-1a", "us-east-1b"]
  spokes = { app = "10.1.0.0/16", data = "10.2.0.0/16" }

  subnets = {
    for pair in setproduct(keys(local.spokes), [0, 1]) :
    "${pair[0]}-${pair[1]}" => { spoke = pair[0], index = pair[1] }
  }
}

resource "aws_vpc" "spoke" {
  for_each             = local.spokes
  cidr_block           = each.value
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-${each.key}" }
}

resource "aws_default_security_group" "spoke" {
  for_each = local.spokes
  vpc_id   = aws_vpc.spoke[each.key].id
}

resource "aws_subnet" "spoke" {
  for_each          = local.subnets
  vpc_id            = aws_vpc.spoke[each.value.spoke].id
  availability_zone = local.azs[each.value.index]
  cidr_block        = cidrsubnet(local.spokes[each.value.spoke], 8, each.value.index)
  tags              = { Name = "${local.name}-${each.key}" }
}

module "inspection" {
  source             = "../../modules/inspection"
  name               = local.name
  availability_zones = local.azs
  allowed_domains    = [".amazonaws.com", ".github.com"]

  # Demo only: lets "terraform destroy" remove everything.
  delete_protection = false

  spokes = {
    for k, cidr in local.spokes : k => {
      vpc_id     = aws_vpc.spoke[k].id
      cidr_block = cidr
      subnet_ids = [for key, s in local.subnets : aws_subnet.spoke[key].id if s.spoke == k]
    }
  }
}

resource "aws_flow_log" "spoke" {
  for_each        = local.spokes
  vpc_id          = aws_vpc.spoke[each.key].id
  traffic_type    = "ALL"
  log_destination = module.inspection.flow_logs.log_group_arn
  iam_role_arn    = module.inspection.flow_logs.role_arn
}

# Each spoke sends everything to the transit gateway.
resource "aws_route_table" "spoke" {
  for_each = local.spokes
  vpc_id   = aws_vpc.spoke[each.key].id
}

resource "aws_route" "spoke_default" {
  for_each               = local.spokes
  route_table_id         = aws_route_table.spoke[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = module.inspection.transit_gateway_id
}

resource "aws_route_table_association" "spoke" {
  for_each       = local.subnets
  subnet_id      = aws_subnet.spoke[each.key].id
  route_table_id = aws_route_table.spoke[each.value.spoke].id
}

output "nat_public_ips" {
  value = module.inspection.nat_public_ips
}

output "log_groups" {
  value = module.inspection.log_groups
}
