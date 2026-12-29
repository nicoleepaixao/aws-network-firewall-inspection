# Default deny: what is not allowed below is dropped and logged.

resource "aws_networkfirewall_rule_group" "domains" {
  encryption_configuration {
    type   = "CUSTOMER_KMS"
    key_id = aws_kms_key.this.arn
  }

  name     = "${var.name}-allowed-domains"
  type     = "STATEFUL"
  capacity = 100

  rule_group {
    # Sources live in the spoke VPCs, so HOME_NET must list them explicitly.
    rule_variables {
      ip_sets {
        key = "HOME_NET"
        ip_set {
          definition = local.spoke_cidrs
        }
      }
    }
    rules_source {
      rules_source_list {
        generated_rules_type = "ALLOWLIST"
        target_types         = ["HTTP_HOST", "TLS_SNI"]
        targets              = var.allowed_domains
      }
    }
    stateful_rule_options {
      rule_order = "STRICT_ORDER"
    }
  }
}

resource "aws_networkfirewall_rule_group" "east_west" {
  encryption_configuration {
    type   = "CUSTOMER_KMS"
    key_id = aws_kms_key.this.arn
  }

  name     = "${var.name}-east-west"
  type     = "STATEFUL"
  capacity = 100

  rule_group {
    rule_variables {
      ip_sets {
        key = "HOME_NET"
        ip_set {
          definition = local.spoke_cidrs
        }
      }
    }
    rules_source {
      rules_string = <<-RULES
        pass tcp $HOME_NET any -> $HOME_NET 443 (msg:"HTTPS between spokes"; flow:to_server; sid:1000001; rev:1;)
      RULES
    }
    stateful_rule_options {
      rule_order = "STRICT_ORDER"
    }
  }
}

# The default action alone lets some non-web connections through (seen on TCP 22 and 53),
# so everything that is not web traffic is dropped by an explicit rule.
resource "aws_networkfirewall_rule_group" "egress" {
  encryption_configuration {
    type   = "CUSTOMER_KMS"
    key_id = aws_kms_key.this.arn
  }

  name     = "${var.name}-egress-ports"
  type     = "STATEFUL"
  capacity = 100

  rule_group {
    rule_variables {
      ip_sets {
        key = "HOME_NET"
        ip_set {
          definition = local.spoke_cidrs
        }
      }
    }
    rules_source {
      rules_string = <<-RULES
        drop tcp $HOME_NET any -> !$HOME_NET ![80,443] (msg:"Non-web TCP egress"; flow:to_server; sid:1000002; rev:1;)
        drop tcp $HOME_NET any -> !$HOME_NET 443 (msg:"Not TLS on 443"; flow:to_server; app-layer-protocol:!tls; sid:1000005; rev:1;)
        drop tcp !$HOME_NET 443 -> $HOME_NET any (msg:"Not TLS on 443 reply"; flow:to_client; app-layer-protocol:!tls; sid:1000006; rev:1;)
        drop tcp $HOME_NET any -> !$HOME_NET 80 (msg:"Not HTTP on 80"; flow:to_server; app-layer-protocol:!http; sid:1000007; rev:1;)
        drop udp $HOME_NET any -> !$HOME_NET any (msg:"UDP egress"; sid:1000003; rev:1;)
        drop icmp $HOME_NET any -> !$HOME_NET any (msg:"ICMP egress"; sid:1000004; rev:1;)
      RULES
    }
    stateful_rule_options {
      rule_order = "STRICT_ORDER"
    }
  }
}

resource "aws_networkfirewall_firewall_policy" "this" {
  encryption_configuration {
    type   = "CUSTOMER_KMS"
    key_id = aws_kms_key.this.arn
  }

  name = var.name

  firewall_policy {
    stateless_default_actions          = ["aws:forward_to_sfe"]
    stateless_fragment_default_actions = ["aws:forward_to_sfe"]
    stateful_default_actions           = ["aws:drop_established", "aws:alert_established"]

    stateful_engine_options {
      rule_order = "STRICT_ORDER"
    }

    stateful_rule_group_reference {
      priority     = 10
      resource_arn = aws_networkfirewall_rule_group.domains.arn
    }
    stateful_rule_group_reference {
      priority     = 20
      resource_arn = aws_networkfirewall_rule_group.east_west.arn
    }
    stateful_rule_group_reference {
      priority     = 30
      resource_arn = aws_networkfirewall_rule_group.egress.arn
    }
  }
}

resource "aws_networkfirewall_firewall" "this" {
  #checkov:skip=CKV_AWS_344:Protection is on by default; the example turns it off so that destroy works
  encryption_configuration {
    type   = "CUSTOMER_KMS"
    key_id = aws_kms_key.this.arn
  }

  name                = var.name
  firewall_policy_arn = aws_networkfirewall_firewall_policy.this.arn
  vpc_id              = aws_vpc.this.id
  delete_protection   = var.delete_protection

  dynamic "subnet_mapping" {
    for_each = aws_subnet.firewall
    content {
      subnet_id = subnet_mapping.value.id
    }
  }
}

resource "aws_cloudwatch_log_group" "firewall" {
  for_each          = toset(["alert", "flow"])
  name              = "/aws/network-firewall/${var.name}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.this.arn
}

resource "aws_networkfirewall_logging_configuration" "this" {
  firewall_arn = aws_networkfirewall_firewall.this.arn

  logging_configuration {
    dynamic "log_destination_config" {
      for_each = aws_cloudwatch_log_group.firewall
      content {
        log_destination      = { logGroup = log_destination_config.value.name }
        log_destination_type = "CloudWatchLogs"
        log_type             = upper(log_destination_config.key)
      }
    }
  }
}
