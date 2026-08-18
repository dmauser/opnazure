variable "virtual_machine_name" {
  type = string
}

variable "virtual_machine_size" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "admin_username" {
  type = string
}

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "multi_nic_support" {
  type    = bool
  default = true
}

variable "untrusted_subnet_id" {
  type = string
}

variable "trusted_subnet_id" {
  type    = string
  default = ""
}

variable "public_ip_id" {
  description = "Public IP for the untrusted NIC. Set only in the TwoNics scenario."
  type        = string
  default     = ""
}

variable "nsg_id" {
  type    = string
  default = ""
}

# --- Load balancer bindings (Active-Active scenario) ------------------------

variable "external_lb_backend_address_pool_id" {
  type    = string
  default = ""
}

variable "internal_lb_backend_address_pool_id" {
  type    = string
  default = ""
}

variable "external_lb_inbound_nat_rule_id" {
  type    = string
  default = ""
}

# --- CustomScript bootstrap inputs -----------------------------------------

variable "opn_script_uri" {
  type = string
}

variable "shell_script_name" {
  type = string
}

variable "opn_version" {
  type = string
}

variable "walinux_version" {
  type = string
}

variable "opn_type" {
  description = "Primary | Secondary | TwoNics — read by configureopnsense.sh $4."
  type        = string

  validation {
    condition     = contains(["Primary", "Secondary", "TwoNics"], var.opn_type)
    error_message = "opn_type must be Primary, Secondary or TwoNics."
  }
}

variable "trusted_subnet_prefix" {
  description = "Trusted subnet CIDR, passed to configureopnsense.sh $5."
  type        = string
  default     = ""
}

variable "windows_subnet_prefix" {
  description = "Windows management subnet CIDR (or 1.1.1.1/32 if none), passed to $6."
  type        = string
  default     = ""
}

variable "public_ip_address" {
  description = "Public IP string passed to configureopnsense.sh $7. Only used in Active-Active."
  type        = string
  default     = ""
}

variable "opn_sense_secondary_trusted_nic_ip" {
  description = "Secondary OPNsense trusted NIC IP, passed to configureopnsense.sh $8."
  type        = string
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}
