variable "state_passphrase" {
  description = "Passphrase for OpenTofu state/plan encryption (>= 16 chars)."
  type        = string
  sensitive   = true
}

variable "os_cloud" {
  description = "Entry name in ~/.config/openstack/clouds.yaml (Infomaniak names it after the project, PCP-XXXXXXX)."
  type        = string
}

variable "region" {
  description = "Infomaniak Public Cloud region: dc3-a or dc4-a. Resources are per-region, there is no global view."
  type        = string
  default     = "dc3-a"
}

variable "hostname" {
  description = "NixOS host name; must match hosts/<hostname>/ in nix-config."
  type        = string
}

variable "nix_config" {
  description = "Flake reference of the nix-config repo (local path or github:...)."
  type        = string
  default     = "../nix-config"
}

variable "flavor" {
  description = "Instance flavor (aN-ramM-diskD-perf1). >= 2 GB RAM: the nixos-anywhere kexec installer needs ~1.5 GB. Avoid disk0 flavors: the disk is then only as big as the bootstrap image."
  type        = string
  default     = "a2-ram4-disk20-perf1"
}

variable "image" {
  description = "Bootstrap image name. Only needs to boot far enough for nixos-anywhere to kexec."
  type        = string
  default     = "Debian 12 bookworm"
}

variable "image_user" {
  description = "Default SSH user of the bootstrap image (passwordless sudo)."
  type        = string
  default     = "debian"
}

variable "network" {
  description = "External network. ext-v6only1 = public IPv6 only (free); ext-net1 = dual stack, the IPv4 is billed."
  type        = string
  default     = "ext-v6only1"
}

variable "admin_ssh_public_key" {
  description = "Public key injected into the bootstrap image for nixos-anywhere."
  type        = string
}

variable "ssh_admin_cidrs" {
  description = "IPv6 ranges allowed to reach port 22."
  type        = list(string)
  default     = ["::/0"]
}

variable "tiny1_ipv6" {
  description = "tiny1's public IPv6 (/128 implied), allowed on the relay WireGuard port."
  type        = string
  default     = null

  validation {
    condition     = var.tiny1_ipv6 == null || can(cidrhost("${var.tiny1_ipv6}/128", 0))
    error_message = "tiny1_ipv6 must be a bare IPv6 address (no prefix length), or unset."
  }
}

variable "relay_wg_port" {
  description = "UDP port of the tiny1 <-> host IPv4 relay tunnel."
  type        = number
  default     = 51830
}

variable "install_target_host" {
  description = "Override the address nixos-anywhere connects to (e.g. an ssh_config alias or DNS name). Defaults to the instance's IPv6."
  type        = string
  default     = null
}

variable "cachix_agent_token" {
  description = "cachix-deploy agent token, written to /etc/cachix-agent.token at install."
  type        = string
  sensitive   = true
}
