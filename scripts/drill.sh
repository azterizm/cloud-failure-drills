#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export KUBECONFIG="${KUBECONFIG:-$ROOT_DIR/.kube/config}"
PROM_URL="${PROM_URL:-http://127.0.0.1:9090}"
BASE_URL="${BASE_URL:-http://127.0.0.1:8080}"
RATE="${RATE:-50}"
DURATION="${DURATION:-90s}"
LEAK_AT="${LEAK_AT:-38}"
DRILL_OUT="${DRILL_OUT:-results/drill-oom.json}"
K6_LABEL="${K6_LABEL:-drill-oom-k6}"

mkdir -p results

echo "=== Pre-check: LEAK=0, 0 restarts, alerts inactive ==="
LEAK_VAL="$(kubectl -n drills get deploy/answer-check -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="LEAK")].value}')"
if [[ "${LEAK_VAL:-0}" != "0" ]]; then
  echo "ERROR: LEAK is '$LEAK_VAL', expected '0'. Reset deployment before running drill." >&2
  exit 1
fi
RESTARTS="$(kubectl -n drills get pods -l app=answer-check -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}')"
if [[ "${RESTARTS:-0}" -ne 0 ]]; then
  echo "ERROR: pod restartCount is $RESTARTS, expected 0. Rollout restart first." >&2
  exit 1
fi
FIRING="$(curl -fsS "${PROM_URL}/api/v1/query" --data-urlencode 'query=ALERTS{alertname=~"AnswerCheck.*",alertstate="firing"}' | jq '.data.result | length')"
if [[ "${FIRING:-0}" -ne 0 ]]; then
  echo "ERROR: $FIRING AnswerCheck alerts are still firing; wait until inactive." >&2
  exit 1
fi

T_START_EPOCH="$(date -u +%s)"
T_START_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "=== Starting k6 (${RATE} req/s for ${DURATION}) at ${T_START_ISO} ==="

LABEL="$K6_LABEL" RATE="$RATE" DURATION="$DURATION" BASE_URL="$BASE_URL" LEAK_PROBE=1 \
  "$ROOT_DIR/scripts/k6-run.sh" &
K6_PID=$!

sleep "$LEAK_AT"
T_LEAK_EPOCH="$(date -u +%s)"
T_LEAK_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "=== Flipping LEAK=1 at t=+$((T_LEAK_EPOCH - T_START_EPOCH))s (${T_LEAK_ISO}) ==="
kubectl -n drills set env deploy/answer-check LEAK=1 >/dev/null

T_ALERT_EPOCH=""
T_ALERT_ISO=""
ALERT_NAMES="[]"
T_OOM_ISO=""
T_READY_ISO=""

# Poll Prometheus alerts and pod status until k6 finishes (plus brief tail if needed).
for _ in $(seq 1 90); do
  if [[ -z "$T_ALERT_EPOCH" ]]; then
    ALERT_JSON="$(curl -fsS "${PROM_URL}/api/v1/query" --data-urlencode 'query=ALERTS{alertname=~"AnswerCheck.*",alertstate="firing"}' 2>/dev/null || echo '{"data":{"result":[]}}')"
    CNT="$(echo "$ALERT_JSON" | jq '.data.result | length')"
    if [[ "${CNT:-0}" -gt 0 ]]; then
      T_ALERT_EPOCH="$(date -u +%s)"
      T_ALERT_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      ALERT_NAMES="$(echo "$ALERT_JSON" | jq -c '[.data.result[].metric.alertname] | unique')"
      echo "=== Alert firing at ${T_ALERT_ISO}: ${ALERT_NAMES} ==="
    fi
  fi

  POD_JSON="$(kubectl -n drills get pods -l app=answer-check -o json 2>/dev/null || echo '{"items":[]}')"
  OOM_CAND="$(echo "$POD_JSON" | jq -r '[.items[].status.containerStatuses[]? | select(.lastState.terminated.reason=="OOMKilled") | .lastState.terminated.finishedAt] | .[0] // empty')"
  if [[ -n "$OOM_CAND" ]]; then
    T_OOM_ISO="$OOM_CAND"
    READY_CAND="$(echo "$POD_JSON" | jq -r '[.items[] | select(any(.status.containerStatuses[]?; .lastState.terminated.reason=="OOMKilled")) | .status.conditions[]? | select(.type=="Ready" and .status=="True") | .lastTransitionTime] | .[0] // empty')"
    if [[ -n "$READY_CAND" ]]; then
      T_READY_ISO="$READY_CAND"
    fi
  fi

  if ! kill -0 "$K6_PID" 2>/dev/null && [[ -n "$T_ALERT_EPOCH" && -n "$T_READY_ISO" ]]; then
    break
  fi
  sleep 1
done

wait "$K6_PID"

K6_FILE="results/${K6_LABEL}.json"
POD_JSON="$(kubectl -n drills get pods -l app=answer-check -o json)"
FINAL_RESTARTS="$(echo "$POD_JSON" | jq '[.items[].status.containerStatuses[]?.restartCount] | max // 0')"

python3 - "$DRILL_OUT" "$K6_FILE" "$T_START_ISO" "$T_LEAK_ISO" "${T_OOM_ISO:-}" "${T_ALERT_ISO:-}" "${T_READY_ISO:-}" "$ALERT_NAMES" "$FINAL_RESTARTS" <<'PY'
import json, sys
from datetime import datetime, timezone

out_path, k6_path, t_start, t_leak, t_oom, t_alert, t_ready, alerts_json, restarts_s = sys.argv[1:]

def parse_iso(s):
    if not s:
        return None
    return datetime.fromisoformat(s.replace("Z", "+00:00"))

dt_leak = parse_iso(t_leak)
dt_oom = parse_iso(t_oom)
dt_alert = parse_iso(t_alert)
dt_ready = parse_iso(t_ready)

mttd_raw = (dt_alert - dt_oom).total_seconds() if (dt_alert and dt_oom) else None
mttd_from_leak = (dt_alert - dt_leak).total_seconds() if (dt_alert and dt_leak) else None
mttd_nearest_15 = int(round(mttd_raw / 15.0) * 15) if mttd_raw is not None else None
mttr_s = round((dt_ready - dt_oom).total_seconds(), 2) if (dt_ready and dt_oom) else None

with open(k6_path) as f:
    k6 = json.load(f)

reqs = int(k6["metrics"]["http_reqs"]["values"]["count"])
fail_rate = float(k6["metrics"]["http_req_failed"]["values"]["rate"])
failed = int(round(reqs * fail_rate))
p95 = round(float(k6["metrics"]["http_req_duration"]["values"]["p(95)"]), 2)
p99 = round(float(k6["metrics"]["http_req_duration"]["values"]["p(99)"]), 2)

summary = {
    "t_start": t_start,
    "t_leak": t_leak,
    "t_oom": t_oom or None,
    "t_alert": t_alert or None,
    "t_ready": t_ready or None,
    "alerts_fired": json.loads(alerts_json),
    "mttd_from_oom_seconds": round(mttd_raw, 2) if mttd_raw is not None else None,
    "mttd_from_leak_seconds": round(mttd_from_leak, 2) if mttd_from_leak is not None else None,
    "mttd_nearest_15s": mttd_nearest_15,
    "mttr_seconds": mttr_s,
    "restarts": int(restarts_s),
    "k6": {
        "file": k6_path,
        "requests": reqs,
        "failed": failed,
        "failed_pct": round(fail_rate * 100, 4),
        "p95_ms": p95,
        "p99_ms": p99,
    },
}

with open(out_path, "w") as f:
    json.dump(summary, f, indent=2)
    f.write("\n")

print(json.dumps(summary, indent=2))
PY
