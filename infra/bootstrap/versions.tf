terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "= 4.26.0"
    }
  }

  # First apply uses local state. It contains storage credentials even though
  # shared-key authentication is disabled. Protect it, then migrate it with
  # init -migrate-state using an operator-supplied backend block/config.
  # Never commit state or upload it as an ordinary CI artifact.
}

provider "azurerm" {
  subscription_id                 = var.subscription_id
  storage_use_azuread             = true
  resource_provider_registrations = "none"
  features {}
}
