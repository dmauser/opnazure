output "id" {
  description = "Load Balancer resource ID."
  value       = azurerm_lb.this.id
}

output "backend_address_pool_ids" {
  description = "Map of backend pool name -> id. Bicep: backendAddressPools[*].id."
  value       = { for k, p in azurerm_lb_backend_address_pool.this : k => p.id }
}

output "inbound_nat_rule_ids" {
  description = "Map of NAT rule name -> id. Bicep: inboundNatRules[*].id."
  value       = { for k, r in azurerm_lb_nat_rule.this : k => r.id }
}

output "frontend_private_ip_address" {
  description = "Private IP of the first frontend, if any. Bicep: frontendIP.privateIPAddress."
  value       = length(azurerm_lb.this.frontend_ip_configuration) > 0 ? azurerm_lb.this.private_ip_address : null
}

output "frontend_ip_configuration_id" {
  description = "ID of the first frontend IP configuration."
  value       = length(azurerm_lb.this.frontend_ip_configuration) > 0 ? tolist(azurerm_lb.this.frontend_ip_configuration)[0].id : null
}
