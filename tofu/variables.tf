variable "location" {
  description = "Azure region, EU only. germanywestcentral has no burstable capacity for this subscription and westeurope is closed to new customers, so swedencentral is the default (see README)."
  type        = string
  default     = "swedencentral"
}

variable "resource_group_name" {
  description = "Resource group holding the image, disk, network and VM."
  type        = string
  default     = "openbsd80-rg"
}

variable "vm_name" {
  description = "Test VM name."
  type        = string
  default     = "openbsd80"
}

variable "image_name" {
  description = "Image resource name built from the uploaded VHD."
  type        = string
  default     = "OpenBSD-8.0-amd64"
}

variable "vm_size" {
  description = "VM size. Standard_B2ats_v2 is the free-tier burstable size (750 h/month, 2 vCPU, 1 GiB) and the only one with capacity in an EU region for this subscription."
  type        = string
  default     = "Standard_B2ats_v2"
}

variable "vhd_path" {
  description = "Fixed-size VHD produced by build/04-image.sh."
  type        = string
  default     = "../work/OpenBSD-8.0-amd64.vhd"
}

variable "storage_account_name" {
  description = "Globally unique storage account name; derived from the subscription when empty."
  type        = string
  default     = ""
}

variable "admin_username" {
  description = "Account waagent provisions on first boot."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Public key installed for the admin user, via admin_ssh_key."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_source_address" {
  description = "Source prefix allowed to reach TCP/22. Defaults to the whole internet, like az vm create --nsg-rule SSH."
  type        = string
  default     = "*"
}

variable "os_disk_size_gb" {
  description = "OS disk size; null inherits the image size (6 GiB)."
  type        = number
  default     = null
}
