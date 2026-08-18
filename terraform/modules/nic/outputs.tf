output "id" {
  description = "NIC resource ID (Bicep: nicId)."
  value       = azurerm_network_interface.this.id
}

output "name" {
  value = azurerm_network_interface.this.name
}

output "private_ip_address" {
  description = "First private IP of the NIC (Bicep: nicIP)."
  value       = azurerm_network_interface.this.private_ip_address
}

output "ip_configuration_name" {
  description = "The single ipconfig name we always create (Bicep uses ipconfig1)."
  value       = "ipconfig1"
}
