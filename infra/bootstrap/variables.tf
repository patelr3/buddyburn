variable "subscription_id" {
  type = string
}

variable "location" {
  type        = string
  description = "Approved Azure region for the dedicated production state resources."
}

variable "state_resource_group_name" {
  type        = string
  description = "Dedicated state resource group; never reuse the application resource group."
  validation {
    condition     = var.state_resource_group_name != "buddyburn-prod" && length(var.state_resource_group_name) > 0
    error_message = "The backend must have its own resource group."
  }
}

variable "state_storage_account_name" {
  type        = string
  description = "Globally unique dedicated state account; must not be the public uploads account."
  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.state_storage_account_name)) && var.state_storage_account_name != "burnbuddyprodsa"
    error_message = "Use a new 3–24 character lowercase alphanumeric account, separate from uploads."
  }
}

variable "state_container_name" {
  type    = string
  default = "tfstate"
}

variable "bootstrap_state_container_name" {
  type        = string
  default     = "bootstrap-state"
  description = "Separate operator-only bootstrap state container; never share the application deployment container."
  validation {
    condition     = var.bootstrap_state_container_name != var.state_container_name
    error_message = "Bootstrap and application state must use separate containers for RBAC isolation."
  }
}

variable "operator_principal_ids" {
  type        = set(string)
  description = "Existing Entra object IDs allowed to manage production state blobs; never client/application IDs. Includes the bootstrap operator."
  validation {
    condition     = length(var.operator_principal_ids) > 0
    error_message = "At least one existing operator principal is required."
  }
}

variable "deploy_principal_ids" {
  type        = set(string)
  description = "Existing OIDC deployment service principal object IDs. Container-scoped state permissions only; application/ACR permissions are externally administered."
  validation {
    condition     = length(var.deploy_principal_ids) > 0 && length(setintersection(var.deploy_principal_ids, var.operator_principal_ids)) == 0
    error_message = "Require at least one existing deployment principal, distinct from all bootstrap operators."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
