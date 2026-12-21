# Workload identity for pods on AKS: the pod's projected service-account token
# (issued by the cluster's OIDC issuer) is exchanged for an Entra ID token of a
# user-assigned managed identity. No secret is stored in Kubernetes.

locals {
  # One role assignment per (workload, secret): access is scoped to single
  # secrets, not to the whole vault.
  secret_grants = merge([
    for name, w in var.workloads : {
      for secret in w.key_vault_secrets : "${name}/${secret}" => { workload = name, secret = secret }
    }
  ]...)
}

resource "azurerm_user_assigned_identity" "workload" {
  for_each            = var.workloads
  name                = "id-${each.key}-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags = {
    environment     = var.environment
    k8s_namespace   = each.value.namespace
    k8s_sa          = each.value.service_account
    managed_by      = "terraform"
    owner_reference = "workload-identity-zero-secrets"
  }
}

resource "azurerm_federated_identity_credential" "workload" {
  for_each                  = var.workloads
  name                      = "aks-${var.environment}-${each.value.namespace}-${each.value.service_account}"
  user_assigned_identity_id = azurerm_user_assigned_identity.workload[each.key].id
  issuer                    = var.aks_oidc_issuer_url
  audience                  = ["api://AzureADTokenExchange"]
  subject                   = "system:serviceaccount:${each.value.namespace}:${each.value.service_account}"
}

resource "azurerm_role_assignment" "secret_reader" {
  for_each             = local.secret_grants
  scope                = "${var.key_vault_id}/secrets/${each.value.secret}"
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.workload[each.value.workload].principal_id
}
