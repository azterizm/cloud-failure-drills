resource "oci_bastion_bastion" "cfd" {
  bastion_type                 = "STANDARD"
  compartment_id               = var.compartment_ocid
  name                         = "${replace(var.name_prefix, "-", "")}bastion"
  target_subnet_id             = oci_core_subnet.private.id
  client_cidr_block_allow_list = var.bastion_allowed_cidrs
  max_session_ttl_in_seconds   = 10800
}
