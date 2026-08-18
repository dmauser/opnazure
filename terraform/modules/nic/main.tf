# Port of bicep/modules/vnet/nic.bicep
#
# Design note vs. Bicep:
#   Bicep put NSG, publicIP, LB backend pool, and LB NAT rule refs *inside*
#   the NIC's ipConfigurations. AzureRM splits these into separate
#   `azurerm_network_interface_*_association` resources so each association
#   has its own lifecycle and its own graph edge.
#
#   Every association uses `count = var.attach_* ? 1 : 0` where the boolean
#   is a static input, NOT derived from an ID string. That's required so
#   `terraform plan` can resolve `count` before knowing the referenced ID
#   (see the note in variables.tf).

resource "azurerm_network_interface" "this" {
  name                  = var.name
  location              = var.location
  resource_group_name   = var.resource_group_name
  ip_forwarding_enabled = var.enable_ip_forwarding
  tags                  = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = var.attach_public_ip ? var.public_ip_id : null
    primary                       = true
  }
}

resource "azurerm_network_interface_security_group_association" "this" {
  count = var.attach_nsg ? 1 : 0

  network_interface_id      = azurerm_network_interface.this.id
  network_security_group_id = var.nsg_id
}

resource "azurerm_network_interface_backend_address_pool_association" "this" {
  count = var.attach_lb_backend_pool ? 1 : 0

  network_interface_id    = azurerm_network_interface.this.id
  ip_configuration_name   = "ipconfig1"
  backend_address_pool_id = var.load_balancer_backend_address_pool_id
}

resource "azurerm_network_interface_nat_rule_association" "this" {
  count = var.attach_lb_nat_rule ? 1 : 0

  network_interface_id  = azurerm_network_interface.this.id
  ip_configuration_name = "ipconfig1"
  nat_rule_id           = var.load_balancer_inbound_nat_rule_id
}
