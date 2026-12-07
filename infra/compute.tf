locals {
  ssh_pub_key = trimspace(var.ssh_public_key) != "" ? trimspace(var.ssh_public_key) : trimspace(file(pathexpand(var.ssh_public_key_path)))

  cloud_init_user_data = base64encode(join("\n", [
    "#!/usr/bin/env bash",
    "set -euxo pipefail",
    "",
    "# Dead-man's switch: auto-poweroff VM after deadman_minutes to cap trial credit burn.",
    "systemd-run --unit=cfd-deadman-poweroff --on-active=${var.deadman_minutes}m /sbin/poweroff",
    "",
    "# OCI Ubuntu images block non-22 ingress in iptables by default; allow internal VCN CIDR persistently.",
    "cat >/etc/systemd/system/cfd-vcn-firewall.service <<'EOF'",
    "[Unit]",
    "Description=Allow internal VCN ingress for k3s and Bastion port-forwarding",
    "After=network.target netfilter-persistent.service",
    "",
    "[Service]",
    "Type=oneshot",
    "ExecStart=/bin/sh -c 'iptables -C INPUT -s ${var.vcn_cidr} -j ACCEPT || iptables -I INPUT 1 -s ${var.vcn_cidr} -j ACCEPT'",
    "RemainAfterExit=yes",
    "",
    "[Install]",
    "WantedBy=multi-user.target",
    "EOF",
    "systemctl daemon-reload",
    "systemctl enable --now cfd-vcn-firewall.service",
    "",
    "# Wait for the paravirtualized 50 GB block volume and mount at k3s local-path storage.",
    "DEV=\"\"",
    "for _ in $(seq 1 90); do",
    "  if [[ -b /dev/oracleoci/oraclevdb ]]; then",
    "    DEV=\"/dev/oracleoci/oraclevdb\"",
    "    break",
    "  elif [[ -b /dev/sdb ]]; then",
    "    DEV=\"/dev/sdb\"",
    "    break",
    "  fi",
    "  sleep 2",
    "done",
    "if [[ -n \"$DEV\" ]]; then",
    "  if ! blkid \"$DEV\" >/dev/null 2>&1; then",
    "    mkfs.ext4 -F -L cfd-prom \"$DEV\"",
    "  fi",
    "  mkdir -p /var/lib/rancher/k3s/storage",
    "  if ! grep -q '/var/lib/rancher/k3s/storage' /etc/fstab; then",
    "    echo \"LABEL=cfd-prom /var/lib/rancher/k3s/storage ext4 defaults,nofail 0 2\" >> /etc/fstab",
    "  fi",
    "  mount /var/lib/rancher/k3s/storage",
    "fi",
    "",
    "# Pre-configure k3s Traefik with static NodePort 30080 and Prometheus metrics on :9100.",
    "mkdir -p /var/lib/rancher/k3s/server/manifests",
    "cat >/var/lib/rancher/k3s/server/manifests/traefik-config.yaml <<'EOF'",
    "apiVersion: helm.cattle.io/v1",
    "kind: HelmChartConfig",
    "metadata:",
    "  name: traefik",
    "  namespace: kube-system",
    "spec:",
    "  valuesContent: |-",
    "    ports:",
    "      web:",
    "        nodePort: 30080",
    "    metrics:",
    "      prometheus:",
    "        entryPoint: metrics",
    "        addInternalsLabels: true",
    "        addServicesLabels: true",
    "EOF",
    "",
    "if ! command -v curl >/dev/null 2>&1; then",
    "  export DEBIAN_FRONTEND=noninteractive",
    "  apt-get -o DPkg::Lock::Timeout=120 update",
    "  apt-get -o DPkg::Lock::Timeout=120 install -y curl",
    "fi",
    "",
    "curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC=\"server --tls-san 127.0.0.1 --write-kubeconfig-mode 644\" sh -",
    "",
    "for _ in $(seq 1 60); do",
    "  if k3s kubectl get nodes 2>/dev/null | grep -q \" Ready \"; then",
    "    break",
    "  fi",
    "  sleep 2",
    "done",
    "",
    "touch /var/lib/cfd-cloud-init.done",
    ""
  ]))
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = var.node_shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_instance" "node" {
  availability_domain = var.availability_domain
  compartment_id      = var.compartment_ocid
  display_name        = "${var.name_prefix}-node"
  shape               = var.node_shape

  shape_config {
    ocpus         = var.node_ocpus
    memory_in_gbs = var.node_memory_gb
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.private.id
    assign_public_ip = false
    display_name     = "${var.name_prefix}-node-vnic"
    hostname_label   = "cfdnode"
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = var.boot_volume_gb
  }

  metadata = {
    ssh_authorized_keys = local.ssh_pub_key
    user_data           = local.cloud_init_user_data
  }

  lifecycle {
    ignore_changes = [source_details[0].source_id]
  }
}
