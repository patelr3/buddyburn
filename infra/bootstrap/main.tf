resource "azurerm_resource_group" "state" {
  name     = var.state_resource_group_name
  location = var.location
  tags     = var.tags

  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = terraform.workspace == "default"
      error_message = "Use the default workspace for the production-only backend."
    }
  }
}

resource "azurerm_storage_account" "state" {
  name                            = var.state_storage_account_name
  resource_group_name             = azurerm_resource_group.state.name
  location                        = azurerm_resource_group.state.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  tags                            = var.tags

  # Private means no anonymous blob/container access. The HTTPS endpoint remains
  # network-reachable for OIDC CI runners, with Entra authorization required.
  # Azure Blob leases provide locking; versioning/soft deletion enable recovery.
  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "state" {
  name                  = var.state_container_name
  storage_account_id    = azurerm_storage_account.state.id
  container_access_type = "private"

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "bootstrap" {
  name                  = var.bootstrap_state_container_name
  storage_account_id    = azurerm_storage_account.state.id
  container_access_type = "private"

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_role_assignment" "state_access" {
  for_each             = setunion(var.operator_principal_ids, var.deploy_principal_ids)
  scope                = azurerm_storage_container.state.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = each.value

  lifecycle {
    prevent_destroy = true
  }

}

resource "azurerm_role_assignment" "bootstrap_state_access" {
  for_each             = var.operator_principal_ids
  scope                = azurerm_storage_container.bootstrap.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = each.value

  lifecycle {
    prevent_destroy = true
  }
}
