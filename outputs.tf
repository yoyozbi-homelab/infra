output "ipv6" {
  description = "Public IPv6 of the host: AAAA records and tiny1's relay peer."
  value       = openstack_compute_instance_v2.host.access_ip_v6
}

output "ipv4" {
  description = "Should be empty on an IPv6-only network. If not, the host is paying for a public IPv4."
  value       = openstack_compute_instance_v2.host.access_ip_v4
}

output "ssh_host_public_key" {
  description = "Pipe into `ssh-to-age` for nix-config's .sops.yaml, and add to known_hosts."
  value       = tls_private_key.host_key.public_key_openssh
}
