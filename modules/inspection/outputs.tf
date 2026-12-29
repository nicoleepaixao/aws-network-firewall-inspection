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

output "kms_key_arn" {
  value = aws_kms_key.this.arn
}

output "flow_logs" {
  description = "Role and key to reuse for the flow logs of the spoke VPCs."
  value       = { role_arn = aws_iam_role.vpc_flow.arn, log_group_arn = aws_cloudwatch_log_group.vpc_flow.arn }
}
