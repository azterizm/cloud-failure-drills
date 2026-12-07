# Results — `cloud-failure-drills`

All measurements below were captured on a single disposable OCI `VM.Standard.E5.Flex` node (2 OCPU, 16 GB RAM, `uk-london-1`, `UK-LONDON-1-AD-2`) running `k3s v1.37.3+k3s1` inside a private subnet (`10.21.1.0/24`) behind an OCI Bastion, with zero internet-facing ports.

## Evidence Ledger

| Claim | Measured Value | Committed Artefact |
| :--- | :--- | :--- |
| Initial Terraform apply | `9 added, 0 changed, 0 destroyed` | [apply.txt](apply.txt) |
| Idempotent second plan | `No changes. Your infrastructure matches the configuration.` | [plan-2.txt](plan-2.txt) |
| Morning 1 teardown verification | `instances=0 volumes=0 bastions=0 vcns=0`; `cv-a1=RUNNING`, `cv-vcn=AVAILABLE` | [destroy-verify-m1.txt](destroy-verify-m1.txt) |
| Private `k3s` node Ready | `cfdnode Ready v1.37.3+k3s1` (`10.21.1.220`, external `<none>`) | [nodes.txt](nodes.txt) |
| CI deploy over Bastion (`apply.yml`) | Green end-to-end (`1m37s`, tag `v0.1.0`) | [Run 47746418418](https://github.com/azterizm/cloud-failure-drills/actions/runs/47746418418) |
| Baseline (`LEAK=0`, 50 RPS, 90s) | `4,501` requests, `0` failed (`0.00%`), `p95 = 154.6 ms`, `p99 = 193.4 ms` | [baseline.json](baseline.json) |
| Committed OOM drill (Run 2) | `4,481` requests, `236` failed (`5.27%`), `p95 = 154.6 ms`, `p99 = 294.3 ms` | [drill-oom-k6.json](drill-oom-k6.json), [drill-oom.json](drill-oom.json) |
| MTTD (nearest 15 s) | **`15 s`** (raw `9.0 s` from `t_oom` at 15s Prometheus eval, `for: 0s`) | [drill-oom.json](drill-oom.json) |
| MTTR & container restarts | **`4.0 s`** (`t_oom` to pod `Ready`), **`1`** restart (`OOMKilled` at `192Mi`) | [drill-oom.json](drill-oom.json) |
| Live Loom take (`loom-live`) | `4,479` requests, `248` failed (`5.54%`), `p95 = 298.0 ms`, `p99 = 410.6 ms` ([Loom](https://www.loom.com/share/5bf6e97ef86543c6be882fcfee3d3b2c)) | [loom-live.json](loom-live.json) |
| Final same-day teardown (`7 Dec 2026`) | `instances=0 volumes=0 bastions=0 vcns=0`; `cv-a1=RUNNING`, `cv-vcn=AVAILABLE`; CI key, S3 key, OCIR token, state bucket, and GitHub Secrets deleted | [destroy-verify.txt](destroy-verify.txt) |

## Reproducibility: Two OOM Drill Runs

Both runs sent `50 req/s` for `90 s` against `POST /check` and flipped `LEAK=1` at `t = +38 s` while probing `/admin/leak` (`64 MiB` page-touched buffer per call against a `192Mi` memory limit):

| Run | Requests | Failed | Failed % | `p95` | `p99` | `t_oom` → `t_ready` (MTTR) | `t_oom` → `t_alert` (raw) | MTTD (nearest 15 s) | Restarts | Alerts Fired |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| Baseline (`LEAK=0`) | 4,501 | 0 | 0.00% | 154.6 ms | 193.4 ms | — | — | — | 0 | None |
| Drill Run 1 | 4,484 | 246 | 5.49% | 154.8 ms | 282.3 ms | 4.0 s | 9.0 s | 15 s | 1 | `AnswerCheckHigh5xxRate`, `AnswerCheckPodRestarted` |
| Drill Run 2 (committed) | 4,481 | 236 | 5.27% | 154.6 ms | 294.3 ms | 4.0 s | 9.0 s | 15 s | 1 | `AnswerCheckHigh5xxRate`, `AnswerCheckPodRestarted` |
| Live Loom take (`loom-live`) | 4,479 | 248 | 5.54% | 298.0 ms | 410.6 ms | — | — | — | — | Recorded live on [Loom](https://www.loom.com/share/5bf6e97ef86543c6be882fcfee3d3b2c) |

## Caveats and Scope

- **Alert precision:** Prometheus scrapes every `5 s` and evaluates rules every `15 s` with `for: 0s`. MTTD cannot be measured more finely than the `15 s` evaluation loop, so MTTD is reported to the nearest `15 s` (`15 s`).
- **Traffic path:** `k6` runs from the operator workstation through the OCI Bastion SSH port-forward (`127.0.0.1:8080 -> 10.21.1.220:30080`), which accounts for the `~155 ms` baseline `p95` round-trip latency.
- **Not measured:** multi-node failover, HA control plane, cross-AZ routing, or production load.
