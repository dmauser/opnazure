output "id" {
  description = "Public IP resource ID (Bicep: publicipId)."
  value       = azurerm_public_ip.this.id
}

output "ip_address" {
  description = "Assigned IP address. For Static Standard PIPs this is known at plan time; for Dynamic Basic PIPs only after apply."
  value       = azurerm_public_ip.this.ip_address
}
