#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

LABEL="${LABEL:-run}"
RATE="${RATE:-50}"
DURATION="${DURATION:-90s}"
BASE_URL="${BASE_URL:-http://127.0.0.1:8080}"
LEAK_PROBE="${LEAK_PROBE:-1}"
OUT="results/${LABEL}.json"

mkdir -p results

PROBE_PID=""
cleanup() {
  if [[ -n "$PROBE_PID" ]] && kill -0 "$PROBE_PID" 2>/dev/null; then
    kill "$PROBE_PID" 2>/dev/null || true
    wait "$PROBE_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

if [[ "$LEAK_PROBE" == "1" ]]; then
  (
    saw_200=0
    while true; do
      code="$(curl -s -o /dev/null -w '%{http_code}' -m 3 -X POST "${BASE_URL}/admin/leak" || echo 000)"
      if [[ "$code" == "200" ]]; then
        saw_200=1
      elif [[ "$saw_200" -eq 1 && "$code" != "403" ]]; then
        # OOM kill triggered during allocation; stop probing so replacement recovers cleanly.
        break
      fi
      sleep 1.5
    done
  ) &
  PROBE_PID=$!
fi

BASE_URL="$BASE_URL" RATE="$RATE" DURATION="$DURATION" SUMMARY_OUT="$OUT" \
  k6 run --quiet scripts/k6.js
