output "containers" {
  value = { for k, ct in proxmox_virtual_environment_container.ct :
    k => { vmid = ct.vm_id, node = ct.node_name } }
}
