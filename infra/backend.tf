# Single-operator remote state in OCI Object Storage (S3 compatibility API).
# No state locking is configured; documented as a single-operator lab tradeoff in README.md.
terraform {
  backend "s3" {
    bucket                      = "cfd-tfstate"
    key                         = "cloud-failure-drills/terraform.tfstate"
    region                      = "uk-london-1"
    skip_region_validation      = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
  }
}
