output "transit_gateway_id" {
  value = aws_ec2_transit_gateway.this.id
}

output "firewall_arn" {
  value = aws_networkfirewall_firewall.this.arn
}

output "nat_public_ips" {
  value = [for e in aws_eip.nat : e.public_ip]
}

output "log_groups" {
  value = { for k, g in aws_cloudwatch_log_group.firewall : k => g.name }
}
