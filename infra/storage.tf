resource "oci_core_volume" "prom" {
  availability_domain = var.availability_domain
  compartment_id      = var.compartment_ocid
  display_name        = "${var.name_prefix}-prom-vol"
  size_in_gbs         = var.prom_volume_gb
  vpus_per_gb         = 10
}

resource "oci_core_volume_attachment" "prom" {
  attachment_type = "paravirtualized"
  instance_id     = oci_core_instance.node.id
  volume_id       = oci_core_volume.prom.id
  device          = "/dev/oracleoci/oraclevdb"
}
