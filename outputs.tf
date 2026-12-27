output "containers" {
  description = "Conteneurs team-g"

  value = {
    for name, ct in proxmox_virtual_environment_container.team_g :
    name => {
      vmid = ct.vm_id
      node = ct.node_name
    }
  }
}