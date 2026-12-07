# cloud-failure-drills

Applied OCI Terraform, private single-node `k3s` behind an OCI Bastion, a GitHub Actions deploy pipeline over an ephemeral Bastion tunnel, Prometheus/Grafana alerting (`5s` scrape, `15s` evaluation, `for: 0s`), and a measured OOM failure drill.

Full numbers, raw logs, and caveats: **[results/RESULTS.md](results/RESULTS.md)**. Walkthrough recording (7 Dec 2026): **[Loom](https://www.loom.com/share/5bf6e97ef86543c6be882fcfee3d3b2c)**.

## Architecture

```mermaid
flowchart LR
  gh["GitHub Actions<br/>(apply.yml on tag)"] -->|ephemeral Bastion :6443| k3s["k3s on cfd-node<br/>(10.21.1.x, private subnet)"]
  op["Operator Laptop<br/>(tunnels.sh + k6)"] -->|OCI Bastion :22 mux| k3s
  subgraph oci["OCI VCN 10.21.0.0/16 (no IGW, NAT GW outbound only)"]
    k3s --> svc["answer-check (FastAPI)<br/>limit 192Mi, /healthz /check /admin/leak"]
    k3s --> prom["Prometheus + Grafana<br/>50 GB Block Volume (local-path)"]
  end
```

- **Infra (`infra/`):** Stripped from [1-million-rps](https://github.com/azterizm/1-million-rps) `poc-unit`. Isolated VCN (`10.21.0.0/16`), private subnet (`prohibit_public_ip_on_vnic = true`), NAT Gateway for outbound pulls, OCI Bastion (`STANDARD`), 50 GB paravirtualized block volume for Prometheus, and a 90-minute `systemd-run` dead-man's switch on boot.
- **Workload (`svc/`):** 60-line FastAPI wrapper around [`answer-check-mcp`](https://github.com/azterizm/answer-check-mcp) (`GET/POST /check`, `GET /healthz`, `GET /metrics`, and env-guarded `POST /admin/leak` allocating 64 MiB/call when `LEAK=1`).
- **Kubernetes & Observability (`k8s/`):** Single-replica Deployment (`192Mi` memory limit, `maxUnavailable: 0`), Traefik Ingress on NodePort `30080`, `kube-prometheus-stack` (`scrapeInterval: 5s`, `evaluationInterval: 15s`), `PrometheusRule` (`for: 0s`) for restarts, readiness, and 5xx rate, and a 5-panel Grafana dashboard.
- **CI/CD (`.github/workflows/`):** `plan.yml` runs `terraform plan` on PRs; `apply.yml` runs `terraform apply`, opens an ephemeral OCI Bastion tunnel to port `6443`, applies `k8s/` manifests, and verifies rollout on release tags (`v*`).

## What It Is Not

- Not EKS/GKE, not HA, not multi-region, not Ansible, not GPU, and not production.
- Single disposable OCI VM (`VM.Standard.E5.Flex`, 2 OCPU / 16 GB RAM), **destroyed on 7 Dec 2026** after recording via `scripts/destroy_and_verify.sh` ([results/destroy-verify.txt](results/destroy-verify.txt)).

## Explicit Tradeoffs

- **No Terraform state locking:** Remote state uses an OCI Object Storage S3-compatible bucket (`cfd-tfstate`) for a single operator without lock configuration.
- **Static CI credentials:** OCI API key and ephemeral Bastion SSH key were stored in GitHub Actions Secrets (no OIDC path built for a one-week lab) and **deleted on 7 Dec 2026** upon teardown.
- **Private subnet + OCI Bastion:** Tenancy Internet Gateway quota (`1/1`) is held by an existing host (`cv-vcn`), and keeping ports `22` and `6443` off the public internet proves Bastion-tunneled CI deploys.

## Companion Benchmark

For a separate OCI 1/10th-node storage/network ingest benchmark (`1-million-rps`, applied and verified destroyed on 6 Dec 2026), see [SUMMARY.md](https://github.com/azterizm/1-million-rps/blob/main/results/oci-e5-4x4-ad2/SUMMARY.md) and [case study §4.8](https://memonsystems.com/case-studies/zero-allocation-telemetry-system/).

## License

AGPL-3.0-only — see [LICENSE](LICENSE), matching `answer-check-mcp` and `legal-rag-verifier` for a network service.
