locals {
  pub = "vmbr0"
  app = var.vlan_app
  db  = var.vlan_db
  containers = {
    lb  = { vmid = 2681, node = "sc-pm-03", role = "lb", cores = 1, memory = 512, disk = 4,
            nics = [
              { bridge = local.pub, ip = var.public_ip,  gw = "192.168.119.254" },
              { bridge = local.app, ip = "10.35.0.1/24", gw = null },
              { bridge = local.db,  ip = "10.36.0.1/24", gw = null } ] }
    wp1 = { vmid = 2682, node = "sc-pm-03", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.11/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.11/24", gw = null } ] }
    wp2 = { vmid = 2683, node = "sc-pm-04", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.12/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.12/24", gw = null } ] }
    wp3 = { vmid = 2684, node = "sc-pm-05", role = "wp", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.app, ip = "10.35.0.13/24", gw = "10.35.0.1" },
                     { bridge = local.db,  ip = "10.36.0.13/24", gw = null } ] }
    db1 = { vmid = 2685, node = "sc-pm-03", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.21/24", gw = "10.36.0.1" } ] }
    db2 = { vmid = 2686, node = "sc-pm-04", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.22/24", gw = "10.36.0.1" } ] }
    db3 = { vmid = 2687, node = "sc-pm-05", role = "db", cores = 2, memory = 2048, disk = 10,
            nics = [ { bridge = local.db, ip = "10.36.0.23/24", gw = "10.36.0.1" } ] }
  }
}
resource "proxmox_virtual_environment_container" "ct" {
  for_each      = local.containers
  node_name     = each.value.node
  vm_id         = each.value.vmid
  pool_id       = "p-team-g"
  description   = "Quincaillerie - ${each.value.role}"
  tags          = sort(["team-g", "task6", each.value.role])
  unprivileged  = true
  started       = true
  start_on_boot = true
  features { nesting = true }
  cpu      { cores = each.value.cores }
  memory   { dedicated = each.value.memory }
  disk {
    datastore_id = var.container_storage
    size         = each.value.disk
  }
  operating_system {
    template_file_id = var.ubuntu_template
    type             = "ubuntu"
  }
  initialization {
    hostname = format("team-g-lxc-%02d", each.value.vmid - 2600)
    dns { servers = var.dns_servers }
    dynamic "ip_config" {
      for_each = each.value.nics
      content {
        ipv4 {
          address = ip_config.value.ip
          gateway = ip_config.value.gw
        }
      }
    }
    user_account { keys = [trimspace(file(var.ssh_public_key))] }
  }
  dynamic "network_interface" {
    for_each = each.value.nics
    content {
      name   = "eth${network_interface.key}"
      bridge = network_interface.value.bridge
    }
  }
}
