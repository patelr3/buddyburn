data "azurerm_resource_group" "production" {
  name = var.production_resource_group_name
}

data "azurerm_container_registry" "existing" {
  name                = "burnbuddyacr"
  resource_group_name = var.acr_resource_group_name
}

data "azurerm_key_vault" "existing" {
  name                = "buddyburn-prod-kv"
  resource_group_name = var.key_vault_resource_group_name
}

locals {
  environment = "production"
  app_names = {
    api = "buddyburn-prod-api"
    web = "buddyburn-prod-web"
  }
  images = {
    api = var.api_image
    web = var.web_image
  }
  api_secret_environment = {
    FIREBASE_PROJECT_ID           = "firebase-web-project-id"
    FIREBASE_SERVICE_ACCOUNT_JSON = "firebase-service-account-json"
    OTEL_EXPORTER_OTLP_ENDPOINT   = "otel-collector-endpoint"
    USDA_API_KEY                  = "usda-foodcentral-api-key"
    REPLICATE_API_TOKEN           = "replicate-api-token"
  }
  environment_variables = {
    api = merge(var.additional_environment_variables.api, {
      NODE_ENV                  = "production"
      PORT                      = "3001"
      AZURE_STORAGE_ACCOUNT_URL = trimsuffix(azurerm_storage_account.uploads.primary_blob_endpoint, "/")
    })
    web = merge(var.additional_environment_variables.web, {
      NODE_ENV            = "production"
      PORT                = "3000"
      API_URL             = var.api_public_url
      NEXT_PUBLIC_API_URL = var.api_public_url
    })
  }
  secret_environment_variables = {
    # The existing API workflow sets the non-secret project ID as a plain env
    # value, unlike Bicep. Preserve either live representation during adoption.
    api = merge({
      for name, secret in local.api_secret_environment : name => secret
      if name != "FIREBASE_PROJECT_ID" || !contains(keys(var.additional_environment_variables.api), name)
    }, var.additional_secret_environment_variables.api)
    web = var.additional_secret_environment_variables.web
  }
  secrets = {
    api = merge({
      for name in values(local.api_secret_environment) : name => {
        key_vault_secret_id = "${data.azurerm_key_vault.existing.vault_uri}secrets/${name}"
        identity            = "System"
      }
    }, var.additional_key_vault_secrets.api)
    web = var.additional_key_vault_secrets.web
  }
}

resource "azurerm_log_analytics_workspace" "production" {
  name                = "buddyburn-prod-logs"
  location            = data.azurerm_resource_group.production.location
  resource_group_name = data.azurerm_resource_group.production.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.resource_tags.logs

  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = terraform.workspace == "default"
      error_message = "Production uses one root and one production.tfstate key, not Terraform workspaces."
    }
  }
}

resource "azurerm_container_app_environment" "production" {
  name                       = "buddyburn-prod-env"
  location                   = data.azurerm_resource_group.production.location
  resource_group_name        = data.azurerm_resource_group.production.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.production.id
  tags                       = var.resource_tags.environment

  dynamic "workload_profile" {
    for_each = var.workload_profiles
    content {
      name                  = workload_profile.key
      workload_profile_type = workload_profile.value.workload_profile_type
      minimum_count         = workload_profile.value.minimum_count
      maximum_count         = workload_profile.value.maximum_count
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_account" "uploads" {
  name                            = "burnbuddyprodsa"
  resource_group_name             = data.azurerm_resource_group.production.name
  location                        = data.azurerm_resource_group.production.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  allow_nested_items_to_be_public = true
  tags                            = var.resource_tags.uploads

  # Public anonymous blob reads are intentional: existing avatar URLs depend on
  # them. This account MUST NOT hold Terraform state.
  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "uploads" {
  name                  = "uploads"
  storage_account_id    = azurerm_storage_account.uploads.id
  container_access_type = "blob"

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_container_app" "apps" {
  for_each                     = local.app_names
  name                         = each.value
  resource_group_name          = data.azurerm_resource_group.production.name
  container_app_environment_id = azurerm_container_app_environment.production.id
  revision_mode                = var.app_settings[each.key].revision_mode
  max_inactive_revisions       = var.app_settings[each.key].max_inactive_revisions
  workload_profile_name        = var.app_settings[each.key].workload_profile_name
  tags                         = var.resource_tags[each.key]

  identity {
    type         = var.identities[each.key].type
    identity_ids = var.identities[each.key].identity_ids
  }

  registry {
    server   = data.azurerm_container_registry.existing.login_server
    identity = "System"
  }

  dynamic "secret" {
    for_each = local.secrets[each.key]
    content {
      name                = secret.key
      key_vault_secret_id = secret.value.key_vault_secret_id
      identity            = secret.value.identity
    }
  }

  ingress {
    external_enabled           = true
    target_port                = each.key == "api" ? 3001 : 3000
    transport                  = "http"
    allow_insecure_connections = false
    dynamic "traffic_weight" {
      for_each = var.app_settings[each.key].traffic_weights
      content {
        percentage      = traffic_weight.value.percentage
        latest_revision = traffic_weight.value.latest_revision
        revision_suffix = traffic_weight.value.revision_suffix
        label           = traffic_weight.value.label
      }
    }
  }

  template {
    min_replicas = var.app_settings[each.key].min_replicas
    max_replicas = var.app_settings[each.key].max_replicas
    container {
      name   = each.key
      image  = local.images[each.key]
      cpu    = var.app_settings[each.key].cpu
      memory = var.app_settings[each.key].memory

      dynamic "env" {
        for_each = local.environment_variables[each.key]
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = local.secret_environment_variables[each.key]
        content {
          name        = env.key
          secret_name = env.value
        }
      }
    }
    http_scale_rule {
      name                = "http-scaling"
      concurrent_requests = tostring(var.app_settings[each.key].http_concurrent_requests)
    }
  }

  lifecycle {
    prevent_destroy = true
    precondition {
      condition = length(setintersection(
        toset(keys(local.environment_variables[each.key])),
        toset(keys(local.secret_environment_variables[each.key]))
      )) == 0
      error_message = "An environment variable cannot have both a plain value and a secret reference."
    }
    precondition {
      condition = alltrue([
        for name in values(local.secret_environment_variables[each.key]) : contains(keys(local.secrets[each.key]), name)
      ])
      error_message = "Every secret environment variable must reference an inventoried Key Vault-backed app secret."
    }
  }
}

# Certificates are deliberately referenced, not recreated or fetched: neither
# certificate private keys nor Key Vault secret values belong in configuration.
# Import every binding before planning. The provider preserves computed ingress
# custom_domain entries when updating a Container App.
resource "azurerm_container_app_custom_domain" "uploaded" {
  for_each                                 = { for name, domain in var.custom_domains : name => domain if !domain.managed }
  name                                     = each.key
  container_app_id                         = azurerm_container_app.apps[each.value.app].id
  container_app_environment_certificate_id = each.value.certificate_id
  certificate_binding_type                 = "SniEnabled"

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_container_app_custom_domain" "managed" {
  for_each         = { for name, domain in var.custom_domains : name => domain if domain.managed }
  name             = each.key
  container_app_id = azurerm_container_app.apps[each.value.app].id

  lifecycle {
    prevent_destroy = true
    # AzureRM 4.26 can READ/import managed bindings but cannot configure their
    # certificates. This one-field exception prevents its optional/ForceNew
    # binding_type from unbinding a live Azure-managed certificate on import.
    # A hard postcondition pins both live values instead of ignoring drift.
    ignore_changes = [certificate_binding_type]
    postcondition {
      condition = (
        lower(self.container_app_environment_managed_certificate_id) == lower(each.value.certificate_id) &&
        self.certificate_binding_type == "SniEnabled"
      )
      error_message = "Managed certificate binding differs from inventory. Import the live SNI binding; do not create or replace it."
    }
  }
}

locals {
  role_assignments = {
    api_acr = {
      app = "api", scope = data.azurerm_container_registry.existing.id, role = "AcrPull"
    }
    web_acr = {
      app = "web", scope = data.azurerm_container_registry.existing.id, role = "AcrPull"
    }
    api_key_vault = {
      app = "api", scope = data.azurerm_key_vault.existing.id, role = "Key Vault Secrets User"
    }
    api_uploads = {
      app = "api", scope = azurerm_storage_account.uploads.id, role = "Storage Blob Data Contributor"
    }
  }
}

resource "azurerm_role_assignment" "apps" {
  for_each             = local.role_assignments
  name                 = var.role_assignment_names[each.key]
  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azurerm_container_app.apps[each.value.app].identity[0].principal_id

  lifecycle {
    prevent_destroy = true
  }
}
