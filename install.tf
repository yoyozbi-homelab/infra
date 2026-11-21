# SSH host key generated here, so its age recipient is known before the host
# exists: add it to nix-config's .sops.yaml, `sops updatekeys`, then install.
# First boot can then decrypt hosts/<hostname>/<hostname>-sec.yml.
resource "tls_private_key" "host_key" {
  algorithm = "ED25519"
}

locals {
  install_target = coalesce(var.install_target_host, openstack_compute_instance_v2.host.access_ip_v6)
}

# Only the `install` submodule, not `all-in-one`: all-in-one also runs
# nixos-rebuild on every closure change, which would fight cachix-deploy.
# This runs once per instance (trigger: instance_id); updates afterwards go
# through cachix-deploy like every other server.
module "install" {
  source = "github.com/nix-community/nixos-anywhere//terraform/install?ref=1.13.0"

  flake       = "${var.nix_config}#${var.hostname}"
  target_host = local.install_target
  target_user = var.image_user
  instance_id = openstack_compute_instance_v2.host.id

  extra_files_script = "${path.module}/scripts/extra-files.sh"
  extra_environment = {
    HOST_KEY_PRIVATE   = tls_private_key.host_key.private_key_openssh
    HOST_KEY_PUBLIC    = tls_private_key.host_key.public_key_openssh
    CACHIX_AGENT_TOKEN = var.cachix_agent_token
  }
}
