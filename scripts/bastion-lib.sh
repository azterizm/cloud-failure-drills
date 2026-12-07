#!/usr/bin/env bash
# Reusable OCI Bastion port-forwarding helpers.

oci_cmd() {
  oci --profile "${OCI_PROFILE:-DEFAULT}" "$@"
}

create_bastion_session() {
  local bastion_id="$1"
  local name="$2"
  local target_ip="$3"
  local target_port="${4:-22}"
  local ssh_pub_key="${5:-${SSH_KEY_PATH:-$HOME/.ssh/cfd_bastion}.pub}"
  local sid

  sid="$(oci_cmd bastion session list \
    --bastion-id "$bastion_id" \
    --session-lifecycle-state ACTIVE \
    --display-name "$name" \
    --query 'data[0].id' \
    --raw-output 2>/dev/null || true)"
  if [[ -n "$sid" && "$sid" != "null" ]]; then
    echo "$sid"
    return 0
  fi

  sid="$(oci_cmd bastion session create-port-forwarding \
    --bastion-id "$bastion_id" \
    --display-name "$name" \
    --session-ttl 10800 \
    --ssh-public-key-file "$ssh_pub_key" \
    --target-private-ip "$target_ip" \
    --target-port "$target_port" \
    --wait-for-state SUCCEEDED \
    --wait-interval-seconds 5 \
    --query 'data.resources[0].identifier' \
    --raw-output)"
  sleep 4
  echo "$sid"
}

wait_local_port() {
  local port="$1"
  local tries="${2:-20}"
  python3 - "$port" "$tries" <<'PY'
import socket, sys, time
port = int(sys.argv[1])
tries = int(sys.argv[2])
for _ in range(tries):
    s = socket.socket()
    s.settimeout(0.5)
    try:
        s.connect(("127.0.0.1", port))
        s.close()
        sys.exit(0)
    except OSError:
        s.close()
        time.sleep(0.5)
sys.exit(1)
PY
}

start_bastion_forward() {
  local local_port="$1"
  local target_ip="$2"
  local target_port="$3"
  local session_id="$4"
  local region="$5"
  local ssh_key="${6:-${SSH_KEY_PATH:-$HOME/.ssh/cfd_bastion}}"
  local pid_var="$7"
  local pid=""

  for attempt in $(seq 1 6); do
    ssh -N -L "127.0.0.1:${local_port}:${target_ip}:${target_port}" \
      -i "$ssh_key" \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR \
      -o ServerAliveInterval=15 \
      -o ServerAliveCountMax=4 \
      -o ExitOnForwardFailure=yes \
      "${session_id}@host.bastion.${region}.oci.oraclecloud.com" &
    pid=$!
    for _ in $(seq 1 20); do
      if ! kill -0 "$pid" 2>/dev/null; then
        break
      fi
      if wait_local_port "$local_port" 1; then
        eval "$pid_var=$pid"
        return 0
      fi
      sleep 0.5
    done
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    echo "Retrying Bastion tunnel ${local_port}->${target_ip}:${target_port} (attempt $attempt/6)..." >&2
    sleep 3
  done

  echo "ERROR: failed to establish Bastion tunnel to ${target_ip}:${target_port}" >&2
  return 1
}
