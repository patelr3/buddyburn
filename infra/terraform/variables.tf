variable "subscription_id" {
  type        = string
  description = "Production subscription; authenticate using ARM_* OIDC variables or an authorized local Azure CLI session."
}

variable "production_resource_group_name" {
  type    = string
  default = "buddyburn-prod"
  validation {
    condition     = var.production_resource_group_name == "buddyburn-prod"
    error_message = "This root owns production only, in buddyburn-prod."
  }
}

variable "acr_resource_group_name" {
  type        = string
  description = "Resource group of the existing shared burnbuddyacr registry, verified during inventory."
}

variable "key_vault_resource_group_name" {
  type    = string
  default = "buddyburn-prod"
}

variable "api_image" {
  type        = string
  description = "Immutable API image, supplied by the deployment workflow."
  validation {
    condition     = can(regex("^burnbuddyacr\\.azurecr\\.io/burnbuddy/api@sha256:[0-9a-f]{64}$", var.api_image))
    error_message = "Use burnbuddyacr.azurecr.io/burnbuddy/api@sha256:<64 lowercase hex characters>, never a tag."
  }
}

variable "web_image" {
  type        = string
  description = "Immutable web image, supplied by the deployment workflow."
  validation {
    condition     = can(regex("^burnbuddyacr\\.azurecr\\.io/burnbuddy/web@sha256:[0-9a-f]{64}$", var.web_image))
    error_message = "Use burnbuddyacr.azurecr.io/burnbuddy/web@sha256:<64 lowercase hex characters>, never a tag."
  }
}

variable "api_public_url" {
  type        = string
  description = "Inventory-confirmed public API URL, also used for the web runtime API_URL and NEXT_PUBLIC_API_URL."
  validation {
    condition     = can(regex("^https://[^/]+$", var.api_public_url))
    error_message = "Supply the production HTTPS origin without a trailing slash."
  }
}

variable "identities" {
  description = "Explicit live identity inventory. Import apps to preserve principal IDs; include every attached user-assigned identity."
  type = map(object({
    type         = string
    identity_ids = set(string)
  }))
  validation {
    condition = (
      toset(keys(var.identities)) == toset(["api", "web"]) &&
      alltrue([for identity in values(var.identities) :
        (identity.type == "SystemAssigned" && length(identity.identity_ids) == 0) ||
        (identity.type == "SystemAssigned, UserAssigned" && length(identity.identity_ids) > 0)
      ])
    )
    error_message = "Inventory both api and web, preserving their required system identity and all optional user identities."
  }
}

variable "app_settings" {
  description = "Inventory live sizing, scaling, revision retention and every traffic weight. Preserve existing revision labels/splits rather than changing traffic during import adoption."
  type = map(object({
    cpu                      = number
    memory                   = string
    min_replicas             = number
    max_replicas             = number
    http_concurrent_requests = number
    workload_profile_name    = optional(string)
    revision_mode            = string
    max_inactive_revisions   = number
    traffic_weights = list(object({
      percentage      = number
      latest_revision = bool
      revision_suffix = optional(string)
      label           = optional(string)
    }))
  }))
  validation {
    condition = (
      toset(keys(var.app_settings)) == toset(["api", "web"]) &&
      alltrue([for app in values(var.app_settings) :
        app.min_replicas >= 0 && app.max_replicas >= app.min_replicas &&
        app.http_concurrent_requests > 0 &&
        contains(["Single", "Multiple"], app.revision_mode) &&
        app.max_inactive_revisions >= 0 && app.max_inactive_revisions <= 100 &&
        length(app.traffic_weights) > 0 &&
        sum([for weight in app.traffic_weights : weight.percentage]) == 100 &&
        alltrue([for weight in app.traffic_weights :
          weight.percentage >= 0 && weight.percentage <= 100 &&
          (weight.latest_revision || weight.revision_suffix != null)
        ])
      ])
    )
    error_message = "Supply valid live app settings for exactly api and web."
  }
}

variable "additional_environment_variables" {
  description = "Explicit extra non-secret environment variables from inventory, keyed by api/web. FIREBASE_PROJECT_ID here preserves the existing workflow's plain value instead of Bicep's secret reference. Values enter state; never put credentials here."
  type        = map(map(string))
  validation {
    condition     = toset(keys(var.additional_environment_variables)) == toset(["api", "web"])
    error_message = "Inventory additional variables for both api and web, using empty maps only after verification."
  }
}

variable "additional_secret_environment_variables" {
  description = "Additional/overridden environment variable name => Container App secret name, keyed by api/web. Overrides the baseline API references to preserve inventoried live names."
  type        = map(map(string))
  validation {
    condition     = toset(keys(var.additional_secret_environment_variables)) == toset(["api", "web"])
    error_message = "Inventory secret environment references for both api and web."
  }
}

variable "additional_key_vault_secrets" {
  description = "Additional/overridden live secrets: names and Key Vault URLs/identity references only, never secret values. Override baseline references to preserve versioned URLs/identities. Migrate any inline secrets before cutover."
  type = map(map(object({
    key_vault_secret_id = string
    identity            = string
  })))
  validation {
    condition     = toset(keys(var.additional_key_vault_secrets)) == toset(["api", "web"])
    error_message = "Inventory additional Key Vault references for both api and web."
  }
}

variable "custom_domains" {
  description = "Complete live domain/certificate inventory, keyed by hostname; no default to silently remove bindings. Existing certificates remain externally owned; import every binding."
  type = map(object({
    app            = string
    certificate_id = string
    managed        = bool
  }))
  validation {
    condition = (
      length(var.custom_domains) >= 2 &&
      alltrue([for domain in values(var.custom_domains) :
        contains(["api", "web"], domain.app) &&
        can(regex(domain.managed ? "/managedCertificates/[^/]+$" : "/certificates/[^/]+$", domain.certificate_id))
      ]) &&
      contains([for domain in values(var.custom_domains) : domain.app], "api") &&
      contains([for domain in values(var.custom_domains) : domain.app], "web")
    )
    error_message = "Inventory all production API and web domains and their full existing certificate IDs, identifying managed certificates explicitly."
  }
}

variable "role_assignment_names" {
  description = "Existing role assignment UUIDs from inventory. Import these rather than creating duplicate grants."
  type        = map(string)
  validation {
    condition = (
      toset(keys(var.role_assignment_names)) == toset(["api_acr", "web_acr", "api_key_vault", "api_uploads"]) &&
      alltrue([for name in values(var.role_assignment_names) : can(regex("^[0-9a-fA-F-]{36}$", name))])
    )
    error_message = "Provide the four inventoried assignment UUIDs: api_acr, web_acr, api_key_vault, api_uploads."
  }
}

variable "workload_profiles" {
  description = "Environment workload profiles from inventory; explicitly use {} for a legacy consumption-only environment."
  type = map(object({
    workload_profile_type = string
    minimum_count         = optional(number)
    maximum_count         = optional(number)
  }))
}

variable "resource_tags" {
  description = "Existing tags keyed by logs, environment, api, web, uploads. Explicit inventory avoids deleting manually assigned tags."
  type        = map(map(string))
  validation {
    condition     = toset(keys(var.resource_tags)) == toset(["logs", "environment", "api", "web", "uploads"])
    error_message = "Inventory tags for logs, environment, api, web, uploads."
  }
}
