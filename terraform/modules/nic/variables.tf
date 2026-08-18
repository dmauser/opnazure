variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "enable_ip_forwarding" {
  type    = bool
  default = false
}

# --- Public IP -------------------------------------------------------------
# NOTE: we deliberately use a static boolean flag rather than testing
# `var.public_ip_id != ""`. The value of public_ip_id typically comes from
# another resource's ID which is only known after apply, and Terraform can't
# resolve `count = ... != ""` in that case (see error "Invalid count
# argument"). Every gate here follows the same rule.

variable "attach_public_ip" {
  type    = bool
  default = false
}

variable "public_ip_id" {
  description = "Public IP resource ID. Only used when attach_public_ip = true."
  type        = string
  default     = null
}

# --- NSG association -------------------------------------------------------
variable "attach_nsg" {
  type    = bool
  default = false
}

variable "nsg_id" {
  description = "NSG resource ID. Only used when attach_nsg = true."
  type        = string
  default     = null
}

# --- LB backend pool association -------------------------------------------
variable "attach_lb_backend_pool" {
  type    = bool
  default = false
}

variable "load_balancer_backend_address_pool_id" {
  description = "LB backend pool ID. Only used when attach_lb_backend_pool = true."
  type        = string
  default     = null
}

# --- LB inbound NAT rule association ---------------------------------------
variable "attach_lb_nat_rule" {
  type    = bool
  default = false
}

variable "load_balancer_inbound_nat_rule_id" {
  description = "LB inbound NAT rule ID. Only used when attach_lb_nat_rule = true."
  type        = string
  default     = null
}

variable "tags" {
  type    = map(string)
  default = {}
}
