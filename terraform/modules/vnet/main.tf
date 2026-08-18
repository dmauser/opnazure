# Port of bicep/modules/vnet/vnet.bicep + bicep/modules/vnet/subnet.bicep
#
# Unlike the Bicep vnet module (which declares subnets inline), we split
# subnets into separate `azurerm_subnet` resources. This is the modern AzureRM
# 4.x recommendation and lets us:
#   * output subnet.address_prefixes[0] for the OPNsense bootstrap script,
#   * attach route tables via azurerm_subnet_route_table_association without
#     fighting an inline `subnet {}` block on the VNet.

resource "azurerm_virtual_network" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = var.address_space
  tags                = var.tags
}

resource "azurerm_subnet" "this" {
  for_each = { for s in var.subnets : s.name => s }

  name                 = each.value.name
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [each.value.address_prefix]
}
