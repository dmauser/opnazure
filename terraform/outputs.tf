output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "public_ip_address" {
  description = "OPNsense public IP address (WAN)."
  value       = module.publicip.ip_address
}

output "opnsense_bootstrap_password" {
  description = "Install-time root password for the OPNsense VM(s). Replaced by the OPNsense default ('opnsense') after configureopnsense.sh runs on first boot."
  value       = random_password.opnsense.result
  sensitive   = true
}

output "opnsense_web_ui_url" {
  description = "URL to reach the OPNsense web UI after deploy."
  value = local.is_active_active ? join("\n", [
    "Primary:   https://${module.publicip.ip_address}:50443",
    "Secondary: https://${module.publicip.ip_address}:50444",
  ]) : "https://${module.publicip.ip_address}"
}

output "primary_trusted_nic_ip" {
  description = "Trusted-NIC IP of the primary OPNsense VM. Use this as next-hop for UDRs on protected subnets in the TwoNics scenario. In Active-Active use the internal LB private IP instead."
  value = local.is_two_nics ? module.opnsense_twonics[0].trusted_nic_private_ip : (
    local.is_active_active ? module.opnsense_primary[0].trusted_nic_private_ip : ""
  )
}

output "internal_lb_frontend_ip" {
  description = "Private IP of the Internal LB frontend (Active-Active only). Use as next-hop for UDRs."
  value       = local.is_active_active ? module.ilb[0].frontend_private_ip_address : null
}
