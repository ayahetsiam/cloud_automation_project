variable "proxmox_endpoint"  { type = string }
variable "container_storage" { type = string }
variable "ubuntu_template"   { type = string }
variable "public_ip"         { type = string }
variable "vlan_app"          { type = string }
variable "vlan_db"           { type = string }
variable "ssh_public_key"    { type = string }
variable "dns_servers" {
  type    = list(string)
  default = ["192.168.119.251", "192.168.119.252"]
}
