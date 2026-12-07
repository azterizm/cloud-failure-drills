# Isolated drill VCN: strictly private subnet with NAT GW + Bastion.
# No Internet Gateway is created (tenancy IGW quota = 1, reserved for cv-vcn).

resource "oci_core_vcn" "cfd" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = [var.vcn_cidr]
  display_name   = var.vcn_display_name
  dns_label      = "cfdvcn"
}

resource "oci_core_nat_gateway" "cfd" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.cfd.id
  display_name   = "${var.name_prefix}-natgw"
}

resource "oci_core_route_table" "private" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.cfd.id
  display_name   = "${var.name_prefix}-private-rt"

  route_rules {
    description       = "Outbound package and image pulls via NAT Gateway"
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.cfd.id
  }
}

resource "oci_core_security_list" "private" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.cfd.id
  display_name   = "${var.name_prefix}-private-sl"

  egress_security_rules {
    description = "Allow all outbound from private drill subnet"
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }

  ingress_security_rules {
    description = "Allow internal VCN traffic (Bastion SSH :22, k3s :6443, NodePorts 30000-32767)"
    source      = var.vcn_cidr
    protocol    = "all"
    stateless   = false
  }

  ingress_security_rules {
    description = "Allow Path MTU Discovery (ICMP type 3 code 4)"
    source      = "0.0.0.0/0"
    protocol    = "1"
    stateless   = false

    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "private" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.cfd.id
  cidr_block                 = var.private_subnet_cidr
  display_name               = "${var.name_prefix}-private-subnet"
  dns_label                  = "cfdpriv"
  route_table_id             = oci_core_route_table.private.id
  security_list_ids          = [oci_core_security_list.private.id]
  prohibit_public_ip_on_vnic = true
  prohibit_internet_ingress  = true
}
