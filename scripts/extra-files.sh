#!/usr/bin/env bash
# Run by nixos-anywhere in an empty directory; everything written here is
# copied to / on the installed system. Inputs come from extra_environment.
set -euo pipefail
umask 077

install -d -m 755 etc/ssh
printf '%s\n' "$HOST_KEY_PRIVATE" >etc/ssh/ssh_host_ed25519_key
printf '%s\n' "$HOST_KEY_PUBLIC" >etc/ssh/ssh_host_ed25519_key.pub
chmod 600 etc/ssh/ssh_host_ed25519_key
chmod 644 etc/ssh/ssh_host_ed25519_key.pub

# Format expected by services.cachix-agent (see nix-config README).
printf 'CACHIX_AGENT_TOKEN=%s\n' "$CACHIX_AGENT_TOKEN" >etc/cachix-agent.token
chmod 600 etc/cachix-agent.token
