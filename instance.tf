data "openstack_images_image_v2" "bootstrap" {
  name        = var.image
  most_recent = true
}

resource "openstack_compute_keypair_v2" "admin" {
  name       = "${var.hostname}-admin"
  public_key = var.admin_ssh_public_key
}

resource "openstack_compute_instance_v2" "host" {
  name            = var.hostname
  flavor_name     = var.flavor
  image_id        = data.openstack_images_image_v2.bootstrap.id
  key_pair        = openstack_compute_keypair_v2.admin.name
  security_groups = [openstack_networking_secgroup_v2.host.name]

  # The metadata service is IPv4-only (169.254.169.254); on ext-v6only1
  # cloud-init needs the config drive to get the SSH key.
  config_drive = true

  network {
    uuid = data.openstack_networking_network_v2.public.id
  }

  # The rules reference the group, not the instance. This orders them before
  # the VM (and so before module.install, which needs port 22 open).
  # Don't rely on it with -target: when the instance has no changes, the apply
  # prunes it and its depends_on-only dependencies, even though the plan
  # listed them. README step 1 uses -exclude=module.install instead.
  depends_on = [
    openstack_networking_secgroup_rule_v2.public_v6,
    openstack_networking_secgroup_rule_v2.ssh,
    openstack_networking_secgroup_rule_v2.icmpv6,
    openstack_networking_secgroup_rule_v2.relay_wg,
  ]

  lifecycle {
    # A newer bootstrap image must not replace (and thus reinstall) the host.
    ignore_changes = [image_id, image_name]
  }
}
