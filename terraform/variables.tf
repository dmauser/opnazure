# -----------------------------------------------------------------------------
# Root variables — 1:1 with bicep/main.bicep parameters.
# Bicep @allowed(...) decorators become `validation { condition = contains([...]) }`.
# Bicep @secure() becomes `sensitive = true`.
# -----------------------------------------------------------------------------

variable "resource_group_name" {
  description = "Name of the resource group to create/use. In the Bicep template the RG was expected to exist; here we create it."
  type        = string
  default     = "rg-opnazure"

  validation {
    condition     = length(var.resource_group_name) > 0 && length(var.resource_group_name) <= 90
    error_message = "resource_group_name must be 1-90 characters."
  }
}

variable "location" {
  description = "Azure region. In Bicep this defaulted to resourceGroup().location."
  type        = string
  default     = "eastus"
}

variable "tags" {
  description = "Tags applied to every resource this module creates."
  type        = map(string)
  default     = {}
}

# --- Scenario switch --------------------------------------------------------

variable "scenario" {
  description = "Deployment scenario. Mirrors Bicep param `scenarioOption`."
  type        = string
  default     = "TwoNics"

  validation {
    condition     = contains(["Active-Active", "TwoNics"], var.scenario)
    error_message = "scenario must be one of: Active-Active, TwoNics (matches Bicep @allowed)."
  }
}

# --- VM sizing / naming -----------------------------------------------------

variable "virtual_machine_size" {
  description = "VM size for the OPNsense VMs. Must support 2 NICs. Mirrors Bicep `virtualMachineSize`."
  type        = string
  default     = "Standard_B2s"

  validation {
    condition     = can(regex("^Standard_", var.virtual_machine_size))
    error_message = "virtual_machine_size must be a Standard_* SKU."
  }
}

variable "virtual_machine_name" {
  description = "OPNsense NVA machine name. Mirrors Bicep `virtualMachineName`."
  type        = string

  validation {
    condition     = length(var.virtual_machine_name) >= 1 && length(var.virtual_machine_name) <= 60
    error_message = "virtual_machine_name must be 1-60 characters (Azure VM naming rules)."
  }
}

# --- Networking -------------------------------------------------------------

variable "virtual_network_name" {
  description = "Virtual network name. Required for both new and existing VNets."
  type        = string
  default     = "OPN-VNET"
}

variable "existing_virtual_network" {
  description = "'new' to create a VNet, 'existing' to reuse one. Mirrors Bicep param of the same intent."
  type        = string
  default     = "new"

  validation {
    condition     = contains(["new", "existing"], var.existing_virtual_network)
    error_message = "existing_virtual_network must be 'new' or 'existing'."
  }
}

variable "vnet_address_space" {
  description = "Virtual network address space. Only used when creating a new VNet."
  type        = list(string)
  default     = ["10.0.0.0/16"]

  validation {
    condition     = length(var.vnet_address_space) > 0
    error_message = "vnet_address_space must contain at least one CIDR."
  }
  validation {
    condition     = alltrue([for c in var.vnet_address_space : can(cidrnetmask(c))])
    error_message = "Each vnet_address_space entry must be a valid CIDR."
  }
}

variable "untrusted_subnet_cidr" {
  description = "Untrusted-Subnet address space (WAN side). Only used when creating a new VNet."
  type        = string
  default     = "10.0.0.0/24"

  validation {
    condition     = can(cidrnetmask(var.untrusted_subnet_cidr))
    error_message = "untrusted_subnet_cidr must be a valid CIDR."
  }
}

variable "trusted_subnet_cidr" {
  description = "Trusted-Subnet address space (LAN side). Only used when creating a new VNet."
  type        = string
  default     = "10.0.1.0/24"

  validation {
    condition     = can(cidrnetmask(var.trusted_subnet_cidr))
    error_message = "trusted_subnet_cidr must be a valid CIDR."
  }
}

variable "existing_untrusted_subnet_name" {
  description = "Existing Untrusted subnet name. Only required when existing_virtual_network = 'existing'."
  type        = string
  default     = ""
}

variable "existing_trusted_subnet_name" {
  description = "Existing Trusted subnet name. Only required when existing_virtual_network = 'existing'."
  type        = string
  default     = ""
}

variable "existing_vnet_resource_group_name" {
  description = "Resource group containing the existing VNet. Defaults to var.resource_group_name."
  type        = string
  default     = ""
}

# --- Public IP --------------------------------------------------------------

variable "public_ip_address_sku" {
  description = "Public IP SKU. Standard is required for HA LB scenarios."
  type        = string
  default     = "Standard"

  validation {
    condition     = contains(["Basic", "Standard"], var.public_ip_address_sku)
    error_message = "public_ip_address_sku must be Basic or Standard (matches Bicep @allowed)."
  }
}

# --- OPNsense bootstrap scripts --------------------------------------------

variable "opn_script_uri" {
  description = "Base URI for the custom OPN scripts + config."
  type        = string
  default     = "https://raw.githubusercontent.com/dmauser/opnazure/master/scripts/"

  validation {
    condition     = can(regex("^https?://", var.opn_script_uri))
    error_message = "opn_script_uri must start with http:// or https://."
  }
}

variable "shell_script_name" {
  description = "Shell script to execute on the OPNsense VM."
  type        = string
  default     = "configureopnsense.sh"
}

variable "opn_version" {
  description = "OPNsense version to install."
  type        = string
  default     = "26.1"
}

variable "walinux_version" {
  description = "Azure Linux Agent (WALinuxAgent) version to install on the FreeBSD VM."
  type        = string
  default     = "2.15.0.1"
}

# --- Optional Windows management VM (not implemented in this module set) ----

variable "deploy_windows" {
  description = "Deploy a Windows 11 management VM in the trusted subnet. Not implemented in this Terraform port — kept for parameter parity with the Bicep template."
  type        = bool
  default     = false

  validation {
    condition     = var.deploy_windows == false
    error_message = "deploy_windows = true is not implemented in this Terraform port yet. Set to false or add the windows-vm module."
  }
}
