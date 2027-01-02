terraform {
  required_providers {
    proxmox = {
      source = "bpg/proxmox"
    }
  }
}
# Le jeton est lu dans la variable d'environnement PROXMOX_VE_API_TOKEN
provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = false
}
