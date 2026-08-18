output "id" {
  description = "NSG resource ID (Bicep: nsgID)."
  value       = azurerm_network_security_group.this.id
}

output "name" {
  value = azurerm_network_security_group.this.name
}
