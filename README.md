# Centralized inspection with AWS Network Firewall

Terraform module that sends the traffic of several VPCs through one inspection VPC, with AWS Network Firewall, a Transit Gateway and a default-deny policy.

**Status:** applied to a test account in `us-east-1` in December 2026, the twelve checks below passed, and everything was destroyed afterwards.

![Centralized inspection architecture](docs/architecture-overview.png)

**[Architecture diagrams (PDF)](docs/architecture-diagrams.pdf):** overview, routing hop by hop, how a packet is judged and logging.

**[Implementation guide (PDF)](docs/implementation-guide.pdf):** inspection and egress fundamentals, real-world cases, network design, routing, every firewall rule, security, tests and operations.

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
- Outbound TCP other than 80 and 443, all outbound UDP and ICMP are dropped.
- On port 443 only TLS is accepted, and on port 80 only HTTP.
- Between spokes, only TCP 443.
- Alert and flow logs in CloudWatch Logs.

## Security defaults

- A customer managed KMS key, with rotation, encrypts the firewall, its policy, the rule groups and the log groups.
- VPC Flow Logs on the inspection VPC (the example also turns them on for the spokes).
- Logs are kept for 365 days.
- Delete protection is on by default. The example turns it off so that `terraform destroy` works.
- CI runs Checkov and fails on new findings. The two exceptions are justified in the code.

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

## Test

Create the two optional test instances, run the script (it needs `jq` and credentials for the same account), then remove everything.

```bash
terraform -chdir=examples/two-spokes apply -var create_test_instances=true
./scripts/test.sh
terraform -chdir=examples/two-spokes destroy -var create_test_instances=true
```

The script sends commands to the `app` instance with SSM, which reaches AWS through the firewall, so `.amazonaws.com` must be in the allow list.

| Check, from the app spoke | Result |
|---|---|
| HTTPS to an allowed domain | allowed |
| HTTP to an allowed domain | allowed |
| Internet traffic leaves with a NAT gateway address | yes |
| HTTPS to a domain not in the list | blocked |
| HTTP to a domain not in the list | blocked |
| DNS over TCP to a public resolver | blocked |
| DNS over UDP to a public resolver | blocked |
| Ping to the internet | blocked |
| SSH to the internet | blocked |
| SSH over port 443 | blocked |
| TCP 443 to the other spoke, in another zone | allowed |
| TCP 22 to the other spoke | blocked |

## What testing found

- **The default action was not enough.** With only `aws:drop_established`, an SSH server on the internet still answered. Explicit drop rules fixed it.
- **A port is not a protocol.** SSH over port 443 worked until non-TLS traffic on 443 was dropped.
- **Mind `$EXTERNAL_NET` in a rule group that overrides `HOME_NET`.** A new rule also blocked traffic between spokes; using `!$HOME_NET` fixed it.

## Cost

Network Firewall endpoints, NAT gateways and Transit Gateway attachments are billed per hour, plus per GB processed. With two zones this example runs two firewall endpoints and two NAT gateways all the time. Check the [Network Firewall](https://aws.amazon.com/network-firewall/pricing/), [VPC](https://aws.amazon.com/vpc/pricing/) and [Transit Gateway](https://aws.amazon.com/transit-gateway/pricing/) pricing pages before applying.

## Limitations

- DNS queries to the VPC resolver do not cross the firewall. Use Route 53 Resolver DNS Firewall for that.
- TLS is filtered by the server name (SNI). Payloads are not decrypted.
- One region. The inspection VPC CIDR must be a `/16`.
- The loss of an Availability Zone was not tested.
