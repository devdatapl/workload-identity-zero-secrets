# Client IDs are identifiers, not secrets: they go into GitHub variables, not secrets.
output "github_variables" {
  value = {
    AZURE_PLAN_CLIENT_ID      = azurerm_user_assigned_identity.plan.client_id
    AZURE_APPLY_CLIENT_ID     = { for env, id in azurerm_user_assigned_identity.apply : env => id.client_id }
    AZURE_INVENTORY_CLIENT_ID = azurerm_user_assigned_identity.inventory.client_id
    AZURE_TENANT_ID           = azurerm_user_assigned_identity.plan.tenant_id
    AZURE_SUBSCRIPTION_ID     = data.azurerm_subscription.current.subscription_id
  }
}
