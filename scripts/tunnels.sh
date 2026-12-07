#!/usr/bin/env bash
# Open local Bastion port-forwards to the private k3s node:
#   22022 -> SSH (22)
#   6443  -> k3s API (6443)
#   8080  -> Traefik / answer-check service (NodePort 30080)
#   3000  -> Grafana (NodePort 30030)
#   9090  -> Prometheus (NodePort 30090)
#
# Usage:
#   scripts/tunnels.sh start [--bg]   # starts tunnels and fetches .kube/config
#   scripts/tunnels.sh stop           # stops background tunnels
#   scripts/tunnels.sh status         # prints active PIDs and listening ports
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="$ROOT_DIR/infra"
STATE_DIR="$ROOT_DIR/.kube"
PID_FILE="$STATE_DIR/tunnels.pids"
OCI_PROFILE="${OCI_PROFILE:-DEFAULT}"
SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/cfd_bastion}"

# shellcheck source=scripts/bastion-lib.sh
source "$ROOT_DIR/scripts/bastion-lib.sh"

stop_tunnels() {
  if [[ -f "$PID_FILE" ]]; then
    while read -r pid; do
      if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
      fi
    done <"$PID_FILE"
    rm -f "$PID_FILE"
  fi
  echo "Bastion tunnels stopped."
}

status_tunnels() {
  if [[ ! -f "$PID_FILE" ]]; then
    echo "No tunnel PID file found."
    return 1
  fi
  local alive=0
  while read -r pid; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      echo "PID $pid: running"
      alive=$((alive + 1))
    else
      echo "PID ${pid:-?}: dead"
    fi
  done <"$PID_FILE"
  [[ "$alive" -ge 2 ]]
}

CMD="${1:-start}"
BG=0
if [[ "${2:-}" == "--bg" ]]; then
  BG=1
fi

case "$CMD" in
  stop)
    stop_tunnels
    exit 0
    ;;
  status)
    status_tunnels
    exit $?
    ;;
  start)
    ;;
  *)
    echo "Usage: $0 {start [--bg]|stop|status}" >&2
    exit 1
    ;;
esac

if [[ -f "$HOME/.oci/cfd-s3.env" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/.oci/cfd-s3.env"
fi

stop_tunnels >/dev/null 2>&1 || true
mkdir -p "$STATE_DIR"

TF_OUT="$(terraform -chdir="$TF_DIR" output -json)"
REGION="$(echo "$TF_OUT" | jq -r '.region.value')"
BASTION_ID="$(echo "$TF_OUT" | jq -r '.bastion_id.value')"
NODE_IP="$(echo "$TF_OUT" | jq -r '.node_private_ip.value')"

SESSION_ID="$(create_bastion_session "$BASTION_ID" "cfd-ssh" "$NODE_IP" 22 "${SSH_KEY_PATH}.pub")"

BASTION_PID=""
start_bastion_forward 22022 "$NODE_IP" 22 "$SESSION_ID" "$REGION" "$SSH_KEY_PATH" BASTION_PID

SSH_OPTS=(
  -i "$SSH_KEY_PATH"
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR
  -o ServerAliveInterval=15
  -o ServerAliveCountMax=4
  -o ExitOnForwardFailure=yes
)

# Wait until sshd on the node answers via the Bastion forward.
for _ in $(seq 1 30); do
  if ssh "${SSH_OPTS[@]}" -p 22022 "ubuntu@127.0.0.1" "true" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

# Multiplex k3s (6443), Traefik/app (8080->30080), Grafana (3000->30030), Prometheus (9090->30090).
ssh "${SSH_OPTS[@]}" -N -p 22022 \
  -L 127.0.0.1:6443:127.0.0.1:6443 \
  -L 127.0.0.1:8080:127.0.0.1:30080 \
  -L 127.0.0.1:3000:127.0.0.1:30030 \
  -L 127.0.0.1:9090:127.0.0.1:30090 \
  "ubuntu@127.0.0.1" &
MUX_PID=$!

wait_local_port 6443 20
printf "%s\n%s\n" "$BASTION_PID" "$MUX_PID" >"$PID_FILE"

# Fetch kubeconfig if k3s is installed.
if ssh "${SSH_OPTS[@]}" -p 22022 "ubuntu@127.0.0.1" "test -f /etc/rancher/k3s/k3s.yaml" 2>/dev/null; then
  ssh "${SSH_OPTS[@]}" -p 22022 "ubuntu@127.0.0.1" "cat /etc/rancher/k3s/k3s.yaml" \
    | sed 's|https://127.0.0.1:6443|https://127.0.0.1:6443|g' >"$STATE_DIR/config"
  chmod 600 "$STATE_DIR/config"
fi

echo "Bastion tunnels active: 22022(ssh), 6443(k3s), 8080(svc), 3000(grafana), 9090(prom)"
echo "KUBECONFIG=$STATE_DIR/config"

if [[ "$BG" -eq 1 ]]; then
  exit 0
fi

trap 'stop_tunnels; exit 0' INT TERM
wait "$MUX_PID"
