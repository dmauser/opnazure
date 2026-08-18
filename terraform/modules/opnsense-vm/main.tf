# Port of bicep/modules/VM/opnsense.bicep
#
# The Bicep module:
#   * creates 1 or 2 NICs (untrusted + optional trusted),
#   * creates the FreeBSD VM with a marketplace plan block,
#   * runs configureopnsense.sh via the CustomScriptForLinux extension.
#
# The command string passed to sh is 8 positional args and its shape MUST NOT
# change — scripts/configureopnsense.sh reads them by $1..$8.

locals {
  untrusted_nic_name = "${var.virtual_machine_name}-Untrusted-NIC"
  trusted_nic_name   = "${var.virtual_machine_name}-Trusted-NIC"

  # Static attach flags derived from opn_type. Kept static so the NIC
  # associations can resolve their `count` at plan time (see nic module).
  is_twonics       = var.opn_type == "TwoNics"
  is_primary       = var.opn_type == "Primary"
  is_secondary     = var.opn_type == "Secondary"
  is_active_active = local.is_primary || local.is_secondary

  # WAN NIC: public IP only in TwoNics (Active-Active uses LB).
  untrusted_attach_public_ip   = local.is_twonics
  untrusted_attach_lb_backend  = local.is_active_active
  untrusted_attach_lb_nat_rule = local.is_active_active

  # LAN NIC: LB backend pool only in Active-Active.
  trusted_attach_lb_backend = local.is_active_active

  # Rebuild the exact argument order used by the Bicep template's
  # commandToExecute string. See bicep/modules/VM/opnsense.bicep for the
  # original. Empty subnet-path/IP fields collapse to the literal '1.1.1.1/32'
  # / '' that the script already knows how to handle.
  trusted_subnet_prefix_arg = var.trusted_subnet_prefix != "" ? var.trusted_subnet_prefix : ""
  windows_subnet_prefix_arg = var.windows_subnet_prefix != "" ? var.windows_subnet_prefix : "1.1.1.1/32"
  public_ip_arg             = var.public_ip_address != "" ? var.public_ip_address : ""
  secondary_trusted_nic_arg = var.opn_sense_secondary_trusted_nic_ip != "" ? var.opn_sense_secondary_trusted_nic_ip : ""

  command_to_execute = join(" ", [
    "sh",
    var.shell_script_name,
    var.opn_script_uri,
    var.opn_version,
    var.walinux_version,
    var.opn_type,
    local.trusted_subnet_prefix_arg,
    local.windows_subnet_prefix_arg,
    local.public_ip_arg,
    local.secondary_trusted_nic_arg,
  ])
}

module "untrusted_nic" {
  source = "../nic"

  name                 = local.untrusted_nic_name
  location             = var.location
  resource_group_name  = var.resource_group_name
  subnet_id            = var.untrusted_subnet_id
  enable_ip_forwarding = true
  tags                 = var.tags

  attach_nsg = true
  nsg_id     = var.nsg_id

  attach_public_ip = local.untrusted_attach_public_ip
  public_ip_id     = var.public_ip_id

  attach_lb_backend_pool                = local.untrusted_attach_lb_backend
  load_balancer_backend_address_pool_id = var.external_lb_backend_address_pool_id

  attach_lb_nat_rule                = local.untrusted_attach_lb_nat_rule
  load_balancer_inbound_nat_rule_id = var.external_lb_inbound_nat_rule_id
}

module "trusted_nic" {
  source = "../nic"
  count  = var.multi_nic_support ? 1 : 0

  name                 = local.trusted_nic_name
  location             = var.location
  resource_group_name  = var.resource_group_name
  subnet_id            = var.trusted_subnet_id
  enable_ip_forwarding = true
  tags                 = var.tags

  attach_nsg = true
  nsg_id     = var.nsg_id

  attach_lb_backend_pool                = local.trusted_attach_lb_backend
  load_balancer_backend_address_pool_id = var.internal_lb_backend_address_pool_id
}

resource "azurerm_linux_virtual_machine" "this" {
  name                            = var.virtual_machine_name
  location                        = var.location
  resource_group_name             = var.resource_group_name
  size                            = var.virtual_machine_size
  admin_username                  = var.admin_username
  admin_password                  = var.admin_password
  disable_password_authentication = false
  tags                            = var.tags

  # First NIC is primary (Bicep marks properties.primary = true on untrusted).
  network_interface_ids = concat(
    [module.untrusted_nic.id],
    var.multi_nic_support ? [module.trusted_nic[0].id] : []
  )

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "thefreebsdfoundation"
    offer     = "freebsd-14_1"
    sku       = "14_1-release-amd64-gen2-zfs"
    version   = "latest"
  }

  # Marketplace plan block is REQUIRED for FreeBSD images. Bicep set the same
  # values under `plan:`.
  plan {
    name      = "14_1-release-amd64-gen2-zfs"
    publisher = "thefreebsdfoundation"
    product   = "freebsd-14_1"
  }
}

resource "azurerm_virtual_machine_extension" "custom_script" {
  name                       = "CustomScript"
  virtual_machine_id         = azurerm_linux_virtual_machine.this.id
  publisher                  = "Microsoft.OSTCExtensions"
  type                       = "CustomScriptForLinux"
  type_handler_version       = "1.5"
  auto_upgrade_minor_version = false

  settings = jsonencode({
    fileUris         = ["${var.opn_script_uri}${var.shell_script_name}"]
    commandToExecute = local.command_to_execute
  })
}
