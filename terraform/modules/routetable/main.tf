# Port of bicep/modules/vnet/routetable.bicep + routetableroutes.bicep.
# In the Bicep template the route table + routes are only used by the (not yet
# ported) Windows VM path. Kept here as a standalone module for future use.

resource "azurerm_route_table" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_route" "this" {
  for_each = { for r in var.routes : r.name => r }

  name                   = each.value.name
  resource_group_name    = var.resource_group_name
  route_table_name       = azurerm_route_table.this.name
  address_prefix         = each.value.address_prefix
  next_hop_type          = each.value.next_hop_type
  next_hop_in_ip_address = each.value.next_hop_type == "VirtualAppliance" ? each.value.next_hop_in_ip_address : null
}
