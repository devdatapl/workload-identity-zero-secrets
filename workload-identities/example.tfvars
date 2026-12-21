environment         = "dev"
resource_group_name = "rg-shop-dev"
aks_oidc_issuer_url = "https://germanywestcentral.oic.prod-aks.azure.com/<tenant>/<id>/"
key_vault_id        = "/subscriptions/<sub>/resourceGroups/rg-shop-dev/providers/Microsoft.KeyVault/vaults/kv-shop-dev-xxxx"

workloads = {
  shop-api = {
    namespace         = "shop-dev"
    service_account   = "shop-api"
    key_vault_secrets = ["payment-provider-api-key"]
  }
  llm-gateway = {
    namespace         = "llm"
    service_account   = "llm-gateway"
    key_vault_secrets = []
  }
}
