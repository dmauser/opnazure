variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "address_space" {
  type = list(string)

  validation {
    condition     = length(var.address_space) > 0
    error_message = "address_space must contain at least one CIDR."
  }
}

variable "subnets" {
  description = "Subnets to create. Flattened equivalent of the Bicep subnets[*].properties.addressPrefix."
  type = list(object({
    name           = string
    address_prefix = string
  }))
  default = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
