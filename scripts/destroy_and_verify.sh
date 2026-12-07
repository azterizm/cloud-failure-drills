#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="$ROOT_DIR/infra"
OCI_PROFILE="${OCI_PROFILE:-DEFAULT}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)
      OCI_PROFILE="$2"
      shift 2
      ;;
    -h|--help)
      cat <<'EOF'
Usage: destroy_and_verify.sh [--profile DEFAULT]

Stops local Bastion tunnels, detaches any live cfd-* block volume attachments,
runs terraform destroy -auto-approve, and verifies 0 cfd-* drill resources remain
while cv-a1 and cv-vcn stay intact.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

oci_cmd() {
  oci --profile "$OCI_PROFILE" "$@"
}

read_cfg_val() {
  local key="$1"
  python3 - "$HOME/.oci/config" "$OCI_PROFILE" "$key" <<'PY'
import configparser, sys
cp = configparser.ConfigParser()
cp.read(sys.argv[1])
sec = sys.argv[2]
print(cp[sec].get(sys.argv[3], ""))
PY
}

if [[ -f "$HOME/.oci/cfd-s3.env" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/.oci/cfd-s3.env"
fi

TENANCY="${OCI_TENANCY_OCID:-$(read_cfg_val tenancy)}"

if [[ -x "$ROOT_DIR/scripts/tunnels.sh" ]]; then
  "$ROOT_DIR/scripts/tunnels.sh" stop >/dev/null 2>&1 || true
fi

echo "=== Step 1: Detaching any live volume attachments on cfd-node ==="
NODE_IDS="$(oci_cmd compute instance list --compartment-id "$TENANCY" --query 'data[?"display-name"==`cfd-node` && "lifecycle-state"!=`TERMINATED`].id' --output json | jq -r '.[] // empty')"
for INST_ID in $NODE_IDS; do
  ATT_IDS="$(oci_cmd compute volume-attachment list --compartment-id "$TENANCY" --instance-id "$INST_ID" --all --query 'data[?"lifecycle-state"==`ATTACHED`].id' --output json | jq -r '.[] // empty')"
  for AID in $ATT_IDS; do
    echo "Detaching volume attachment..."
    oci_cmd compute volume-attachment detach --volume-attachment-id "$AID" --force --wait-for-state SUCCEEDED --wait-interval-seconds 2 </dev/null >/dev/null || true
  done
done

echo "=== Step 2: Running terraform destroy -auto-approve ==="
terraform -chdir="$TF_DIR" destroy -auto-approve -no-color

echo "=== Step 3: Post-teardown verification ==="
INST_CNT="$(oci_cmd compute instance list --compartment-id "$TENANCY" --query 'length(data[?starts_with("display-name", `cfd-`) && "lifecycle-state"!=`TERMINATED`])')"
VOL_CNT="$(oci_cmd bv volume list --compartment-id "$TENANCY" --all --query 'length(data[?starts_with("display-name", `cfd-`) && "lifecycle-state"!=`TERMINATED`])')"
BAST_CNT="$(oci_cmd bastion bastion list --compartment-id "$TENANCY" --all --query 'length(data[?starts_with(name, `cfd`) && "lifecycle-state"!=`DELETED`])')"
VCN_CNT="$(oci_cmd network vcn list --compartment-id "$TENANCY" --query 'length(data[?starts_with("display-name", `cfd-`) && "lifecycle-state"!=`TERMINATED`])')"

echo "Remaining drill resources: instances=${INST_CNT:-0} volumes=${VOL_CNT:-0} bastions=${BAST_CNT:-0} vcns=${VCN_CNT:-0}"

CV_A1_STATE="$(oci_cmd compute instance list --compartment-id "$TENANCY" --query 'data[?"display-name"==`cv-a1` && "lifecycle-state"!=`TERMINATED`]."lifecycle-state" | [0]' --raw-output)"
CV_VCN_STATE="$(oci_cmd network vcn list --compartment-id "$TENANCY" --query 'data[?"display-name"==`cv-vcn`]."lifecycle-state" | [0]' --raw-output)"
echo "Baseline intact check: cv-a1=${CV_A1_STATE:-MISSING} cv-vcn=${CV_VCN_STATE:-MISSING}"

FAIL=0
for val in "${INST_CNT:-0}" "${VOL_CNT:-0}" "${BAST_CNT:-0}" "${VCN_CNT:-0}"; do
  if [[ "$val" -ne 0 ]]; then
    FAIL=1
  fi
done
if [[ "${CV_A1_STATE:-}" != "RUNNING" || "${CV_VCN_STATE:-}" != "AVAILABLE" ]]; then
  echo "ERROR: Baseline cv-a1 / cv-vcn verification failed!" >&2
  FAIL=1
fi

if [[ "$FAIL" -ne 0 ]]; then
  echo "FAIL: Teardown verification did not achieve zero drill resources." >&2
  exit 1
fi

echo "PASS: 0 drill resources remain and cv-a1 + cv-vcn are untouched."
