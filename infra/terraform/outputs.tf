output "environment" {
  value = local.environment
}

output "api_url" {
  value = var.api_public_url
}

output "app_ids" {
  value = { for key, app in azurerm_container_app.apps : key => app.id }
}

output "app_fqdns" {
  value = { for key, app in azurerm_container_app.apps : key => app.ingress[0].fqdn }
}

output "app_principal_ids" {
  value = { for key, app in azurerm_container_app.apps : key => app.identity[0].principal_id }
}

output "certificate_inventory" {
  description = "Certificates remain externally owned and must not be deleted at cutover. Managed certificate drift is checked by the imported binding."
  value       = var.custom_domains
}

output "import_address_map" {
  description = "Address -> ARM import ID for migration AFTER inventory/approval. This is guidance, not active import blocks. Inspect existing assignments before importing."
  value = merge(
    {
      "azurerm_log_analytics_workspace.production"   = "${data.azurerm_resource_group.production.id}/providers/Microsoft.OperationalInsights/workspaces/buddyburn-prod-logs"
      "azurerm_container_app_environment.production" = "${data.azurerm_resource_group.production.id}/providers/Microsoft.App/managedEnvironments/buddyburn-prod-env"
      "azurerm_storage_account.uploads"              = "${data.azurerm_resource_group.production.id}/providers/Microsoft.Storage/storageAccounts/burnbuddyprodsa"
      "azurerm_storage_container.uploads"            = "${data.azurerm_resource_group.production.id}/providers/Microsoft.Storage/storageAccounts/burnbuddyprodsa/blobServices/default/containers/uploads"
    },
    { for key, name in local.app_names :
      "azurerm_container_app.apps[\"${key}\"]" => "${data.azurerm_resource_group.production.id}/providers/Microsoft.App/containerApps/${name}"
    },
    { for key, role in local.role_assignments :
      "azurerm_role_assignment.apps[\"${key}\"]" => "${role.scope}/providers/Microsoft.Authorization/roleAssignments/${var.role_assignment_names[key]}"
    },
    { for name, domain in var.custom_domains :
      "azurerm_container_app_custom_domain.${domain.managed ? "managed" : "uploaded"}[\"${name}\"]" =>
      "${data.azurerm_resource_group.production.id}/providers/Microsoft.App/containerApps/${local.app_names[domain.app]}/customDomainName/${name}"
    }
  )
}
