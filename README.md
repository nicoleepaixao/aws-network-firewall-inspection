# Centralized inspection with AWS Network Firewall

Terraform module that sends the traffic of several VPCs through one inspection VPC, with AWS Network Firewall, a Transit Gateway and a default-deny policy.

**Status:** validated with `terraform validate`. It has **not** been applied to an AWS account yet.

![Centralized inspection architecture](docs/arquitetura.svg)

## How traffic flows

| Path | Route |
|---|---|
| Spoke to internet | spoke, Transit Gateway, firewall endpoint, NAT gateway, internet gateway |
| Return from internet | internet gateway, NAT gateway, firewall endpoint, Transit Gateway, spoke |
| Spoke to spoke | spoke, Transit Gateway, firewall endpoint, Transit Gateway, spoke |

Each Availability Zone uses its own firewall endpoint and NAT gateway. Appliance mode on the inspection attachment keeps both directions of a connection in the same zone.

## Policy

- Strict rule order; connections that match no rule are dropped and logged.
- HTTP and TLS only to the domains in `allowed_domains`.
- Between spokes, only TCP 443.
- Alert and flow logs in CloudWatch Logs.

## Use it

```hcl
module "inspection" {
  source             = "./modules/inspection"
  name               = "prod"
  availability_zones = ["us-east-1a", "us-east-1b"]
  allowed_domains    = [".amazonaws.com", ".github.com"]

  spokes = {
    app = {
      vpc_id     = aws_vpc.app.id
      cidr_block = aws_vpc.app.cidr_block
      subnet_ids = aws_subnet.app[*].id
    }
  }
}
```

The spoke route tables must send `0.0.0.0/0` to `module.inspection.transit_gateway_id`. The [two-spoke example](examples/two-spokes) does that.

## Run the example

```bash
cd examples/two-spokes
terraform init
terraform plan
terraform apply    # creates billable resources
terraform destroy  # remove them when you finish
```

## Test after apply

Run from an instance in a spoke, connected with SSM Session Manager (the example does not create instances).

| Test | Expected |
|---|---|
| `curl -sS -m 10 https://api.github.com` | answers |
| `curl -sS -m 10 https://example.com` | times out, with an alert in the log |
| `nc -vz -w 5 <ip in the other spoke> 22` | times out |

SSM itself needs `.amazonaws.com` in the allow list.

## Cost

Network Firewall endpoints, NAT gateways and Transit Gateway attachments are billed per hour, plus per GB processed. With two zones this example runs two firewall endpoints and two NAT gateways all the time. Check the [Network Firewall](https://aws.amazon.com/network-firewall/pricing/), [VPC](https://aws.amazon.com/vpc/pricing/) and [Transit Gateway](https://aws.amazon.com/transit-gateway/pricing/) pricing pages before applying.

## Limitations

- DNS queries to the VPC resolver do not cross the firewall. Use Route 53 Resolver DNS Firewall for that.
- TLS is filtered by the server name (SNI). Payloads are not decrypted.
- One region. The inspection VPC CIDR must be a `/16`.
