data "openstack_networking_network_v2" "public" {
  name = var.network
}

# Hosts in nix-config run with the NixOS firewall disabled; this security group
# is the firewall. Ingress is IPv6-only: IPv4 arrives through tiny1's
# WireGuard relay, which is not subject to these rules once decapsulated.
# New security groups come with allow-all egress rules for both families.
resource "openstack_networking_secgroup_v2" "host" {
  name        = var.hostname
  description = "${var.hostname}: pangolin edge"
}

locals {
  public_v6_rules = {
    http       = { proto = "tcp", port = 80 }
    https      = { proto = "tcp", port = 443 }
    http3      = { proto = "udp", port = 443 }
    gerbil_wg  = { proto = "udp", port = 51820 }
    gerbil_wg2 = { proto = "udp", port = 21820 }
  }
}

resource "openstack_networking_secgroup_rule_v2" "public_v6" {
  for_each = local.public_v6_rules

  security_group_id = openstack_networking_secgroup_v2.host.id
  direction         = "ingress"
  ethertype         = "IPv6"
  protocol          = each.value.proto
  port_range_min    = each.value.port
  port_range_max    = each.value.port
  remote_ip_prefix  = "::/0"
}

resource "openstack_networking_secgroup_rule_v2" "ssh" {
  for_each = toset(var.ssh_admin_cidrs)

  security_group_id = openstack_networking_secgroup_v2.host.id
  direction         = "ingress"
  ethertype         = "IPv6"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = each.value
}

resource "openstack_networking_secgroup_rule_v2" "icmpv6" {
  security_group_id = openstack_networking_secgroup_v2.host.id
  direction         = "ingress"
  ethertype         = "IPv6"
  protocol          = "ipv6-icmp"
  remote_ip_prefix  = "::/0"
}

# Only needed if tiny1 ever initiates the tunnel; the host keeps it alive
# outbound with persistentKeepalive, so replies pass as established traffic.
resource "openstack_networking_secgroup_rule_v2" "relay_wg" {
  count = var.tiny1_ipv6 == null ? 0 : 1

  security_group_id = openstack_networking_secgroup_v2.host.id
  direction         = "ingress"
  ethertype         = "IPv6"
  protocol          = "udp"
  port_range_min    = var.relay_wg_port
  port_range_max    = var.relay_wg_port
  remote_ip_prefix  = "${var.tiny1_ipv6}/128"
}
