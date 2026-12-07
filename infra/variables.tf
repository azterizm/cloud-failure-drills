variable "oci_profile" {
  type        = string
  description = "Profile name in ~/.oci/config."
  default     = "DEFAULT"
}

variable "compartment_ocid" {
  type        = string
  description = "OCI tenancy or compartment OCID for drill resources."

  validation {
    condition     = length(trimspace(var.compartment_ocid)) > 0
    error_message = "compartment_ocid must not be empty."
  }
}

variable "region" {
  type        = string
  description = "OCI region identifier."
  default     = "uk-london-1"
}

variable "availability_domain" {
  type        = string
  description = "OCI Availability Domain for drill compute and block storage."
  default     = "lwiN:UK-LONDON-1-AD-2"
}

variable "name_prefix" {
  type        = string
  description = "Resource name prefix (isolated from existing cv-* resources)."
  default     = "cfd"

  validation {
    condition     = var.name_prefix != "cv" && !startswith(var.name_prefix, "cv-")
    error_message = "name_prefix must not collide with existing cv-* resources."
  }
}

variable "vcn_display_name" {
  type        = string
  description = "Display name for the isolated drill VCN."
  default     = "cfd-vcn"

  validation {
    condition     = var.vcn_display_name != "cv-vcn"
    error_message = "vcn_display_name must never touch cv-vcn."
  }
}

variable "vcn_cidr" {
  type        = string
  description = "CIDR block for the isolated drill VCN."
  default     = "10.21.0.0/16"

  validation {
    condition     = var.vcn_cidr != "10.0.0.0/16"
    error_message = "vcn_cidr must not collide with cv-vcn (10.0.0.0/16)."
  }
}

variable "private_subnet_cidr" {
  type        = string
  description = "CIDR block for the private drill subnet."
  default     = "10.21.1.0/24"
}

variable "ssh_public_key_path" {
  type        = string
  description = "Path to SSH public key authorized on the drill VM."
  default     = "~/.ssh/cfd_bastion.pub"
}

variable "ssh_public_key" {
  type        = string
  description = "Optional inline SSH public key (overrides ssh_public_key_path when non-empty)."
  default     = ""
}

variable "bastion_allowed_cidrs" {
  type        = list(string)
  description = "Client CIDRs allowed to open OCI Bastion sessions."
  default     = ["0.0.0.0/0"]
}

variable "node_shape" {
  type        = string
  description = "OCI compute shape for the k3s node."
  default     = "VM.Standard.E5.Flex"
}

variable "node_ocpus" {
  type        = number
  description = "Node OCPUs (capped at 4)."
  default     = 2

  validation {
    condition     = var.node_ocpus >= 1 && var.node_ocpus <= 4
    error_message = "node_ocpus must be between 1 and 4."
  }
}

variable "node_memory_gb" {
  type        = number
  description = "Node memory in GB (capped at 32)."
  default     = 16

  validation {
    condition     = var.node_memory_gb >= 8 && var.node_memory_gb <= 32
    error_message = "node_memory_gb must be between 8 and 32."
  }
}

variable "boot_volume_gb" {
  type        = number
  description = "Boot volume size in GB."
  default     = 50

  validation {
    condition     = var.boot_volume_gb >= 50 && var.boot_volume_gb <= 100
    error_message = "boot_volume_gb must be between 50 and 100."
  }
}

variable "prom_volume_gb" {
  type        = number
  description = "Block volume size in GB for k3s local-path / Prometheus storage."
  default     = 50

  validation {
    condition     = var.prom_volume_gb >= 50 && var.prom_volume_gb <= 100
    error_message = "prom_volume_gb must be between 50 and 100."
  }
}

variable "deadman_minutes" {
  type        = number
  description = "Auto-poweroff timer scheduled via systemd-run on VM boot."
  default     = 90

  validation {
    condition     = var.deadman_minutes >= 15 && var.deadman_minutes <= 180
    error_message = "deadman_minutes must be between 15 and 180."
  }
}
