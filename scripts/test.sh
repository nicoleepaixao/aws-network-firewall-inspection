#!/usr/bin/env bash
# Tests the firewall policy from inside the spokes. Run after:
#   terraform -chdir=examples/two-spokes apply -var create_test_instances=true
# Needs AWS_PROFILE (or credentials) for the account where the example was applied.
set -euo pipefail

dir="$(dirname "$0")/../examples/two-spokes"
region=us-east-1
out() { terraform -chdir="$dir" output -json "$1"; }
app=$(out test_instances | jq -r .app.id)
data_ip=$(out test_instances | jq -r .data.private_ip)
nat_ips=$(out nat_public_ips | jq -r 'join("|")')
fail=0

# check <name> <pass|block> <command run on the app instance>
check() {
  local name=$1 expected=$2 cmd=$3 id status result
  id=$(aws ssm send-command --region "$region" --instance-ids "$app" \
    --document-name AWS-RunShellScript \
    --parameters "$(jq -cn --arg c "$cmd" '{commands:[$c]}')" \
    --query Command.CommandId --output text)
  status=Pending
  while [[ $status == Pending || $status == InProgress || $status == Delayed ]]; do
    sleep 3
    status=$(aws ssm get-command-invocation --region "$region" --command-id "$id" \
      --instance-id "$app" --query Status --output text 2>/dev/null || echo Pending)
  done
  [[ $status == Success ]] && result=pass || result=block
  if [[ $result == "$expected" ]]; then
    echo "OK    $name ($result)"
  else
    echo "FAIL  $name (expected $expected, got $result)"
    fail=1
  fi
}

curl="curl -sS -o /dev/null -m 10"
check "HTTPS to an allowed domain"          pass  "$curl https://api.github.com"
check "HTTP to an allowed domain"           pass  "$curl http://github.com"
check "internet traffic leaves through NAT" pass  "curl -sS -m 10 https://checkip.amazonaws.com | grep -Eq '^($nat_ips)\$'"
check "HTTPS to a domain not in the list"   block "$curl https://example.com"
check "HTTP to a domain not in the list"    block "$curl http://example.com"
check "DNS over TCP to the internet"        block "dig +tcp +time=5 +tries=1 @1.1.1.1 aws.amazon.com +short | grep -Eq '^[0-9]'"
check "DNS over UDP to a public resolver"   block "dig +time=5 +tries=1 @1.1.1.1 aws.amazon.com +short | grep -Eq '^[0-9]'"
check "ping to the internet"                block "ping -c 3 -W 3 1.1.1.1"
check "SSH to the internet"                block "timeout 8 bash -c 'exec 3<>/dev/tcp/github.com/22; head -c 3 <&3' | grep -q SSH"
check "SSH over port 443"                   block "timeout 8 bash -c 'exec 3<>/dev/tcp/ssh.github.com/443; head -c 3 <&3' | grep -q SSH"
check "spoke to spoke on TCP 443"           pass  "$curl http://$data_ip:443/"
check "spoke to spoke on TCP 22"            block "$curl http://$data_ip:22/"

exit $fail
