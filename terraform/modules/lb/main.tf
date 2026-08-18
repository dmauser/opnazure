# Port of bicep/modules/vnet/lb.bicep
#
# Design note vs. Bicep:
#   The Bicep lb.bicep resource accepts arrays of frontendIPConfigurations,
#   backendAddressPools, loadBalancingRules, probes, outboundRules and
#   inboundNatRules as one big nested `properties {}` object.
#
#   AzureRM 4.x splits every one of these into its own top-level resource so
#   they can be replaced independently and their inter-resource ordering is
#   captured by Terraform's implicit graph:
#
#     azurerm_lb                    <- frontends live inline
#       |-- azurerm_lb_backend_address_pool  (uses lb.id)
#       |-- azurerm_lb_probe                 (uses lb.id)
#       |-- azurerm_lb_rule                  (uses lb.id + probe.id + pool.id)
#       |-- azurerm_lb_nat_rule              (uses lb.id)
#       `-- azurerm_lb_outbound_rule         (uses lb.id + pool.id)
#
#   No explicit depends_on is needed anywhere here — the id references form
#   the graph.

locals {
  # Only the first frontend is referenced by rules/NAT/outbound in the
  # opnazure design, so we expose its name as a stable local.
  primary_frontend_name = length(var.frontend_ip_configurations) > 0 ? var.frontend_ip_configurations[0].name : ""
}

resource "azurerm_lb" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = var.sku      # Standard, to match Bicep hardcode.
  sku_tier            = var.sku_tier # Regional, to match Bicep hardcode.
  tags                = var.tags

  dynamic "frontend_ip_configuration" {
    for_each = var.frontend_ip_configurations
    content {
      name                          = frontend_ip_configuration.value.name
      public_ip_address_id          = frontend_ip_configuration.value.public_ip_address_id
      subnet_id                     = frontend_ip_configuration.value.subnet_id
      private_ip_address            = frontend_ip_configuration.value.private_ip_address
      private_ip_address_allocation = frontend_ip_configuration.value.private_ip_address_allocation
      private_ip_address_version    = frontend_ip_configuration.value.private_ip_address_version
    }
  }
}

resource "azurerm_lb_backend_address_pool" "this" {
  for_each = { for p in var.backend_address_pools : p.name => p }

  name            = each.value.name
  loadbalancer_id = azurerm_lb.this.id
}

resource "azurerm_lb_probe" "this" {
  for_each = { for p in var.probes : p.name => p }

  name                = each.value.name
  loadbalancer_id     = azurerm_lb.this.id
  protocol            = each.value.protocol
  port                = each.value.port
  interval_in_seconds = each.value.interval_in_seconds
  number_of_probes    = each.value.number_of_probes
  request_path        = each.value.request_path
}

resource "azurerm_lb_rule" "this" {
  for_each = { for r in var.load_balancing_rules : r.name => r }

  name                           = each.value.name
  loadbalancer_id                = azurerm_lb.this.id
  frontend_ip_configuration_name = each.value.frontend_ip_configuration_name
  protocol                       = each.value.protocol
  frontend_port                  = each.value.frontend_port
  backend_port                   = each.value.backend_port
  disable_outbound_snat          = each.value.disable_outbound_snat
  floating_ip_enabled            = each.value.enable_floating_ip
  idle_timeout_in_minutes        = each.value.idle_timeout_in_minutes
  load_distribution              = each.value.load_distribution

  backend_address_pool_ids = [
    azurerm_lb_backend_address_pool.this[each.value.backend_address_pool_name].id
  ]
  probe_id = azurerm_lb_probe.this[each.value.probe_name].id
}

resource "azurerm_lb_nat_rule" "this" {
  for_each = { for r in var.inbound_nat_rules : r.name => r }

  name                           = each.value.name
  resource_group_name            = var.resource_group_name
  loadbalancer_id                = azurerm_lb.this.id
  frontend_ip_configuration_name = each.value.frontend_ip_configuration_name
  protocol                       = each.value.protocol
  frontend_port                  = each.value.frontend_port
  backend_port                   = each.value.backend_port
}

resource "azurerm_lb_outbound_rule" "this" {
  for_each = { for r in var.outbound_rules : r.name => r }

  name                     = each.value.name
  loadbalancer_id          = azurerm_lb.this.id
  protocol                 = each.value.protocol
  backend_address_pool_id  = azurerm_lb_backend_address_pool.this[each.value.backend_address_pool_name].id
  allocated_outbound_ports = each.value.allocated_outbound_ports
  idle_timeout_in_minutes  = each.value.idle_timeout_in_minutes
  tcp_reset_enabled        = each.value.enable_tcp_reset

  frontend_ip_configuration {
    name = each.value.frontend_ip_configuration_name
  }
}
