variable "environment" {
  type = string
}

variable "location" {
  type    = string
  default = "germanywestcentral"
}

variable "resource_group_name" {
  description = "Resource group of the platform environment (output of azure-terraform-platform)."
  type        = string
}

variable "aks_oidc_issuer_url" {
  description = "Output aks_oidc_issuer_url of azure-terraform-platform."
  type        = string

  validation {
    condition     = startswith(var.aks_oidc_issuer_url, "https://")
    error_message = "aks_oidc_issuer_url must be the https issuer URL of the cluster."
  }
}

variable "key_vault_id" {
  type = string
}

# One entry per workload. Each workload gets its own identity: sharing one
# identity between services makes least privilege and audit impossible.
variable "workloads" {
  type = map(object({
    namespace       = string
    service_account = string
    # Secret names the workload may read. Empty list = no Key Vault access.
    key_vault_secrets = list(string)
  }))

  validation {
    condition = alltrue([
      for w in values(var.workloads) :
      can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", w.namespace)) &&
      can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", w.service_account))
    ])
    error_message = "namespace and service_account must be valid Kubernetes names."
  }
}
