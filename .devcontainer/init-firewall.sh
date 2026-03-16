#!/bin/bash
set -euo pipefail
IFS=$'\n\t'

# Preserve Docker DNS before flushing
DOCKER_DNS_RULES=$(iptables-save -t nat | grep "127\.0\.0\.11" || true)

# Flush everything
iptables -F && iptables -X
iptables -t nat -F && iptables -t nat -X
iptables -t mangle -F && iptables -t mangle -X
ipset destroy allowed-domains 2>/dev/null || true

# Restore Docker DNS
if [ -n "$DOCKER_DNS_RULES" ]; then
    iptables -t nat -N DOCKER_OUTPUT 2>/dev/null || true
    iptables -t nat -N DOCKER_POSTROUTING 2>/dev/null || true
    echo "$DOCKER_DNS_RULES" | xargs -L 1 iptables -t nat
fi

# Allow DNS, SSH, localhost
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A INPUT -p udp --sport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 22 -j ACCEPT
iptables -A INPUT -p tcp --sport 22 -m state --state ESTABLISHED -j ACCEPT
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# Create IP allowlist
ipset create allowed-domains hash:net

# GitHub IPs (for git pull/push)
gh_ranges=$(curl -s https://api.github.com/meta)
if [ -z "$gh_ranges" ]; then echo "ERROR: Failed to fetch GitHub IP ranges"; exit 1; fi
echo "$gh_ranges" | jq -r '(.web + .api + .git)[]' | aggregate -q | while read -r cidr; do
    ipset add allowed-domains "$cidr"
done

# Allowed domains — ALL HARDCODED
for domain in \
    "api.anthropic.com" \
    "registry.npmjs.org" \
    "sentry.io" \
    "statsig.anthropic.com" \
    "statsig.com" \
    "ntfy.sh"; do
    ips=$(dig +noall +answer A "$domain" | awk '$4 == "A" {print $5}')
    [ -z "$ips" ] && { echo "ERROR: Failed to resolve $domain"; exit 1; }
    while read -r ip; do
        ipset add allowed-domains "$ip"
    done <<< "$ips"
done

# Allow host network (for local dev server / tunnel)
HOST_IP=$(ip route | grep default | cut -d" " -f3)
HOST_NETWORK=$(echo "$HOST_IP" | sed "s/\.[0-9]*$/.0\/24/")
iptables -A INPUT -s "$HOST_NETWORK" -j ACCEPT
iptables -A OUTPUT -d "$HOST_NETWORK" -j ACCEPT

# Default deny
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m set --match-set allowed-domains dst -j ACCEPT
iptables -A OUTPUT -j REJECT --reject-with icmp-admin-prohibited

# Verify
echo "Verifying firewall..."
if curl --connect-timeout 5 https://example.com >/dev/null 2>&1; then
    echo "FAIL: example.com reachable (should be blocked)" && exit 1
fi
if ! curl --connect-timeout 5 https://api.github.com/zen >/dev/null 2>&1; then
    echo "FAIL: github unreachable (should be allowed)" && exit 1
fi
echo "Firewall OK"
