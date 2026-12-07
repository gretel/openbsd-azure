output "resource_group" {
  value = azurerm_resource_group.this.name
}

output "public_ip" {
  value = azurerm_public_ip.this.ip_address
}

output "ssh_command" {
  value = "ssh -i ${trimsuffix(pathexpand(var.ssh_public_key_path), ".pub")} ${var.admin_username}@${azurerm_public_ip.this.ip_address}"
}

output "boot_log" {
  value = "az vm boot-diagnostics get-boot-log -g ${azurerm_resource_group.this.name} -n ${var.vm_name}"
}

output "vm_size" {
  value = azurerm_linux_virtual_machine.this.size
}

output "location" {
  value = azurerm_resource_group.this.location
}
