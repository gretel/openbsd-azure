locals {
  # Deterministic, so repeated applies reuse the same account instead of asking
  # for a new name. Storage names: 3-24 chars, lowercase alphanumeric only.
  storage_account_name = var.storage_account_name != "" ? var.storage_account_name : "ob80${substr(md5(var.resource_group_name), 0, 8)}"
  vhd_file             = basename(var.vhd_path)
  # The disk and image names carry the VHD's hash: their source is a blob URL,
  # which does not change when the blob's contents do, and an image cannot change
  # its osDisk after creation ("PropertyChangeNotAllowed").  With the hash in the
  # names a new VHD replaces disk, image and VM instead of silently changing
  # nothing.
  vhd_hash = substr(filemd5(var.vhd_path), 0, 8)
  blob_url = "https://${azurerm_storage_account.this.name}.blob.core.windows.net/${azurerm_storage_container.vhds.name}/${local.vhd_file}"
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
}

resource "azurerm_storage_account" "this" {
  name                            = local.storage_account_name
  resource_group_name             = azurerm_resource_group.this.name
  location                        = azurerm_resource_group.this.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  allow_nested_items_to_be_public = false
  min_tls_version                 = "TLS1_2"
}

resource "azurerm_storage_container" "vhds" {
  name                  = "vhds"
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = "private"
}

# The 6 GiB page blob is uploaded with the az CLI rather than through the
# provider: azurerm_storage_blob would stream it through terraform, which is slow
# and has to re-read the file on every plan.  Re-upload only when the VHD changes.
resource "terraform_data" "upload" {
  triggers_replace = [filemd5(var.vhd_path)]

  provisioner "local-exec" {
    command = "az storage blob upload --account-name ${azurerm_storage_account.this.name} --container-name ${azurerm_storage_container.vhds.name} --file ${var.vhd_path} --name ${local.vhd_file} --type page --overwrite --account-key ${azurerm_storage_account.this.primary_access_key} --output none"
  }

  depends_on = [azurerm_storage_container.vhds]
}

resource "azurerm_managed_disk" "os" {
  name                 = "${var.image_name}-os-${local.vhd_hash}"
  resource_group_name  = azurerm_resource_group.this.name
  location             = azurerm_resource_group.this.location
  storage_account_type = "Standard_LRS"
  create_option        = "Import"
  storage_account_id   = azurerm_storage_account.this.id
  # Plain blob URL, no SAS: with storage_account_id set, the platform reads the
  # blob itself and rejects a SAS URI ("cannot be imported from a SAS URI").
  source_uri         = local.blob_url
  os_type            = "Linux"
  hyper_v_generation = "V1"

  depends_on = [terraform_data.upload]
}

resource "azurerm_image" "this" {
  name                = "${var.image_name}-${local.vhd_hash}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  hyper_v_generation  = "V1"

  os_disk {
    managed_disk_id = azurerm_managed_disk.os.id
    os_type         = "Linux"
    os_state        = "Generalized"
    storage_type    = "Standard_LRS"
  }
}

resource "azurerm_public_ip" "this" {
  name                = "${var.vm_name}PublicIP"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_network_security_group" "this" {
  name                = "${var.vm_name}NSG"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location

  security_rule {
    name                       = "SSH"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.ssh_source_address
    destination_address_prefix = "*"
  }
}

resource "azurerm_virtual_network" "this" {
  name                = "${var.vm_name}VNet"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  address_space       = ["10.99.0.0/24"]
}

resource "azurerm_subnet" "this" {
  name                 = "default"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.99.0.0/24"]
}

resource "azurerm_network_interface" "this" {
  name                           = "${var.vm_name}VMNic"
  resource_group_name            = azurerm_resource_group.this.name
  location                       = azurerm_resource_group.this.location
  accelerated_networking_enabled = false

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.this.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.99.0.4"
    public_ip_address_id          = azurerm_public_ip.this.id
  }
}

resource "azurerm_network_interface_security_group_association" "this" {
  network_interface_id      = azurerm_network_interface.this.id
  network_security_group_id = azurerm_network_security_group.this.id
}

# Generation 1 (BIOS) on purpose: that is what the installer produces and what
# OpenBSD amd64 is happiest with on Hyper-V (hvs(4) + hvn(4)).
resource "azurerm_linux_virtual_machine" "this" {
  name                            = var.vm_name
  resource_group_name             = azurerm_resource_group.this.name
  location                        = azurerm_resource_group.this.location
  size                            = var.vm_size
  admin_username                  = var.admin_username
  network_interface_ids           = [azurerm_network_interface.this.id]
  disable_password_authentication = true

  source_image_id = azurerm_image.this.id

  admin_ssh_key {
    username   = var.admin_username
    public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
    disk_size_gb         = var.os_disk_size_gb
  }

  # Managed boot diagnostics: this is what feeds the serial console log, the only
  # way to see what waagent does on a custom image.
  boot_diagnostics {}
}
