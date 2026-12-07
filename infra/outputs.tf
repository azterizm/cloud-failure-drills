output "region" {
  value = var.region
}

output "availability_domain" {
  value = var.availability_domain
}

output "vcn_id" {
  value = oci_core_vcn.cfd.id
}

output "private_subnet_id" {
  value = oci_core_subnet.private.id
}

output "bastion_id" {
  value = oci_bastion_bastion.cfd.id
}

output "node_instance_id" {
  value = oci_core_instance.node.id
}

output "node_private_ip" {
  value = oci_core_instance.node.private_ip
}

output "node_shape" {
  value = oci_core_instance.node.shape
}

output "prom_volume_id" {
  value = oci_core_volume.prom.id
}
