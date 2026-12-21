variable "github_owner" {
  description = "GitHub user or organisation that owns the repositories."
  type        = string
}

variable "platform_repository" {
  type    = string
  default = "azure-terraform-platform"
}

variable "environments" {
  type    = list(string)
  default = ["dev", "prod"]
}

variable "location" {
  type    = string
  default = "germanywestcentral"
}

variable "state_storage_account_id" {
  description = "Resource ID of the Terraform state account (bootstrap-state.sh)."
  type        = string
}

variable "state_container_name" {
  type    = string
  default = "tfstate"
}
