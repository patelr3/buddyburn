terraform {
  required_version = ">= 1.10.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "= 4.26.0"
    }
  }

  # Supply resource_group_name, storage_account_name and container_name at init.
  # Azure Blob leases provide locking; never use -lock=false during migration.
  backend "azurerm" {
    key              = "production.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  subscription_id                 = var.subscription_id
  storage_use_azuread             = true
  resource_provider_registrations = "none"
  features {}
}
