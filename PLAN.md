# Plan: new Pangolin host on Infomaniak Public Cloud (IPv6-only) + tiny1 as IPv4 relay

Status: `cloudjumper` (Valka's Stormcutter, HTTYD) is provisioned and running NixOS since 2026-11-21. The tiny1 relay and the Pangolin cutover are still to do.

## Goal

- Provision an IPv6-only VM on Infomaniak Public Cloud (OpenStack) with OpenTofu.
- Install NixOS on it from `../nix-config` (`.#cloudjumper`) via nixos-anywhere, in the same `tofu apply`.
- Move the Pangolin stack (`docker/pangolin` role: pangolin, gerbil, traefik, crowdsec) from tiny1 to `cloudjumper`.
- Turn tiny1 into a small IPv4 front door: it keeps its public IPv4 (`140.238.221.62`) and forwards
  IPv4 traffic to `cloudjumper` through WireGuard. Client source IPs must be preserved, because
  crowdsec bans by source IP.

## Target topology

```
 IPv4 clients                                      IPv6 clients
      │  A *.yohanzbinden.ch → 140.238.221.62            │  AAAA → cloudjumper v6
      ▼                                                  │
 ┌──────────── tiny1 (OCI) ────────────┐                 │
 │ nftables DNAT (no SNAT)             │                 │
 │  tcp 80,443 / udp 443,51820,21820   │                 │
 │      → 10.200.0.2                   │                 │
 │ wg0 10.200.0.1/30  udp 51830        │                 │
 └───────────────▲─────────────────────┘                 │
                 │ WireGuard over IPv6                   │
 ┌───────────────┴──── cloudjumper (Infomaniak) ───────────▼──┐
 │ wg0 10.200.0.2/30, only for replies to relayed clients   │
 │ IPv4 egress: nat64.net (DNS64 + NAT64) over IPv6         │
 │ public IPv6 only                                          │
 │ docker/pangolin role (gerbil binds 80/443/51820/21820)    │
 └───────────────────────────────────────────────────────────┘
```

Why a routed WireGuard tunnel with DNAT and no SNAT, instead of a TCP proxy (HAProxy/nginx stream + PROXY protocol):

- It carries everything Pangolin needs, including UDP (gerbil's WireGuard 51820/21820, QUIC on 443/udp). A stream proxy would preserve client IPs for TCP only.
- `cloudjumper` sees real client IPv4 addresses, so crowdsec and traefik logs stay correct. It marks connections that arrive through the tunnel and routes their replies back into it, where tiny1's conntrack reverses the DNAT.
- `cloudjumper`'s own IPv4 egress does not use the tunnel, see [below](#ipv4-egress-nat64).
- tiny1 gets lighter: it stops running the 1 GB-starved Pangolin stack and only forwards packets.

### IPv4 egress (NAT64)

`cloudjumper` needs IPv4 egress because GitHub and ghcr.io have no IPv6. The original design masqueraded it through tiny1. Since 2026-12-16 ([nix-config#261](https://github.com/yoyozbi-homelab/nix-config/pull/261)) it uses nat64.net's public NAT64 gateways instead:

- Its only DNS servers are nat64.net's DNS64 resolvers. They answer for IPv4-only names with an address behind one of their gateways.
- Tayga on `cloudjumper` was not an option: it needs a public IPv4 to translate onto.
- nat64.net makes no availability promise, may keep logs, and sees all of the host's DNS lookups. If its resolvers are down, `cloudjumper` has no DNS.

The rest of this document predates the change. Where it mentions `defaultRoute`, tiny1's masquerade, or testing egress with `curl -4`, it describes the original design; test egress with `curl -6 -sI https://github.com` instead.

## Prerequisites and open questions (verify first)

1. **IPv6-only network: resolved.** Infomaniak's network setup guide documents `ext-v6only1`: attach the instance directly, and it gets a free public IPv6 and no IPv4. (`ext-net1` is dual stack and the IPv4 is billed. A router gateway on any external network also allocates a billed IP, so no routers.) The metadata service is IPv4-only, so `config_drive = true`. Still to check on the first boot: whether `ext-v6only1` hands out addresses via SLAAC or DHCPv6. NetworkManager handles both. Infomaniak's IPv6 resolvers are `2001:1600:0:aaaa::53:5` / `::53:6`.
2. **tiny1 needs IPv6.** It currently has none in `host.toml`. Enable IPv6 on the OCI VCN, subnet and VNIC (free on OCI). Add `::/0` to the route table and security list, plus an ingress rule for UDP 51830 from `cloudjumper`'s IPv6. Without this, tiny1 cannot reach an IPv6-only host at all. This could later move into this repo with the `oracle/oci` provider, but that is out of scope for v1.
3. **DNS:** where is `yohanzbinden.ch` hosted? If Cloudflare, the `AAAA` records can be managed here too (cloudflare provider). Otherwise they are a manual step at cutover.
4. **Flavor:** at least 2 GB RAM. The nixos-anywhere kexec installer needs about 1–1.5 GB, and Pangolin already outgrew tiny1's 1 GB. Check exact names with `openstack flavor list`.
5. **Boot firmware:** Infomaniak images most likely boot legacy BIOS. The current `boot-grub` role sets `device = "nodev"`, which is EFI-only. `cloudjumper` needs a disko layout with a 1M EF02 partition, so that disko sets `boot.loader.grub.devices`. Either do not use `boot-grub` on this host, or make that role's `device` a `mkDefault`.

## Repo layout (`infra/`)

```
infra/
  versions.tf        # terraform { required_version, required_providers, encryption {} }
  providers.tf       # openstack (auth via clouds.yaml / OS_CLOUD=infomaniak)
  variables.tf       # region, flavor, image, nix_config_path, tiny1_ipv6, admin ssh pubkeys
  network.tf         # IPv6 network/subnet/router (if option 1b), security group + rules
  instance.tf        # openstack_compute_keypair_v2 + openstack_compute_instance_v2 (Debian/Ubuntu image)
  install.tf         # tls_private_key host key + nixos-anywhere install module → .#cloudjumper
  outputs.tf         # ipv6 address, ssh host pubkey (→ ssh-to-age for .sops.yaml)
  scripts/extra-files.sh
  flake.nix          # devShell: opentofu, openstackclient, ssh-to-age, sops, jq
  .gitignore         # .terraform/, *.tfstate* (if local), clouds.yaml / secure.yaml
```

### Providers / versions

- OpenTofu ≥ 1.8. Native state encryption is the reason to use OpenTofu here: the state will hold an SSH host private key.
- `terraform-provider-openstack/openstack` ~> 3.x
- `hashicorp/tls`
- `github.com/nix-community/nixos-anywhere//terraform/all-in-one`, pinned to a release tag

### State

- State encryption with the `pbkdf2` key provider. Take the passphrase from an env var (`TF_VAR_state_passphrase`), sourced from Bitwarden, which is already used for rp.
- Backend: start with local state committed encrypted, or an Infomaniak Swift / S3-compatible bucket. Decide once the stack has more than one host.

### Network / security group (`network.tf`)

Ingress on `cloudjumper`, IPv6 only:

| Port | Proto | Source | Purpose |
|------|-------|--------|---------|
| 22 | tcp | admin IPv6 ranges (or `::/0` with key-only auth) | ssh, nixos-anywhere |
| 80, 443 | tcp | `::/0` | traefik |
| 443 | udp | `::/0` | HTTP/3 |
| 51820, 21820 | udp | `::/0` | gerbil / newt / olm WireGuard |
| 51830 | udp | tiny1 IPv6/128 | relay tunnel (only needed if tiny1 initiates; harmless otherwise) |

Hosts in nix-config run with `networking.firewall.enable = mkForce false`. The cloud security group is the firewall, the same as on OCI.

### Instance (`instance.tf`)

- Image: the stock Debian 12/13 or Ubuntu 24.04 image. It only has to boot far enough for nixos-anywhere to kexec.
- `config_drive = true`, plus a keypair with the admin key so nixos-anywhere can SSH in as root (or as `debian`/`ubuntu` with sudo; the module supports `install_user`).
- Root disk from the flavor, or a boot-from-volume of ~20–40 GB. Pangolin state is small; Docker images take most of the space.

### Install (`install.tf`)

This uses `//terraform/install?ref=1.13.0` with `flake = "../nix-config#cloudjumper"`, not `all-in-one`. `all-in-one` also wires in a `nixos-rebuild` step that redeploys on every closure change, and that would fight cachix-deploy. `install` only re-runs when `instance_id` changes, i.e. when the VM is replaced. After that, day-2 updates go through cachix-deploy, the same as every other server. `extra_files_script` pre-seeds the SSH host key, so sops-nix decrypts on first boot, and `/etc/cachix-agent.token`.

The machine running `tofu` needs working IPv6 to reach the target. If it does not have IPv6, set `install_target_host` to an ssh_config alias with `ProxyJump` through tiny1, once tiny1 has IPv6. Using an alias also avoids any bare-IPv6 quoting issues in nix's `ssh://` store URIs.

### Secrets bootstrap (the sops chicken-and-egg)

1. `tofu apply -target=tls_private_key.host_key` generates the ed25519 host key.
2. `tofu output -raw ssh_host_public_key | ssh-to-age` prints the age recipient.
3. In nix-config: add the key to `.sops.yaml`, create `hosts/cloudjumper/cloudjumper-sec.yml`, then `sops updatekeys`.
4. Run the full `tofu apply`. `extra-files.sh` writes `etc/ssh/ssh_host_ed25519_key{,.pub}` and `etc/cachix-agent.token`, so the first boot already decrypts secrets.

## Changes in `../nix-config`

### New host `hosts/cloudjumper/`

- `host.toml`: roles `cachix`, `openssh`, `networkmanager`, `docker`, `docker/pangolin`, and the new `ipv4-via-relay`. Give `[network]` an `externalIp` set to the IPv6 address. Consider adding an `externalIpv6` option to `network-options.nix` rather than overloading `externalIp`, and use it for tiny1 too.
- `hardware.nix`: `qemu-guest` profile, virtio modules, grub with BIOS + EFI, zram, sops secrets (`pangolin-server-secret`, `crowdsec-bouncer-key`, `wg-relay-key`).
- `disks.nix`: disko layout on `/dev/vda` (EF02 + ESP + ext4 root).

### New role `nixos/roles/ipv4-relay/` (tiny1 side)

- `networking.wireguard.interfaces.wg-relay` (or systemd-networkd): `10.200.0.1/30`, listen 51830, one peer (`cloudjumper`) with `allowedIPs = [ "10.200.0.2/32" ]`.
- `boot.kernel.sysctl."net.ipv4.ip_forward" = 1`.
- An nftables table, or `networking.nat.forwardPorts`, though raw nftables is clearer:
  - prerouting: on the public interface (`ens3`/`enp0s3`), `tcp dport {80,443}` and `udp dport {443,51820,21820}` → `dnat to 10.200.0.2`
  - postrouting: `ip saddr 10.200.0.2 oifname <public> masquerade` (egress for `cloudjumper`)
  - no SNAT on the DNAT'd flows, which keeps client IPs.
- Parameterise ports and peer in `yoyozbi.ipv4Relay.*` options so it is reusable for a second IPv6-only host.

### New role `nixos/roles/ipv4-via-relay/` (`cloudjumper` side)

- WireGuard `10.200.0.2/30`, peer = tiny1 at `[<tiny1 v6>]:51830`, `allowedIPs = [ "0.0.0.0/0" ]`, `persistentKeepalive = 25`.
- IPv4 default route via the tunnel (`wg-quick`-style table, or just `allowedIPsAsRoutes`). MTU 1420.
- IPv4 DNS resolvers stay reachable through the tunnel. Optionally prefer IPv6 resolvers.

### Pangolin role tweaks (for IPv6 on `cloudjumper`)

- **Docker IPv6:** with the default userland-proxy, IPv6 clients reaching published ports appear as the bridge gateway. crowdsec would then see a single IP for all IPv6 traffic and could ban everyone at once. Enable `enable_ipv6` with a ULA subnet on the `pangolin` network, and turn on `ip6tables` (default on recent Docker) / `"userland-proxy": false` in `virtualisation.docker.daemon.settings`, so v6 is NAT'd in-kernel with the real source preserved.
- Add the ULA range to the crowdsec `clientTrustedIPs` list only if needed. Do not trust `fc00::/7` blindly.
- Resource limits: the `limits` values were tuned for tiny1's 1 GB at 70% steal. Revisit them on the bigger box, or at least relax `pangolin`'s 512m cap.

### tiny1

- `host.toml`: replace `docker`, `docker/pangolin` with `ipv4-relay`. Docker could be removed entirely, which frees most of the box.
- Remove the `pangolin-server-secret` / `crowdsec-bouncer-key` secrets from `tiny1-sec.yml` after migration. They move to `cloudjumper-sec.yml`.
- Add `wg-relay-key`.
- The zram, nix-daemon and cachix-agent throttling can probably stay as is.

## Cutover sequence

1. Prerequisites: tiny1 IPv6 on OCI, DNS TTLs on `pangolin.` and `*.yohanzbinden.ch` lowered to 300 s a day ahead.
2. `tofu apply` → `cloudjumper` running NixOS with `ipv4-via-relay` but *without* `docker/pangolin` yet. Add the `wg-relay` peer to tiny1 (both roles can coexist, since port 51830 does not clash). Verify that `cloudjumper` has IPv4 egress (`curl -4 https://github.com`) and that cachix-deploy works.
3. Downtime window:
   - stop `arion-pangolin` on tiny1
   - `rsync -aHAX /var/lib/pangolin/` tiny1 → `cloudjumper`. This includes the sqlite DB, `letsencrypt/acme.json`, the gerbil `key` (keeping it means newt sites and olm clients reconnect without re-pairing) and crowdsec state.
   - move the two sops secrets to `cloudjumper-sec.yml`, then deploy `cloudjumper` with `docker/pangolin`
   - deploy tiny1 with `ipv4-relay` instead of `docker/pangolin`. Gerbil no longer holds 80/443/51820/21820, so the DNAT can take them.
4. Add the `AAAA` records for `pangolin.` and `*.` pointing at `cloudjumper`. The A records stay on tiny1, unchanged.
5. Verify: an IPv4 client and an IPv6 client both reach a resource. traefik's access log shows real client IPs for both families. newt sites (rp, ocr1) and the tiny2 pangolin-client show connected. Uptime Kuma on tiny2 is green. Do an ACME renewal dry run.
6. Rollback: revert tiny1's role list, restore the rsync'd dir, remove the AAAA records.

## Follow-ups (not v1)

- Manage the OCI side (tiny1/tiny2/ocr1 VCN, IPv6, security lists) in this repo with the `oci` provider.
- Manage DNS in this repo.
- Update `nix-config/README.md` and `CLAUDE.md` (hosts table, install instructions for Infomaniak hosts).
- Add Uptime Kuma monitors for the relay (an IPv4-only check and an IPv6-only check against the same URL).
