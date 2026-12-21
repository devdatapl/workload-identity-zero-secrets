# Feed into the Helm values (workloadIdentity.clientId) of each workload.
output "client_ids" {
  value = { for k, id in azurerm_user_assigned_identity.workload : k => id.client_id }
}
