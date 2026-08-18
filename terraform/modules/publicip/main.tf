# Port of bicep/modules/vnet/publicip.bicep

resource "azurerm_public_ip" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = var.sku
  sku_tier            = var.sku_tier
  allocation_method   = var.allocation_method
  tags                = var.tags
}
