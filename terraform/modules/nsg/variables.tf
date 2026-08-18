variable "name" {
  description = "NSG name."
  type        = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "security_rules" {
  description = "Security rules. Flattened equivalent of the Bicep nsg.securityRules[*].properties."
  type = list(object({
    name                       = string
    priority                   = number
    direction                  = string
    access                     = string
    protocol                   = string
    source_port_range          = string
    destination_port_range     = string
    source_address_prefix      = string
    destination_address_prefix = string
  }))
  default = []

  validation {
    condition = alltrue([
      for r in var.security_rules : contains(["Inbound", "Outbound"], r.direction)
    ])
    error_message = "Each security rule direction must be Inbound or Outbound."
  }
  validation {
    condition = alltrue([
      for r in var.security_rules : contains(["Allow", "Deny"], r.access)
    ])
    error_message = "Each security rule access must be Allow or Deny."
  }
}
