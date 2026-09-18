mock_provider "azurerm" {}

variables {
  subscription_id            = "00000000-0000-0000-0000-000000000001"
  location                   = "eastus"
  state_resource_group_name  = "burnbuddy-prod-tfstate-test"
  state_storage_account_name = "burnbuddyprodtfstatetest"
  operator_principal_ids     = ["00000000-0000-0000-0000-000000000002"]
  deploy_principal_ids       = ["00000000-0000-0000-0000-000000000003"]
}

run "private_aad_backend" {
  command = plan

  assert {
    condition = (
      azurerm_storage_container.state.container_access_type == "private" &&
      azurerm_storage_container.bootstrap.container_access_type == "private" &&
      azurerm_storage_container.bootstrap.name != azurerm_storage_container.state.name &&
      !azurerm_storage_account.state.allow_nested_items_to_be_public &&
      !azurerm_storage_account.state.shared_access_key_enabled &&
      azurerm_storage_account.state.default_to_oauth_authentication &&
      azurerm_storage_account.state.https_traffic_only_enabled &&
      azurerm_storage_account.state.min_tls_version == "TLS1_2"
    )
    error_message = "State must be private with Entra authentication and HTTPS, never account-key/anonymous access."
  }

  assert {
    condition = (
      azurerm_storage_account.state.blob_properties[0].versioning_enabled &&
      azurerm_storage_account.state.blob_properties[0].delete_retention_policy[0].days == 30 &&
      azurerm_storage_account.state.blob_properties[0].container_delete_retention_policy[0].days == 30
    )
    error_message = "State versions and soft deletion must remain enabled."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.state_access) == 2 &&
      length(azurerm_role_assignment.bootstrap_state_access) == 1 &&
      toset(keys(azurerm_role_assignment.bootstrap_state_access)) == var.operator_principal_ids &&
      alltrue([for assignment in azurerm_role_assignment.state_access :
        assignment.role_definition_name == "Storage Blob Data Contributor"
      ])
    )
    error_message = "Deployment principals must not receive bootstrap-container access; operators receive access to both containers."
  }
}

run "reject_public_uploads_account" {
  command = plan
  variables {
    state_storage_account_name = "burnbuddyprodsa"
  }
  expect_failures = [var.state_storage_account_name]
}

run "reject_application_resource_group" {
  command = plan
  variables {
    state_resource_group_name = "buddyburn-prod"
  }
  expect_failures = [var.state_resource_group_name]
}

run "reject_missing_deploy_principal" {
  command = plan
  variables {
    deploy_principal_ids = []
  }
  expect_failures = [var.deploy_principal_ids]
}

run "reject_shared_bootstrap_container" {
  command = plan
  variables {
    bootstrap_state_container_name = "tfstate"
  }
  expect_failures = [var.bootstrap_state_container_name]
}

run "reject_deploy_operator_overlap" {
  command = plan
  variables {
    deploy_principal_ids = ["00000000-0000-0000-0000-000000000002"]
  }
  expect_failures = [var.deploy_principal_ids]
}
