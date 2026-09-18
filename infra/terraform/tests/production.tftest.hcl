mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      name     = "buddyburn-prod"
      location = "eastus"
      id       = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod"
    }
  }
  mock_data "azurerm_container_registry" {
    defaults = {
      login_server = "burnbuddyacr.azurecr.io"
      id           = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/shared/providers/Microsoft.ContainerRegistry/registries/burnbuddyacr"
    }
  }
  mock_data "azurerm_key_vault" {
    defaults = {
      vault_uri = "https://buddyburn-prod-kv.vault.azure.net/"
      id        = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.KeyVault/vaults/buddyburn-prod-kv"
    }
  }
}

variables {
  subscription_id         = "00000000-0000-0000-0000-000000000001"
  acr_resource_group_name = "shared"
  api_image               = "burnbuddyacr.azurecr.io/burnbuddy/api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  web_image               = "burnbuddyacr.azurecr.io/burnbuddy/web@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  api_public_url          = "https://burnbuddy-api.arayosun.com"
  identities = {
    api = { type = "SystemAssigned", identity_ids = [] }
    web = { type = "SystemAssigned", identity_ids = [] }
  }
  app_settings = {
    api = {
      cpu             = 0.5, memory = "1Gi", min_replicas = 0, max_replicas = 5, http_concurrent_requests = 50
      revision_mode   = "Single", max_inactive_revisions = 100
      traffic_weights = [{ percentage = 100, latest_revision = true }]
    }
    web = {
      cpu             = 0.5, memory = "1Gi", min_replicas = 0, max_replicas = 5, http_concurrent_requests = 50
      revision_mode   = "Single", max_inactive_revisions = 100
      traffic_weights = [{ percentage = 100, latest_revision = true }]
    }
  }
  workload_profiles                       = {}
  resource_tags                           = { logs = {}, environment = {}, api = {}, web = {}, uploads = {} }
  additional_environment_variables        = { api = {}, web = {} }
  additional_secret_environment_variables = { api = {}, web = {} }
  additional_key_vault_secrets            = { api = {}, web = {} }
  custom_domains = {
    "burnbuddy-api.arayosun.com" = {
      app            = "api"
      certificate_id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.App/managedEnvironments/buddyburn-prod-env/certificates/api"
      managed        = false
    }
    "burnbuddy.arayosun.com" = {
      app            = "web"
      certificate_id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.App/managedEnvironments/buddyburn-prod-env/certificates/web"
      managed        = false
    }
  }
  role_assignment_names = {
    api_acr       = "00000000-0000-0000-0000-000000000011"
    web_acr       = "00000000-0000-0000-0000-000000000012"
    api_key_vault = "00000000-0000-0000-0000-000000000013"
    api_uploads   = "00000000-0000-0000-0000-000000000014"
  }
}

run "production_invariants" {
  command = plan

  assert {
    condition = (
      output.environment == "production" &&
      azurerm_container_app.apps["api"].template[0].container[0].image == var.api_image &&
      azurerm_container_app.apps["web"].template[0].container[0].image == var.web_image
    )
    error_message = "Both production apps must deploy their requested immutable images."
  }

  assert {
    condition = (
      azurerm_storage_account.uploads.allow_nested_items_to_be_public &&
      azurerm_storage_container.uploads.container_access_type == "blob"
    )
    error_message = "Existing public avatar URLs must remain readable."
  }

  assert {
    condition = (
      length(azurerm_container_app.apps["api"].secret) == 5 &&
      alltrue([for secret in azurerm_container_app.apps["api"].secret :
        startswith(secret.key_vault_secret_id, "https://buddyburn-prod-kv.vault.azure.net/secrets/") &&
        secret.identity == "System"
      ]) &&
      alltrue([for app in azurerm_container_app.apps :
        app.identity[0].type == "SystemAssigned" && app.registry[0].identity == "System"
      ])
    )
    error_message = "Secrets must remain Key Vault references and system identities must be preserved."
  }

  assert {
    condition = (
      length(azurerm_container_app_custom_domain.uploaded) == 2 &&
      alltrue([for name, domain in azurerm_container_app_custom_domain.uploaded :
        domain.certificate_binding_type == "SniEnabled" &&
        domain.container_app_environment_certificate_id == var.custom_domains[name].certificate_id
      ])
    )
    error_message = "Preserve both public hostnames and their inventoried SNI certificates."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.apps) == 4 &&
      azurerm_role_assignment.apps["api_key_vault"].role_definition_name == "Key Vault Secrets User" &&
      azurerm_role_assignment.apps["api_uploads"].role_definition_name == "Storage Blob Data Contributor"
    )
    error_message = "Existing identity permissions must be represented explicitly."
  }
}

run "reject_mutable_api_tag" {
  command = plan
  variables {
    api_image = "burnbuddyacr.azurecr.io/burnbuddy/api:latest"
  }
  expect_failures = [var.api_image]
}

run "reject_wrong_web_repository" {
  command = plan
  variables {
    web_image = "burnbuddyacr.azurecr.io/burnbuddy-web@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  }
  expect_failures = [var.web_image]
}

run "reject_beta_resource_group" {
  command = plan
  variables {
    production_resource_group_name = "buddyburn-beta"
  }
  expect_failures = [var.production_resource_group_name]
}

run "reject_missing_domain_inventory" {
  command = plan
  variables {
    custom_domains = {}
  }
  expect_failures = [var.custom_domains]
}

run "reject_secret_value_overlap" {
  command = plan
  variables {
    additional_environment_variables = {
      api = { REPLICATE_API_TOKEN = "must-use-secret-reference" }
      web = {}
    }
  }
  expect_failures = [azurerm_container_app.apps["api"]]
}

run "preserve_plain_firebase_project_id" {
  command = plan
  variables {
    additional_environment_variables = {
      api = { FIREBASE_PROJECT_ID = "existing-production-project" }
      web = {}
    }
  }
  assert {
    condition = (
      length([for env in azurerm_container_app.apps["api"].template[0].container[0].env : env
        if env.name == "FIREBASE_PROJECT_ID"
      ]) == 1 &&
      alltrue([for env in azurerm_container_app.apps["api"].template[0].container[0].env :
        env.value == "existing-production-project" if env.name == "FIREBASE_PROJECT_ID"
      ])
    )
    error_message = "Import adoption must preserve the existing workflow's plain, non-secret Firebase project ID."
  }
}

run "preserve_user_assigned_identity" {
  command = plan
  variables {
    identities = {
      api = {
        type         = "SystemAssigned, UserAssigned"
        identity_ids = ["/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.ManagedIdentity/userAssignedIdentities/existing"]
      }
      web = { type = "SystemAssigned", identity_ids = [] }
    }
  }
  assert {
    condition = (
      azurerm_container_app.apps["api"].identity[0].type == "SystemAssigned, UserAssigned" &&
      azurerm_container_app.apps["api"].identity[0].identity_ids == var.identities.api.identity_ids
    )
    error_message = "All inventoried identities must be preserved alongside the system identity."
  }
}

run "reject_undefined_secret_reference" {
  command = plan
  variables {
    additional_secret_environment_variables = {
      api = { EXTRA_CREDENTIAL = "not-in-inventory" }
      web = {}
    }
  }
  expect_failures = [azurerm_container_app.apps["api"]]
}

run "represent_managed_certificate_inventory" {
  command = plan
  variables {
    custom_domains = {
      "burnbuddy-api.arayosun.com" = {
        app            = "api"
        certificate_id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.App/managedEnvironments/buddyburn-prod-env/managedCertificates/api"
        managed        = true
      }
      "burnbuddy.arayosun.com" = {
        app            = "web"
        certificate_id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/buddyburn-prod/providers/Microsoft.App/managedEnvironments/buddyburn-prod-env/managedCertificates/web"
        managed        = true
      }
    }
  }
  assert {
    condition = (
      length(azurerm_container_app_custom_domain.managed) == 2 &&
      length(azurerm_container_app_custom_domain.uploaded) == 0 &&
      output.certificate_inventory == var.custom_domains
    )
    error_message = "Managed bindings must retain their explicit certificate inventory, separate from uploaded certificates."
  }
}
