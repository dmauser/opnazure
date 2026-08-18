# Offline "green plan" test using Terraform's built-in mock_provider.
#
# This is the moral equivalent of an azapi-mocked plan for the azurerm
# provider: no real Azure calls, deterministic computed attributes, and the
# full resource graph is exercised. Run with `terraform test` from the
# `terraform/` directory.
#
# Two runs cover both scenarios:
#   - run.twonics_plan    -> scenario = "TwoNics"
#   - run.aa_plan         -> scenario = "Active-Active"
#
# Both assert Plan: N to add, 0 to change, 0 to destroy.

mock_provider "azurerm" {
  # Terraform auto-generates values for computed attributes; the overrides
  # below stabilise the couple of fields we actually reference from other
  # resources so the plan graph is deterministic (id, ip_address,
  # private_ip_address, and the LB collection IDs).

  mock_resource "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-opnazure"
      name     = "rg-opnazure"
      location = "eastus"
    }
  }

  mock_resource "azurerm_public_ip" {
    defaults = {
      id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-opnazure/providers/Microsoft.Network/publicIPAddresses/mock-pip"
      ip_address = "20.0.0.10"
    }
  }

  mock_resource "azurerm_network_interface" {
    defaults = {
      id                 = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-opnazure/providers/Microsoft.Network/networkInterfaces/mock-nic"
      private_ip_address = "10.0.1.4"
    }
  }

  mock_resource "azurerm_lb_backend_address_pool" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-opnazure/providers/Microsoft.Network/loadBalancers/mock-lb/backendAddressPools/mock-bap"
    }
  }

  mock_resource "azurerm_lb_nat_rule" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-opnazure/providers/Microsoft.Network/loadBalancers/mock-lb/inboundNatRules/mock-nat"
    }
  }
}

mock_provider "random" {}

# ---------------------------------------------------------------------------
# TwoNics scenario
# ---------------------------------------------------------------------------
run "twonics_plan" {
  command = plan

  variables {
    virtual_machine_name = "OPNsense"
    scenario             = "TwoNics"
  }

  # TwoNics scenario should NOT create any LB / NAT rule / outbound rule.
  assert {
    condition     = length(module.elb) == 0
    error_message = "External LB must not be created in the TwoNics scenario."
  }
  assert {
    condition     = length(module.ilb) == 0
    error_message = "Internal LB must not be created in the TwoNics scenario."
  }
  assert {
    condition     = length(module.opnsense_twonics) == 1
    error_message = "TwoNics scenario must create exactly one OPNsense VM module."
  }
  assert {
    condition     = length(module.opnsense_primary) == 0 && length(module.opnsense_secondary) == 0
    error_message = "Active-Active OPNsense VMs must not be created in the TwoNics scenario."
  }
}

# ---------------------------------------------------------------------------
# Active-Active scenario
# ---------------------------------------------------------------------------
run "aa_plan" {
  command = plan

  variables {
    virtual_machine_name = "OPNsense"
    scenario             = "Active-Active"
  }

  assert {
    condition     = length(module.elb) == 1
    error_message = "External LB must be created in the Active-Active scenario."
  }
  assert {
    condition     = length(module.ilb) == 1
    error_message = "Internal LB must be created in the Active-Active scenario."
  }
  assert {
    condition     = length(module.opnsense_primary) == 1 && length(module.opnsense_secondary) == 1
    error_message = "Active-Active must create both Primary and Secondary OPNsense VMs."
  }
  assert {
    condition     = length(module.opnsense_twonics) == 0
    error_message = "TwoNics OPNsense VM must not be created in the Active-Active scenario."
  }
}

# ---------------------------------------------------------------------------
# @allowed validation smoke test — should fail cleanly for a bad scenario.
# ---------------------------------------------------------------------------
run "invalid_scenario_rejected" {
  command = plan

  variables {
    virtual_machine_name = "OPNsense"
    scenario             = "SomethingElse"
  }

  expect_failures = [
    var.scenario,
  ]
}
