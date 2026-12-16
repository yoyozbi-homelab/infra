# infra

Cloud infrastructure for my homelab. This repo is the **OpenTofu** layer
that creates VMs and puts NixOS on them for the first time. The NixOS
configuration itself lives in
[nix-config](https://github.com/yoyozbi-homelab/nix-config).

The two repos split the work:

- **infra (this repo):** cloud resources (VM, firewall, SSH host key) and the
  one-time install with
  [nixos-anywhere](https://github.com/nix-community/nixos-anywhere).
- **nix-config:** everything that runs on the host. After the install,
  updates ship from there through cachix-deploy, like every other server.
  OpenTofu never redeploys NixOS.

## Hosts

| Host | Provider | Network | Role |
|---|---|---|---|
| `cloudjumper` | [Infomaniak Public Cloud](https://www.infomaniak.com/en/hosting/public-cloud) (dc3-a, OpenStack) | **IPv6 only** (`ext-v6only1`) | Takes over the [Pangolin](https://github.com/fosrl/pangolin) reverse proxy / tunnel server from `tiny1` |

The name follows the *How to Train Your Dragon* theme: Cloudjumper is a
Stormcutter, and this host lives in the cloud.

## Design notes

- **IPv6-only on purpose.** Public IPv4 is billed on Infomaniak, while IPv6
  is free. IPv4 clients come in through `tiny1`, an existing OCI host that
  keeps its public IPv4 and forwards traffic over a WireGuard tunnel (DNAT,
  no SNAT, so client IPs survive for crowdsec). Design and cutover plan:
  [PLAN.md](PLAN.md).
- **IPv4 egress through public NAT64.** cloudjumper reaches IPv4-only sites
  such as GitHub through [nat64.net](https://nat64.net)'s DNS64 resolvers and
  NAT64 gateways (nix-config role `dns64`), not through tiny1. It is a free
  service with no availability promise, so Uptime Kuma checks it every minute.
  Only hostnames work, not IPv4 address literals.
- **sops-ready on first boot.** OpenTofu generates the SSH host key, so its
  age recipient can go into nix-config's `.sops.yaml` *before* NixOS is
  installed. nixos-anywhere then drops the key in place, and secrets decrypt
  on the very first boot.
- **Encrypted state.** The state holds that private key, so it uses OpenTofu's
  native state encryption and is never committed.
- **Install once, then hands off.** It uses the nixos-anywhere `install`
  module, triggered only by the instance ID, instead of `all-in-one`, which
  would also `nixos-rebuild` on every config change and fight cachix-deploy.

## Repository layout

| File | Contents |
|---|---|
| `versions.tf` | Provider pins and state/plan encryption |
| `providers.tf` | OpenStack provider (auth from `clouds.yaml`) |
| `variables.tf` | Inputs, see [Variables](#variables) |
| `network.tf` | Security group (the host's firewall) |
| `instance.tf` | Keypair and VM |
| `install.tf` | SSH host key and the nixos-anywhere install |
| `outputs.tf` | IPv6 address, SSH host public key |
| `scripts/extra-files.sh` | Files copied onto the new system (host key, cachix token) |
| `flake.nix` | Dev shell with OpenTofu, openstackclient, ssh-to-age, sops |
| `PLAN.md` | Migration plan: Pangolin moves to cloudjumper, tiny1 becomes the IPv4 relay |

The commands below expect nix-config checked out next to this repo, as
`../nix-config`.

## What it creates

| Resource | Notes |
|---|---|
| `tls_private_key.host_key` | The host's ed25519 SSH host key. It is also its **sops identity** (age recipient), so it must outlive the VM. |
| `openstack_compute_instance_v2.host` | Debian bootstrap image on `ext-v6only1`: public IPv6, no (billed) IPv4. |
| `openstack_networking_secgroup_v2.host` + rules | The firewall (the NixOS firewall is off): 22/tcp, 80/443 tcp, 443/udp, 51820 + 21820/udp, ICMPv6, and the relay port from tiny1. |
| `openstack_compute_keypair_v2.admin` | Your SSH key, so nixos-anywhere can log in to the bootstrap image. |
| `module.install` | Runs nixos-anywhere once per instance: kexec, then disko partitioning, then install, then reboot. |

The state contains the host's private key, so it is encrypted with OpenTofu
state encryption (`TF_VAR_state_passphrase`). Lose the passphrase and you
lose the state.

## One-time setup

### Tools

```sh
nix develop   # opentofu, openstackclient, ssh-to-age, sops, jq
```

### Infomaniak credentials

1. Download `clouds.yaml` (Infomaniak Manager, then Public Cloud, then user
   management, then download config) and put it at
   `~/.config/openstack/clouds.yaml`.
2. Move the password into `~/.config/openstack/secure.yaml` (`chmod 600`),
   under the same cloud key:
   ```yaml
   clouds:
     PCP-XXXXXXX-dc3-a:
       auth:
         password: '...'
   ```
3. Check that it works:
   `OS_CLOUD=PCP-XXXXXXX-dc3-a openstack token issue`.

### Variables

```sh
cp terraform.tfvars.example terraform.tfvars   # then edit
```

| Variable | Value |
|---|---|
| `os_cloud` | The exact key under `clouds:`, e.g. `PCP-XXXXXXX-dc3-a`. |
| `region` | `dc3-a`. It must match that clouds.yaml entry. |
| `hostname` | `cloudjumper`. It must match `hosts/cloudjumper/` in nix-config. |
| `flavor` | ≥ 2 GB RAM, e.g. `a2-ram4-disk50-perf1` (`openstack flavor list`). Avoid `disk0` flavors. |
| `image` | `Debian 13 trixie` (`openstack image list --public`). |
| `admin_ssh_public_key` | Your public key. Its private half must be in your ssh-agent. |
| `tiny1_ipv6` | tiny1's public IPv6. Comment it out if tiny1 has none yet. |
| `install_target_host` | `cloudjumper-install`, the SSH alias from step 3 below. |

Secrets are environment variables, never in tfvars:

```sh
export TF_VAR_state_passphrase=...     # ≥ 16 chars, keep it in Bitwarden
export TF_VAR_cachix_agent_token=...   # cachix-deploy agent token for cloudjumper
tofu init
```

## Deploying the VM

The install needs the host's age key in nix-config **before** NixOS boots, so
that sops-nix can decrypt its secrets on first boot. That is why the deploy
runs in two applies.

### 1. Create the host key and the VM

```sh
tofu apply -exclude=module.install
```

This applies everything except the NixOS install: the host key, the security
group and its rules, the keypair and the VM. The VM boots plain Debian.
OpenTofu prints a warning about `-exclude`; that is expected. Check with
`openstack security group rule list cloudjumper`: it should show 22/tcp, among
others.

Don't use `-target=openstack_compute_instance_v2.host` here. Once the VM
exists, a targeted apply plans the missing security group rules and then
silently skips them ("0 added").

### 2. Register the host in sops (nix-config)

```sh
tofu output -raw ssh_host_public_key | ssh-to-age    # → age1...
```

In `../nix-config/.sops.yaml`, set the `&cloudjumper` key to that value. The
creation rule for `hosts/cloudjumper/cloudjumper-sec.yml` already references
it. Then re-encrypt and stage the files:

```sh
cd ../nix-config
sops updatekeys hosts/cloudjumper/cloudjumper-sec.yml
git add .sops.yaml hosts/cloudjumper     # the flake can't see untracked files
cd -
```

If `cloudjumper-sec.yml` doesn't exist yet, create it with
`sops hosts/cloudjumper/cloudjumper-sec.yml`.

### 3. Reach the VM through tiny1

Your laptop has no IPv6, so SSH jumps through tiny1, which has both IPv4 and
IPv6. Get the VM's address:

```sh
tofu output -raw ipv6
```

Then set up the alias in `~/.ssh/config`:

```
Host cloudjumper-install
  HostName <that IPv6>
  ProxyJump nix@140.238.221.62
```

Check that it works with `ssh debian@cloudjumper-install true`. The alias also
keeps a bare IPv6 address out of nix's `ssh://` store URLs.

### 4. Install NixOS

```sh
tofu apply
```

nixos-anywhere then does the following:

- builds `../nix-config#cloudjumper` locally;
- kexecs the VM into the NixOS installer;
- partitions `/dev/vda` (`hosts/cloudjumper/disks.nix`);
- copies the closure over;
- drops in `/etc/ssh/ssh_host_ed25519_key` and `/etc/cachix-agent.token`
  (`scripts/extra-files.sh`);
- reboots.

### 5. Check

```sh
ssh-keygen -R <ipv6>                  # the host key changed to the pre-seeded one
ssh root@cloudjumper-install
systemctl status cachix-agent sops-install-secrets
networkctl status                     # DHCPv6 address on the uplink
```

Then fill in `[network]` in `hosts/cloudjumper/host.toml` with the address
and commit nix-config. From then on, deploys go through cachix-deploy.

## Day 2

- **Config changes:** commit to nix-config and let CI / cachix-deploy roll
  them out. `tofu apply` does **not** redeploy NixOS. The install only re-runs
  when the instance is replaced.
- **Reinstall from scratch:** `tofu apply -replace=openstack_compute_instance_v2.host`.
  The VM gets a new IPv6, so update `HostName` in `~/.ssh/config` and run the
  apply again if the install step fails to connect. The host key and age
  recipient stay the same.
- **Pause (stop paying for the VM):**
  ```sh
  tofu destroy -target=openstack_compute_instance_v2.host
  ```
  The security group and keypair cost nothing and stay. More importantly, so
  does the host key.

### Avoid a plain `tofu destroy`

It also deletes `tls_private_key.host_key`. The next apply then makes a new
key, which means a new age recipient. To recover:

1. Redo steps 1 to 3: update `.sops.yaml`, run `sops updatekeys`, and update
   the SSH alias with the new IPv6.
2. Then redo step 4.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Failed to request input for var.state_passphrase` (also on `tofu init`) | `TF_VAR_state_passphrase` isn't exported. |
| `Unable to find cloud …` / auth errors | `os_cloud` doesn't exactly match the key under `clouds:` (e.g. `-dc3-a`). |
| `network ext-v6only1 not found` | Wrong region: the network list is per region. |
| Install fails with `path '…/cloudjumper-sec.yml' does not exist` | The file is untracked: `git add` it in nix-config. |
| Install can't connect | The `HostName` in `~/.ssh/config` is stale (new VM, new IPv6), or tiny1 lacks IPv6 egress (OCI route `::/0` → IGW, security list egress `::/0`). |
| First boot: secrets don't decrypt | `.sops.yaml` still has an old `&cloudjumper` key, or `sops updatekeys` wasn't run before the install. |
| disko: `Problem opening /dev/vda` | Infomaniak disks are virtio-scsi (`/dev/sda`). nix-config uses `/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0-0-0-0`. Reboot the VM back into Debian before retrying: the retry logs in as `debian`, which the installer doesn't have. |
| Plan shows rules to add, apply says `0 added` | You used `-target` on the instance. Use `-exclude=module.install` (step 1). |
| No IPv4 egress on cloudjumper (GitHub etc.) | Expected until the tiny1 relay is set up (see PLAN.md). |
