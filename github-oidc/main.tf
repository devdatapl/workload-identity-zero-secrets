# Identities for the Terraform pipeline of azure-terraform-platform.
#
# User-assigned managed identities instead of app registrations: a managed
# identity cannot have a client secret at all, so "someone adds a secret for a
# quick test" is impossible by construction. GitHub proves who it is with its
# OIDC token; Entra ID trusts exactly one subject per identity.

data "azurerm_subscription" "current" {}

locals {
  issuer      = "https://token.actions.githubusercontent.com"
  audience    = ["api://AzureADTokenExchange"]
  repo        = "${var.github_owner}/${var.platform_repository}"
  state_scope = "${var.state_storage_account_id}/blobServices/default/containers/${var.state_container_name}"

  # Built-in role definition IDs the platform code is allowed to assign.
  assignable_roles = {
    acr_pull            = "7f951dda-4ed3-4680-a7ca-43fe172d538d"
    network_contributor = "4d97b98b-1d4f-4787-a291-c67834d212e7"
    key_vault_admin     = "00482a5a-887f-4fb3-b363-3b7fe8e74483"
  }
}

resource "azurerm_resource_group" "identities" {
  name     = "rg-ci-identities"
  location = var.location
}

# ---------------------------------------------------------------- planner (read-only)
resource "azurerm_user_assigned_identity" "plan" {
  name                = "id-gh-terraform-plan"
  location            = var.location
  resource_group_name = azurerm_resource_group.identities.name
}

# One federated credential per environment: the OIDC subject contains the
# GitHub environment name ("dev-plan", "prod-plan").
resource "azurerm_federated_identity_credential" "plan" {
  for_each                  = toset(var.environments)
  name                      = "github-${each.value}-plan"
  user_assigned_identity_id = azurerm_user_assigned_identity.plan.id
  issuer                    = local.issuer
  audience                  = local.audience
  subject                   = "repo:${local.repo}:environment:${each.value}-plan"
}

resource "azurerm_role_assignment" "plan_reader" {
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
}

# terraform plan reads the AKS credentials, which Reader does not allow.
resource "azurerm_role_assignment" "plan_aks_user" {
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Azure Kubernetes Service Cluster User Role"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
}

# Plan takes the state lock, so it needs write access to the state container (only there).
resource "azurerm_role_assignment" "plan_state" {
  scope                = local.state_scope
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
}

# ---------------------------------------------------------------- appliers (one per environment)
resource "azurerm_user_assigned_identity" "apply" {
  for_each            = toset(var.environments)
  name                = "id-gh-terraform-apply-${each.value}"
  location            = var.location
  resource_group_name = azurerm_resource_group.identities.name
}

resource "azurerm_federated_identity_credential" "apply" {
  for_each                  = toset(var.environments)
  name                      = "github-${each.value}"
  user_assigned_identity_id = azurerm_user_assigned_identity.apply[each.value].id
  issuer                    = local.issuer
  audience                  = local.audience
  # Only a job running in the protected GitHub environment gets this token.
  subject = "repo:${local.repo}:environment:${each.value}"
}

resource "azurerm_role_assignment" "apply_contributor" {
  for_each             = toset(var.environments)
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.apply[each.value].principal_id
}

resource "azurerm_role_assignment" "apply_state" {
  for_each             = toset(var.environments)
  scope                = local.state_scope
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.apply[each.value].principal_id
}

# The platform creates role assignments (AcrPull, Network Contributor, Key Vault
# Administrator). Instead of "User Access Administrator", which could grant Owner
# to anyone, the pipeline gets RBAC Administrator with an ABAC condition: it may
# only assign or remove exactly these three roles.
resource "azurerm_role_assignment" "apply_constrained_rbac" {
  for_each             = toset(var.environments)
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.apply[each.value].principal_id
  condition_version    = "2.0"
  condition            = <<-EOT
    (
      (
        !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
      )
      OR
      (
        @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${join(", ", values(local.assignable_roles))}}
      )
    )
    AND
    (
      (
        !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
      )
      OR
      (
        @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${join(", ", values(local.assignable_roles))}}
      )
    )
  EOT
}

# ---------------------------------------------------------------- inventory (Graph read-only)
resource "azurerm_user_assigned_identity" "inventory" {
  name                = "id-gh-identity-inventory"
  location            = var.location
  resource_group_name = azurerm_resource_group.identities.name
}

resource "azurerm_federated_identity_credential" "inventory" {
  name                      = "github-inventory"
  user_assigned_identity_id = azurerm_user_assigned_identity.inventory.id
  issuer                    = local.issuer
  audience                  = local.audience
  subject                   = "repo:${var.github_owner}/workload-identity-zero-secrets:ref:refs/heads/main"
}

data "azuread_service_principal" "graph" {
  client_id = "00000003-0000-0000-c000-000000000000" # Microsoft Graph
}

resource "azuread_app_role_assignment" "inventory_read_apps" {
  app_role_id         = data.azuread_service_principal.graph.app_role_ids["Application.Read.All"]
  principal_object_id = azurerm_user_assigned_identity.inventory.principal_id
  resource_object_id  = data.azuread_service_principal.graph.object_id
}
