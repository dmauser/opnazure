output "id" {
  description = "VNet resource ID (Bicep: vnetId)."
  value       = azurerm_virtual_network.this.id
}

output "name" {
  description = "VNet name (Bicep: vnetName)."
  value       = azurerm_virtual_network.this.name
}

output "subnets" {
  description = "Map of subnet name -> { id, address_prefix } (Bicep: vnetSubnets)."
  value = {
    for k, s in azurerm_subnet.this : k => {
      id             = s.id
      address_prefix = s.address_prefixes[0]
    }
  }
}
