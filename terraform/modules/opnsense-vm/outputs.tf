output "vm_id" {
  value = azurerm_linux_virtual_machine.this.id
}

output "untrusted_nic_private_ip" {
  description = "Bicep: untrustedNicIP."
  value       = module.untrusted_nic.private_ip_address
}

output "trusted_nic_private_ip" {
  description = "Bicep: trustedNicIP (empty when multi_nic_support = false)."
  value       = var.multi_nic_support ? module.trusted_nic[0].private_ip_address : ""
}
