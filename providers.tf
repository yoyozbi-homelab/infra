# Credentials come from clouds.yaml (Infomaniak Manager → Public Cloud → user
# management → download config, or Horizon → API access). Put it at
# ~/.config/openstack/clouds.yaml; optionally move `password` into
# ~/.config/openstack/secure.yaml. Never commit either.
provider "openstack" {
  cloud  = var.os_cloud
  region = var.region
}
