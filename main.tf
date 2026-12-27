locals {
  containers = {
    team-g-loadbalancer_01 = {
      vmid     = 2690
      node     = "sc-pm-03"
      cores    = 1
      memory   = 512
      disk     = 4
      role     = "lb"
      hostname = "team-g-loadbalancer-01"
    }

    team-g-loadbalancer_02 = {
      hostname = "team-g-loadbalancer-02"
      vmid     = 2691
      node     = "sc-pm-04"
      cores    = 1
      memory   = 512
      disk     = 4
      role     = "lb"
    }

    team-g-wordpress-01 = {
      vmid     = 2692
      node     = "sc-pm-03"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "wp"
      hostname = "team-g-wordpress-01"
    }

    team-g-wordpress-02 = {
      vmid     = 2693
      node     = "sc-pm-04"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "wp"
      hostname = "team-g-wordpress-02"
    }

    team-g-wordpress-03 = {
      vmid     = 2694
      node     = "sc-pm-05"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "wp"
      hostname = "team-g-wordpress-03"
    }

    team-g-datastore-01 = {
      vmid     = 2695
      node     = "sc-pm-03"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "db"
      hostname = "team-g-datastore-01"
    }

    team-g-datastore-02 = {
      vmid     = 2696
      node     = "sc-pm-04"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "db"
      hostname = "team-g-datastore-02"
    }

    team-g-datastore-03 = {
      vmid     = 2697
      node     = "sc-pm-05"
      cores    = 2
      memory   = 2048
      disk     = 10
      role     = "db"
      hostname = "team-g-datastore-03"
    }
  }

  containers_to_create = {
    for name, container in local.containers :
    name => container
    if !contains(var.container_ids_to_skip, container.vmid)
  }
}


resource "proxmox_virtual_environment_container" "team_g" {
  for_each = local.containers_to_create

  lifecycle {
    precondition {
      condition = length(distinct([
        for container in values(local.containers) : container.vmid
      ])) == length(local.containers)
      error_message = "Chaque conteneur doit avoir un VMID unique dans la configuration."
    }
  }

  node_name    = each.value.node
  vm_id        = each.value.vmid
  description  = "team-g - ${each.value.role}"
  unprivileged = true
  started      = true

  cpu {
    cores = each.value.cores
  }

  memory {
    dedicated = each.value.memory
  }

  disk {
    datastore_id = var.container_storage
    size         = each.value.disk
  }

  operating_system {
    template_file_id = var.ubuntu_template
    type             = "ubuntu"
  }

  initialization {
    hostname = each.value.hostname

    user_account {
      password = "teamg"
    }
  }

  dynamic "network_interface" {
    for_each = each.value.role == "db" ? [var.vnet_db] : [var.vnet_app]

    content {
      name   = "eth0"
      bridge = network_interface.value
    }
  }

  dynamic "network_interface" {
    for_each = each.value.role == "wp" ? [var.vnet_db] : []

    content {
      name   = "eth1"
      bridge = network_interface.value
    }
  }
}