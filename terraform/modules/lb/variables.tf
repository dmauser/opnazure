variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "sku" {
  type    = string
  default = "Standard"

  validation {
    condition     = contains(["Basic", "Standard", "Gateway"], var.sku)
    error_message = "sku must be Basic, Standard or Gateway."
  }
}

variable "sku_tier" {
  type    = string
  default = "Regional"

  validation {
    condition     = contains(["Regional", "Global"], var.sku_tier)
    error_message = "sku_tier must be Regional or Global."
  }
}

variable "frontend_ip_configurations" {
  description = "Bicep: frontendIPConfigurations[*].properties, flattened."
  type = list(object({
    name                          = string
    public_ip_address_id          = optional(string)
    subnet_id                     = optional(string)
    private_ip_address            = optional(string)
    private_ip_address_allocation = optional(string)
    private_ip_address_version    = optional(string)
  }))
  default = []
}

variable "backend_address_pools" {
  description = "Bicep: backendAddressPools."
  type = list(object({
    name = string
  }))
  default = []
}

variable "probes" {
  description = "Bicep: probe[*].properties (renamed to probes for AzureRM convention)."
  type = list(object({
    name                = string
    protocol            = string
    port                = number
    interval_in_seconds = optional(number, 5)
    number_of_probes    = optional(number, 2)
    request_path        = optional(string)
  }))
  default = []
}

variable "load_balancing_rules" {
  description = "Bicep: loadBalancingRules[*].properties, plus name."
  type = list(object({
    name                           = string
    protocol                       = string
    frontend_port                  = number
    backend_port                   = number
    frontend_ip_configuration_name = string
    backend_address_pool_name      = string
    probe_name                     = string
    disable_outbound_snat          = optional(bool, false)
    enable_floating_ip             = optional(bool, false)
    idle_timeout_in_minutes        = optional(number, 4)
    load_distribution              = optional(string, "Default")
  }))
  default = []
}

variable "inbound_nat_rules" {
  description = "Bicep: inboundNatRules[*].properties, plus name."
  type = list(object({
    name                           = string
    protocol                       = string
    frontend_port                  = number
    backend_port                   = number
    frontend_ip_configuration_name = string
  }))
  default = []
}

variable "outbound_rules" {
  description = "Bicep: outboundRules[*].properties, plus name."
  type = list(object({
    name                           = string
    protocol                       = string
    backend_address_pool_name      = string
    frontend_ip_configuration_name = string
    allocated_outbound_ports       = optional(number, 1024)
    idle_timeout_in_minutes        = optional(number, 4)
    enable_tcp_reset               = optional(bool, false)
  }))
  default = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
