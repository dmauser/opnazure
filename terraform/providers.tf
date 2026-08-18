provider "azurerm" {
  # On locked-down enterprise subscriptions the signed-in user usually
  # doesn't have `Microsoft.*/register/action` on the subscription, so
  # Terraform's default "register every resource provider it knows about"
  # behaviour fails with 40+ AuthorizationFailed errors. We rely on the
  # subscription admin to have already registered the RPs we need
  # (Microsoft.Network, Microsoft.Compute, Microsoft.MarketplaceOrdering).
  resource_provider_registrations = "none"

  features {
    resource_group {
      # Match Bicep behaviour: don't block RG destroy on nested resources.
      prevent_deletion_if_contains_resources = false
    }
    virtual_machine {
      # Match Bicep behaviour: delete OS disk with the VM.
      delete_os_disk_on_deletion     = true
      skip_shutdown_and_force_delete = false
    }
  }
}

provider "random" {}
