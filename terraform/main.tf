# -----------------------------------------------------------------------------
# Root — port of bicep/main.bicep.
#
# Scenario switch mirrors Bicep's `scenarioOption` param:
#   * TwoNics         -> 1 OPNsense VM, single public IP directly on the WAN NIC.
#   * Active-Active   -> 2 OPNsense VMs behind an External and Internal Standard LB.
#
# Dependency wiring vs. Bicep:
#   Every cross-module reference below (e.g. module.vnet.subnets, module.elb...)
#   creates an implicit edge in Terraform's graph. That means we DO NOT need
#   the `dependsOn: [...]` blocks the Bicep template used for `vnet`, `elb`,
#   `ilb`, etc. — the resource ID references do the ordering for us.
#
#   The only places we still need an explicit `depends_on` are the FreeBSD
#   marketplace agreement (nothing else in the graph references it, but the VM
#   deploy will fail without it) and the Primary OPNsense VM (which must be
#   created AFTER the Secondary in Active-Active because it consumes the
#   Secondary's trusted NIC IP in its bootstrap script).
# -----------------------------------------------------------------------------

locals {
  is_active_active             = var.scenario == "Active-Active"
  is_two_nics                  = var.scenario == "TwoNics"
  use_existing_virtual_network = var.existing_virtual_network == "existing"

  vm_primary_name   = "${var.virtual_machine_name}-Primary"
  vm_secondary_name = "${var.virtual_machine_name}-Secondary"
  vm_twonics_name   = var.virtual_machine_name

  # Names lifted verbatim from bicep/main.bicep so the resulting Azure
  # resources have the same friendly names as the Bicep deploy.
  untrusted_subnet_name = "Untrusted-Subnet"
  trusted_subnet_name   = "Trusted-Subnet"
  public_ip_name        = "${var.virtual_machine_name}-PublicIP"
  nsg_name              = "${var.virtual_machine_name}-NSG"

  external_lb_name          = "External-LoadBalance"
  external_lb_frontend_name = "FW"
  external_lb_backend_name  = "OPNSense"
  external_lb_probe_name    = "HTTPs"
  external_lb_rule_name     = "RDP"
  external_lb_out_rule_name = "OutBound-OPNSense"
  external_lb_nat_primary   = "primary-nva-mgmt"
  external_lb_nat_secondary = "scondary-nva-mgmt"

  internal_lb_name          = "Internal-LoadBalance"
  internal_lb_frontend_name = "FW"
  internal_lb_backend_name  = "OPNSense"
  internal_lb_probe_name    = "HTTPs"
  internal_lb_rule_name     = "Internal-HA-Port-Rule"

  # Subnets requested on the created VNet.
  new_vnet_subnets = [
    { name = local.untrusted_subnet_name, address_prefix = var.untrusted_subnet_cidr },
    { name = local.trusted_subnet_name, address_prefix = var.trusted_subnet_cidr },
  ]

  # Existing VNet path — data lookups happen below.
  existing_vnet_rg = var.existing_vnet_resource_group_name != "" ? var.existing_vnet_resource_group_name : var.resource_group_name

  # Resolved subnet IDs. In the "new VNet" path we use module.vnet outputs;
  # in the "existing VNet" path we use data sources.
  untrusted_subnet_id = local.use_existing_virtual_network ? data.azurerm_subnet.untrusted[0].id : module.vnet[0].subnets[local.untrusted_subnet_name].id
  trusted_subnet_id   = local.use_existing_virtual_network ? data.azurerm_subnet.trusted[0].id : module.vnet[0].subnets[local.trusted_subnet_name].id

  # And their CIDRs (needed to build the OPNsense bootstrap command).
  untrusted_subnet_prefix = local.use_existing_virtual_network ? data.azurerm_subnet.untrusted[0].address_prefixes[0] : module.vnet[0].subnets[local.untrusted_subnet_name].address_prefix
  trusted_subnet_prefix   = local.use_existing_virtual_network ? data.azurerm_subnet.trusted[0].address_prefixes[0] : module.vnet[0].subnets[local.trusted_subnet_name].address_prefix
}

# -----------------------------------------------------------------------------
# Resource Group (Bicep expected the RG to already exist; we create it here
# for a clean bootstrap. Set `import` if you already have one).
# -----------------------------------------------------------------------------
resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# -----------------------------------------------------------------------------
# Marketplace agreement for the FreeBSD image.
#
# EXPLICIT depends_on FLAG: no other resource in this configuration references
# this agreement, so Terraform has no implicit edge to sequence the VM after
# it. We add an explicit depends_on from the OPNsense VMs below.
# -----------------------------------------------------------------------------
resource "azurerm_marketplace_agreement" "freebsd" {
  publisher = "thefreebsdfoundation"
  offer     = "freebsd-14_1"
  plan      = "14_1-release-amd64-gen2-zfs"
}

# -----------------------------------------------------------------------------
# OPNsense install-time root password.
#
# Bicep used `guid(subscription().id, resourceGroup().id)` — deterministic and
# stateless. Terraform doesn't have a stateless equivalent, so we use a
# random_password stored in state (sensitive). This IS the temp bootstrap
# password only; configureopnsense.sh replaces it with the OPNsense default
# `opnsense` on first boot (see scripts/configureopnsense.sh).
# -----------------------------------------------------------------------------
resource "random_password" "opnsense" {
  length      = 32
  special     = true
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
  min_special = 2

  keepers = {
    # Regenerate only when the VM name changes (i.e. a new deployment).
    virtual_machine_name = var.virtual_machine_name
  }
}

# -----------------------------------------------------------------------------
# Networking — NSG + VNet (or data lookups for existing VNet).
# -----------------------------------------------------------------------------
module "nsg" {
  source = "./modules/nsg"

  name                = local.nsg_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags

  security_rules = [
    {
      name                       = "In-Any"
      priority                   = 4096
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
    },
    {
      name                       = "Out-Any"
      priority                   = 4096
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
    },
  ]
}

module "vnet" {
  source = "./modules/vnet"
  count  = local.use_existing_virtual_network ? 0 : 1

  name                = var.virtual_network_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = var.vnet_address_space
  subnets             = local.new_vnet_subnets
  tags                = var.tags
}

data "azurerm_virtual_network" "existing" {
  count               = local.use_existing_virtual_network ? 1 : 0
  name                = var.virtual_network_name
  resource_group_name = local.existing_vnet_rg
}

data "azurerm_subnet" "untrusted" {
  count                = local.use_existing_virtual_network ? 1 : 0
  name                 = var.existing_untrusted_subnet_name
  virtual_network_name = data.azurerm_virtual_network.existing[0].name
  resource_group_name  = local.existing_vnet_rg
}

data "azurerm_subnet" "trusted" {
  count                = local.use_existing_virtual_network ? 1 : 0
  name                 = var.existing_trusted_subnet_name
  virtual_network_name = data.azurerm_virtual_network.existing[0].name
  resource_group_name  = local.existing_vnet_rg
}

# -----------------------------------------------------------------------------
# Public IP for the OPNsense WAN side.
# -----------------------------------------------------------------------------
module "publicip" {
  source = "./modules/publicip"

  name                = local.public_ip_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = var.public_ip_address_sku
  sku_tier            = "Regional"
  allocation_method   = "Static"
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# External LB (Active-Active only).
# -----------------------------------------------------------------------------
module "elb" {
  source = "./modules/lb"
  count  = local.is_active_active ? 1 : 0

  name                = local.external_lb_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags

  frontend_ip_configurations = [
    {
      name                 = local.external_lb_frontend_name
      public_ip_address_id = module.publicip.id
    },
  ]

  backend_address_pools = [
    { name = local.external_lb_backend_name },
  ]

  probes = [
    {
      name     = local.external_lb_probe_name
      protocol = "Tcp"
      port     = 443
    },
  ]

  load_balancing_rules = [
    {
      name                           = local.external_lb_rule_name
      protocol                       = "Tcp"
      frontend_port                  = 3389
      backend_port                   = 3389
      frontend_ip_configuration_name = local.external_lb_frontend_name
      backend_address_pool_name      = local.external_lb_backend_name
      probe_name                     = local.external_lb_probe_name
      enable_floating_ip             = true
      disable_outbound_snat          = true
    },
  ]

  inbound_nat_rules = [
    {
      name                           = local.external_lb_nat_primary
      protocol                       = "Tcp"
      frontend_port                  = 50443
      backend_port                   = 443
      frontend_ip_configuration_name = local.external_lb_frontend_name
    },
    {
      name                           = local.external_lb_nat_secondary
      protocol                       = "Tcp"
      frontend_port                  = 50444
      backend_port                   = 443
      frontend_ip_configuration_name = local.external_lb_frontend_name
    },
  ]

  outbound_rules = [
    {
      name                           = local.external_lb_out_rule_name
      protocol                       = "All"
      backend_address_pool_name      = local.external_lb_backend_name
      frontend_ip_configuration_name = local.external_lb_frontend_name
      allocated_outbound_ports       = 0 # matches Bicep (0 = auto).
      idle_timeout_in_minutes        = 4
      enable_tcp_reset               = true
    },
  ]
}

# -----------------------------------------------------------------------------
# Internal LB (Active-Active only) — HA-ports rule on the trusted subnet.
# -----------------------------------------------------------------------------
module "ilb" {
  source = "./modules/lb"
  count  = local.is_active_active ? 1 : 0

  name                = local.internal_lb_name
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags

  frontend_ip_configurations = [
    {
      name                          = local.internal_lb_frontend_name
      subnet_id                     = local.trusted_subnet_id
      private_ip_address_allocation = "Dynamic"
      private_ip_address_version    = "IPv4"
    },
  ]

  backend_address_pools = [
    { name = local.internal_lb_backend_name },
  ]

  probes = [
    {
      name     = local.internal_lb_probe_name
      protocol = "Tcp"
      port     = 443
    },
  ]

  load_balancing_rules = [
    {
      name                           = local.internal_lb_rule_name
      protocol                       = "All" # HA ports.
      frontend_port                  = 0
      backend_port                   = 0
      frontend_ip_configuration_name = local.internal_lb_frontend_name
      backend_address_pool_name      = local.internal_lb_backend_name
      probe_name                     = local.internal_lb_probe_name
      disable_outbound_snat          = true
    },
  ]
}

# -----------------------------------------------------------------------------
# OPNsense VMs — scenario-conditional.
#
# TwoNics: single VM, WAN NIC gets the public IP directly, no LB bindings.
# Active-Active: Secondary is created first (its trusted NIC IP is a bootstrap
# input for the Primary), then Primary. Both attach to the ELB/ILB pools.
# -----------------------------------------------------------------------------

module "opnsense_twonics" {
  source = "./modules/opnsense-vm"
  count  = local.is_two_nics ? 1 : 0

  virtual_machine_name = local.vm_twonics_name
  virtual_machine_size = var.virtual_machine_size
  location             = var.location
  resource_group_name  = azurerm_resource_group.this.name

  admin_username = "azureuser"
  admin_password = random_password.opnsense.result

  multi_nic_support   = true
  untrusted_subnet_id = local.untrusted_subnet_id
  trusted_subnet_id   = local.trusted_subnet_id
  public_ip_id        = module.publicip.id
  nsg_id              = module.nsg.id

  opn_script_uri        = var.opn_script_uri
  shell_script_name     = var.shell_script_name
  opn_version           = var.opn_version
  walinux_version       = var.walinux_version
  opn_type              = "TwoNics"
  trusted_subnet_prefix = local.trusted_subnet_prefix
  windows_subnet_prefix = "" # Windows VM not ported.

  tags = var.tags

  # See EXPLICIT depends_on FLAG for marketplace agreement above.
  depends_on = [azurerm_marketplace_agreement.freebsd]
}

module "opnsense_secondary" {
  source = "./modules/opnsense-vm"
  count  = local.is_active_active ? 1 : 0

  virtual_machine_name = local.vm_secondary_name
  virtual_machine_size = var.virtual_machine_size
  location             = var.location
  resource_group_name  = azurerm_resource_group.this.name

  admin_username = "azureuser"
  admin_password = random_password.opnsense.result

  multi_nic_support   = true
  untrusted_subnet_id = local.untrusted_subnet_id
  trusted_subnet_id   = local.trusted_subnet_id
  nsg_id              = module.nsg.id

  external_lb_backend_address_pool_id = module.elb[0].backend_address_pool_ids[local.external_lb_backend_name]
  internal_lb_backend_address_pool_id = module.ilb[0].backend_address_pool_ids[local.internal_lb_backend_name]
  external_lb_inbound_nat_rule_id     = module.elb[0].inbound_nat_rule_ids[local.external_lb_nat_secondary]

  opn_script_uri        = var.opn_script_uri
  shell_script_name     = var.shell_script_name
  opn_version           = var.opn_version
  walinux_version       = var.walinux_version
  opn_type              = "Secondary"
  trusted_subnet_prefix = local.trusted_subnet_prefix
  public_ip_address     = module.publicip.ip_address

  tags = var.tags

  depends_on = [azurerm_marketplace_agreement.freebsd]
}

module "opnsense_primary" {
  source = "./modules/opnsense-vm"
  count  = local.is_active_active ? 1 : 0

  virtual_machine_name = local.vm_primary_name
  virtual_machine_size = var.virtual_machine_size
  location             = var.location
  resource_group_name  = azurerm_resource_group.this.name

  admin_username = "azureuser"
  admin_password = random_password.opnsense.result

  multi_nic_support   = true
  untrusted_subnet_id = local.untrusted_subnet_id
  trusted_subnet_id   = local.trusted_subnet_id
  nsg_id              = module.nsg.id

  external_lb_backend_address_pool_id = module.elb[0].backend_address_pool_ids[local.external_lb_backend_name]
  internal_lb_backend_address_pool_id = module.ilb[0].backend_address_pool_ids[local.internal_lb_backend_name]
  external_lb_inbound_nat_rule_id     = module.elb[0].inbound_nat_rule_ids[local.external_lb_nat_primary]

  opn_script_uri                     = var.opn_script_uri
  shell_script_name                  = var.shell_script_name
  opn_version                        = var.opn_version
  walinux_version                    = var.walinux_version
  opn_type                           = "Primary"
  trusted_subnet_prefix              = local.trusted_subnet_prefix
  public_ip_address                  = module.publicip.ip_address
  opn_sense_secondary_trusted_nic_ip = module.opnsense_secondary[0].trusted_nic_private_ip

  tags = var.tags

  # Secondary NIC IP is already an implicit input above, so no extra
  # depends_on is needed for that ordering — kept only for the marketplace
  # agreement.
  depends_on = [azurerm_marketplace_agreement.freebsd]
}
