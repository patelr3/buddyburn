output "backend_config" {
  description = "Use these partial backend settings for infra/terraform init. OIDC credentials come from ARM_* environment variables, never backend config."
  value = {
    resource_group_name  = azurerm_resource_group.state.name
    storage_account_name = azurerm_storage_account.state.name
    container_name       = azurerm_storage_container.state.name
    key                  = "production.tfstate"
    use_azuread_auth     = true
  }
}

output "state_container_id" {
  value = azurerm_storage_container.state.id
}

output "bootstrap_backend_config" {
  description = "Use only for migrating/operating the bootstrap root. This separate private container grants access to operators, never deployment principals."
  value = {
    resource_group_name  = azurerm_resource_group.state.name
    storage_account_name = azurerm_storage_account.state.name
    container_name       = azurerm_storage_container.bootstrap.name
    key                  = "bootstrap.tfstate"
    use_azuread_auth     = true
  }
}

output "bootstrap_state_warning" {
  value = "Bootstrap starts with LOCAL SENSITIVE STATE. After RBAC propagation, migrate it using bootstrap_backend_config into the separate operator-only container with key bootstrap.tfstate, verify remote state and remove local state/backups securely. Never put it in the application container, commit state or publish plans/state as CI artifacts."
}

output "authentication_guidance" {
  value = "Use ARM_USE_OIDC=true with ARM_CLIENT_ID, ARM_TENANT_ID, ARM_SUBSCRIPTION_ID and an OIDC token source in CI; authorized Azure CLI login is supported locally. Bootstrap needs approved management-plane create/RBAC rights; the runtime backend grants only container-scoped Blob Data Contributor, never account keys or subscription Owner."
}
