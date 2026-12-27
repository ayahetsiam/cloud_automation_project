variable "proxmox_endpoint" {
  description = "Adresse de l'API Proxmox"
  type        = string
}

variable "container_storage" {
  description = "Stockage des disques LXC"
  type        = string
  default     = "local-lvm"
}

variable "ubuntu_template" {
  description = "Template Ubuntu 24.04"
  type        = string
  default     = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}

variable "vnet_app" {
  description = "Nom du VNet applicatif VLAN 35"
  type        = string
}

variable "vnet_db" {
  description = "Nom du VNet base de donnees VLAN 36"
  type        = string
}

variable "container_ids_to_skip" {
  description = "VMID deja utilises a ignorer lors de la creation des conteneurs"
  type        = list(number)
  default     = []
}

variable "ssh_public_key_path" {
  description = "Chemin vers la cle SSH publique a installer sur les nouveaux conteneurs"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}