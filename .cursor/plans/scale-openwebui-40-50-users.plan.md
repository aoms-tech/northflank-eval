---
name: scale-openwebui-40-50-users
overview: Beef up the Northflank Open WebUI deployment from a single SQLite/ChromaDB pod to a 2-replica HA setup backed by a Northflank-managed Postgres addon (DATABASE_URL), a self-hosted pgvector/pgvector:pg16 DeploymentService (PGVECTOR_DB_URL), managed Redis, an in-cluster Tika service, a Northflank-managed MinIO addon for S3-compatible file storage, and external embeddings (titan-embed-text-v1 via LiteLLM) — sized for 40–50 concurrent users on the existing AWS BYOC cluster.
todos:
  - id: addons-pg-redis
    content: "Add Northflank postgresql addon (ref: openwebui-pg, DATABASE_URL) + Redis addon (ref: openwebui-redis) to openwebui-resources-template.json"
    status: pending
  - id: pgvector-service
    content: "Add self-hosted pgvector/pgvector:pg16 DeploymentService (ref: openwebui-pgvector, PGVECTOR_DB_URL only) with a 10 GB EBS volume — Northflank PG addon confirmed does NOT expose pgvector extension"
    status: pending
  - id: addon-minio
    content: Add MinIO Northflank addon step to openwebui-resources-template.json (S3-compatible storage, version 2025.10.15 confirmed available)
    status: pending
  - id: minio-bucket-bootstrap
    content: Add a one-shot ManualJob that runs `mc mb --ignore-existing` to create the openwebui bucket on the MinIO addon
    status: pending
  - id: tika
    content: Add internal-only Tika DeploymentService to the resources template
    status: pending
  - id: drop-volume
    content: Remove openwebui-data RWO Volume; rely on ephemeralStorage + MinIO
    status: pending
  - id: scale-service
    content: Bump openwebui DeploymentService to 2 instances, nf-compute-400, rolling deploy strategy
    status: pending
  - id: secret-group
    content: "Expand openwebui-secrets SecretGroup: DATABASE_URL from openwebui-pg addon ref, PGVECTOR_DB_URL from openwebui-pgvector service, REDIS_URL from openwebui-redis addon ref, MinIO S3_* from openwebui-minio addon ref, RAG_EMBEDDING_MODEL=titan-embed-text-v1"
    status: pending
  - id: migration-job
    content: Add ManualJob openwebui-migrate that runs ENABLE_DB_MIGRATIONS=true once before replicas come up (targets DATABASE_URL = Northflank PG addon)
    status: pending
  - id: cluster-az-spread
    content: Spread openwebui-wrk-np across us-east-1a + us-east-1b in cluster-template.json so the 2 workload nodes give real AZ-redundant replicas (no node count change)
    status: pending
  - id: scripts-env
    content: Update northflank-run-template.sh and .env.example — add RAG_EMBEDDING_MODEL arg and openwebui-byoc-migrate template id; no S3 args needed (addon refs do the wiring)
    status: pending
  - id: readme
    content: "Update README runbook: addon ordering, migration job, fresh-install caveat, embedding model requirement on LiteLLM, MinIO durability caveat, split-DB architecture note (PG addon for app, pgvector service for RAG)"
    status: pending
  - id: verify-pgvector
    content: "RESOLVED: Northflank PG addon does not expose pgvector — using Northflank postgresql addon for DATABASE_URL and self-hosted pgvector/pgvector:pg16 DeploymentService for PGVECTOR_DB_URL"
    status: completed
  - id: verify-minio-conn
    content: "RESOLVED: MinIO addon confirmed available (version 2025.10.15). Exact connectionDetails field names to be read from a provisioned addon at execution time and adjusted in template if needed."
    status: completed
  - id: verify-embedding-model
    content: "RESOLVED: titan-embed-text-v1 confirmed available on LiteLLM proxy (HTTP 200, 1536 dims). RAG_EMBEDDING_MODEL=titan-embed-text-v1 set in .env."
    status: completed
  - id: loadtest-scaffold
    content: Add loadtest/ directory with Locust file, requirements, and README for the 50-user scenario
    status: pending
  - id: loadtest-run
    content: Run the 50-VU Locust scenario against the scaled deployment and capture pass/fail vs success criteria
    status: pending
isProject: false
---

# Scale Open WebUI to 40–50 Concurrent Users

## Target topology

```mermaid
flowchart TD
    user["Browser<br/>Northflank-assigned URL<br/>https://&lt;openwebui&gt;.code.run"] --> lb["Northflank LB / NLB"]
    lb --> r1["openwebui replica 1<br/>UVICORN_WORKERS=1"]
    lb --> r2["openwebui replica 2<br/>UVICORN_WORKERS=1"]
    r1 --> pg[("Northflank Addon<br/>PostgreSQL 16<br/>DATABASE_URL")]
    r2 --> pg
    r1 --> pgv[("DeploymentService<br/>pgvector/pgvector:pg16<br/>PGVECTOR_DB_URL")]
    r2 --> pgv
    r1 --> redis[("Northflank Addon<br/>Redis 7<br/>WEBSOCKET_MANAGER=redis")]
    r2 --> redis
    r1 --> tika["DeploymentService<br/>apache/tika :9998<br/>CONTENT_EXTRACTION_ENGINE=tika"]
    r2 --> tika
    r1 --> minio[("Northflank Addon<br/>MinIO 2025.10.15<br/>STORAGE_PROVIDER=s3")]
    r2 --> minio
    r1 --> litellm["LiteLLM proxy<br/>chat + titan-embed-text-v1"]
    r2 --> litellm
    job["ManualJob: openwebui-migrate<br/>ENABLE_DB_MIGRATIONS=true"] --> pg
    bucket["ManualJob: minio-bucket-bootstrap<br/>mc mb openwebui"] --> minio
```

## Why this shape for 40–50 users

The scaling doc puts < 50 users in "small team, single instance," but the user wants zero-downtime deploys, so we cross into the "Multiple instances / HA" row of the [Quick Reference table](https://docs.openwebui.com/getting-started/advanced-topics/scaling#quick-reference-when-do-i-need-what). That row makes Postgres, Redis, an external vector DB, and shared storage **required**, and content extraction + external embeddings **strongly recommended** — exactly the components below.

**Split-DB architecture**: the Northflank `postgresql` addon handles the main Open WebUI database (`DATABASE_URL`) — giving us managed HA (Patroni), backups, and connection pooling to evaluate. A separate self-hosted `pgvector/pgvector:pg16` DeploymentService handles vector search only (`PGVECTOR_DB_URL`) — required because the Northflank PG addon does not expose the pgvector extension (confirmed via API). MinIO (Northflank addon, version 2025.10.15, confirmed available) keeps file storage on Northflank — no separate AWS bucket or IAM user. Embeddings use `titan-embed-text-v1` via LiteLLM (confirmed working, 1536 dims, HTTP 200).

## Files changed

- [northflank/openwebui-resources-template.json](northflank/openwebui-resources-template.json) — major rewrite (2 addons + 2 DeploymentServices + migrate job + bucket-bootstrap job + 2-replica Open WebUI service)
- [northflank/cluster-template.json](northflank/cluster-template.json) — single-line change: spread workload pool across both AZs (no node count change)
- [scripts/northflank-run-template.sh](scripts/northflank-run-template.sh) — new `RAG_EMBEDDING_MODEL` arg, new optional `openwebui-byoc-migrate` template id
- [.env.example](.env.example) — new `RAG_EMBEDDING_MODEL` var; document that DB / Redis / S3 URLs come from addon refs (not `.env`)
- [README.md](README.md) — runbook update for addon ordering, migration job, fresh-install caveat, MinIO durability caveat, embedding model requirement on LiteLLM
- new: `loadtest/` directory (see Load test plan section)

## Resource template changes (the big one)

Edit [northflank/openwebui-resources-template.json](northflank/openwebui-resources-template.json):

1. **Add two `Addon` steps** at the top of the workflow:
   - **`postgresql` addon** `ref: openwebui-pg`, type `postgresql`, version `16`. `tlsEnabled: true`, `pipelineSettings.deploymentPlan: nf-compute-200`. Capture `${refs.openwebui-pg.connectionDetails.uri}` for `DATABASE_URL` only. This is the main app DB managed by Northflank (Patroni HA, backups, connection pooling).
   - **`redis` addon** `ref: openwebui-redis`, type `redis`, version `7`. `tlsEnabled: true`, `pipelineSettings.deploymentPlan: nf-compute-200`. Capture `${refs.openwebui-redis.connectionDetails.uri}` for `REDIS_URL`.
   - **`minio` addon** `ref: openwebui-minio`, type `minio` (version `2025.10.15`, confirmed available). `tlsEnabled: true`, `pipelineSettings.deploymentPlan: nf-compute-200`. Capture `endpoint`, `accessKey`, `secretKey` for `S3_*` env vars. **Exact `connectionDetails` field names to be read from the provisioned addon** — adjust `${refs.openwebui-minio.connectionDetails.*}` references accordingly during execution.
   - All three addons: attach to the `openwebui` service via `restrictions.nfObjects`.

2. **Add a `pgvector/pgvector:pg16` `DeploymentService`** `ref: openwebui-pgvector`:
   - Image: `pgvector/pgvector:pg16`
   - Internal port 5432, `public: false`
   - `nf-compute-200` plan
   - 10 GB EBS volume mounted at `/var/lib/postgresql/data`
   - Env: `POSTGRES_DB=openwebui`, `POSTGRES_USER=openwebui`, `POSTGRES_PASSWORD` from a separate secret arg
   - This service is solely for `PGVECTOR_DB_URL` — Open WebUI's RAG vector search. It is separate from the Northflank PG addon because the Northflank addon does **not** expose the pgvector extension (confirmed by API call returning `null` for extensions).
   - The `openwebui-migrate` job does NOT touch this DB; Open WebUI bootstraps the pgvector schema on first connection.

3. **Add a `tika` `DeploymentService`** (`ref: tika`, image `apache/tika:latest`, internal port 9998 only — `public: false`, no domain), `nf-compute-100` plan, no volume.

4. **Drop the `openwebui-data` Volume** (RWO can't bind to two pods on different nodes). Keep `ephemeralStorage: 4096` per replica for cache/scratch only.

5. **Bump the Open WebUI service**:
   - `instances: 2`
   - `billing.deploymentPlan: nf-compute-400` (more RAM headroom now that PG/Redis/Tika/MinIO are off-process)
   - Keep `UVICORN_WORKERS=1` per [Step 3 Option A](https://docs.openwebui.com/getting-started/advanced-topics/scaling#option-a-container-orchestration-recommended).
   - Set `deployment.deploymentStrategy: rolling` with `maxSurge: 1, maxUnavailable: 0` for zero-downtime.

6. **Expand the SecretGroup** with the new env (kept in the existing `openwebui-secrets` group so a single restart applies everything):

   ```
   DATABASE_URL=${refs.openwebui-pg.connectionDetails.uri}
   DATABASE_POOL_SIZE=15
   DATABASE_POOL_MAX_OVERFLOW=20
   ENABLE_DB_MIGRATIONS=false
   VECTOR_DB=pgvector
   PGVECTOR_DB_URL=postgresql://openwebui:<PGVECTOR_PASSWORD>@openwebui-pgvector:5432/openwebui
   REDIS_URL=${refs.openwebui-redis.connectionDetails.uri}
   WEBSOCKET_MANAGER=redis
   ENABLE_WEBSOCKET_SUPPORT=true
   CONTENT_EXTRACTION_ENGINE=tika
   TIKA_SERVER_URL=http://tika:9998
   RAG_EMBEDDING_ENGINE=openai
   RAG_OPENAI_API_BASE_URL=${args.OPENAI_API_BASE_URL}
   RAG_OPENAI_API_KEY=${args.OPENAI_API_KEY}
   RAG_EMBEDDING_MODEL=${args.RAG_EMBEDDING_MODEL}
   STORAGE_PROVIDER=s3
   S3_ENDPOINT_URL=${refs.openwebui-minio.connectionDetails.endpoint}
   S3_BUCKET_NAME=openwebui
   S3_ACCESS_KEY_ID=${refs.openwebui-minio.connectionDetails.accessKey}
   S3_SECRET_ACCESS_KEY=${refs.openwebui-minio.connectionDetails.secretKey}
   S3_REGION_NAME=us-east-1
   ```
   - `DATABASE_URL` → Northflank PG addon (app DB, migrations, chat history, user accounts).
   - `PGVECTOR_DB_URL` → self-hosted `openwebui-pgvector` service (RAG vector search only). The service name `openwebui-pgvector` is the Northflank internal DNS hostname within the project.
   - `S3_ENDPOINT_URL` flips boto3 from real AWS to MinIO-compatible. `S3_REGION_NAME` is required by boto3 even though MinIO ignores it for routing.
   - `RAG_EMBEDDING_MODEL=titan-embed-text-v1` confirmed working (1536 dims, HTTP 200 on LiteLLM proxy).
   - `PGVECTOR_PASSWORD` needs a new template argument `PGVECTOR_DB_PASSWORD` (add to both `arguments` block and the `openwebui-pgvector` service env). Add to `.env` before execution.

7. **Add a `ManualJob` step `openwebui-migrate`** in the same workflow, ordered after the addons and before the DeploymentService:
   - Image: `ghcr.io/open-webui/open-webui:main`
   - Command override: `bash -lc "alembic upgrade head"` (or simply boot with `ENABLE_DB_MIGRATIONS=true` and exit after migrations — see [Updates and Migrations](https://docs.openwebui.com/getting-started/advanced-topics/scaling#option-a-container-orchestration-recommended)).
   - Env: `DATABASE_URL`, `WEBUI_SECRET_KEY` only (minimal surface).
   - This is the "designated primary" the doc requires; the two replicas all run `ENABLE_DB_MIGRATIONS=false`.

8. **Add a `ManualJob` step `minio-bucket-bootstrap`** after the MinIO addon and before the DeploymentService:
   - Image: `minio/mc:latest`
   - Command override: `sh -lc "mc alias set nf $S3_ENDPOINT_URL $S3_ACCESS_KEY_ID $S3_SECRET_ACCESS_KEY && mc mb --ignore-existing nf/openwebui"`
   - Env: same `S3_ENDPOINT_URL` / `S3_ACCESS_KEY_ID` / `S3_SECRET_ACCESS_KEY` from addon refs.
   - Open WebUI does not auto-create the bucket; without this job the first upload fails with `NoSuchBucket`. The `--ignore-existing` flag makes the job safe to re-run.

## Cluster template change

Edit [northflank/cluster-template.json](northflank/cluster-template.json):

- **Single-line change**: spread `openwebui-wrk-np` across `availabilityZones: ["us-east-1a", "us-east-1b"]` (currently only `["us-east-1b"]`). With `nodeCount: 2` unchanged, K8s will spread one node per AZ, so the 2 Open WebUI replicas land in different AZs (default scheduler is `topology.kubernetes.io/zone`-aware). Without this fix, both replicas end up in 1b — one AZ outage = total downtime, defeating the HA story.
- **Not bumping nodeCount.** Rough budget for the scaled deployment (per-pod steady state estimates):

  | Workload | CPU | Memory |
  |---|---|---|
  | Open WebUI × 2 | ~0.5–1 vCPU each | ~1–2 GB each |
  | Postgres addon (app DB) | ~0.3–0.5 vCPU | ~1 GB |
  | pgvector DeploymentService (RAG DB) | ~0.2–0.3 vCPU | ~512 MB |
  | Redis addon | ~0.1 vCPU | ~256 MB |
  | Tika service | ~0.3–0.5 vCPU | ~1 GB |
  | MinIO addon | ~0.2 vCPU | ~512 MB |
  | **Total** | **~2.7–3.8 vCPU** | **~5.5–7.5 GB** |

  Available on the current pool: 2 × t3.xlarge = 8 vCPU / 32 GB raw, ~7 vCPU / 28 GB after K8s overhead. The `requestModifiers.services = { cpu: 0.5, memory: 0.8 }` already in the template further compresses requests. Steady-state utilisation will be ~50% — comfortable for additional services the team plans to deploy in the same cluster.

### When to scale the cluster (data-driven, not guessed)

Bump nodes — or upgrade plan — only when one of these triggers fires. Northflank surfaces all of these in its metrics tab:

1. Per-node CPU > 70% sustained over 1h (`kubectl top nodes` or Northflank node metrics).
2. Per-node memory requested > 80% of allocatable (`kubectl describe node | grep -A5 Allocated`).
3. Pods stuck `Pending` with reason `FailedScheduling: Insufficient cpu/memory`.
4. `OOMKilled` events on workload pods (`kubectl get events --field-selector reason=OOMKilling`).

Easiest first action when triggered: enable Northflank's node pool autoscaler for `openwebui-wrk-np` rather than re-running the cluster template.

## Script + env changes

[scripts/northflank-run-template.sh](scripts/northflank-run-template.sh):

- Add `RAG_EMBEDDING_MODEL` and `PGVECTOR_DB_PASSWORD` to the `openwebui-byoc-resources` `case` branch (`need` checks + `ARGS_JSON` entries). No S3 args — the MinIO addon refs do all the wiring.
- Add a new `openwebui-byoc-migrate` template id (separate one-step workflow that runs the `ManualJob` only) with its own `case` branch — used after schema changes / version upgrades without re-running the full resources workflow.
- Existing post-run `restart_openwebui_service` already does a rolling restart per replica via Northflank.

[.env.example](.env.example):

- Add `RAG_EMBEDDING_MODEL` (confirmed value: `titan-embed-text-v1`).
- Add `PGVECTOR_DB_PASSWORD` — a new secret arg for the self-hosted pgvector service password.
- Update the "wired automatically from addon refs" comment block to include `PGVECTOR_DB_URL` (wired from `PGVECTOR_DB_PASSWORD` arg + internal service hostname, not from an addon ref).

## Rollout sequence (one-time)

**Confirmed: this is a destructive, fresh-install rollout.** The current SQLite DB, embedded ChromaDB, and uploaded files in `openwebui-data` will be discarded. No backup or export step is needed. All users sign up again on first login (Google OAuth or password, depending on `.env`).

1. Re-register all three templates with `--update`.
2. Run `openwebui-byoc-cluster` ONLY because of the AZ-spread fix (one-line change, but cluster template re-runs are heavyweight — confirm with Northflank docs that an AZ change is in-place vs requiring a new pool). If in-place updates aren't supported, the AZ spread change can be applied via the Northflank UI on the existing pool instead, avoiding a cluster template re-run.
3. Run `openwebui-byoc-resources` once. Northflank's diff will:
   - Create the `openwebui-pg`, `openwebui-redis`, `openwebui-minio`, `tika`, `openwebui-migrate`, and `minio-bucket-bootstrap` resources.
   - **Detach** (and on a follow-up run, delete) the `openwebui-data` Volume — verify in the Northflank UI that the orphaned volume is removed; if Northflank only detaches, delete it manually via the UI / `northflank delete volume` to stop EBS billing.
   - Roll the `openwebui` service to 2 replicas with the new SecretGroup.
4. The migration job runs against the empty PG (creates schema from scratch); the bucket-bootstrap job creates the `openwebui` bucket on MinIO; then the 2 replicas start clean.
5. Verify:
   - `northflank get service openwebui` shows 2 healthy replicas, one per AZ.
   - First user signs in successfully (this user becomes the admin per Open WebUI defaults).
   - Refresh + re-auth across requests does not loop → confirms Redis + shared `WEBUI_SECRET_KEY` are wired.
   - Upload a small file → verify it lands in MinIO (`mc ls nf/openwebui`).
   - `northflank get service-logs openwebui` shows no `database is locked` or `QueuePool limit` errors.
6. Run the load test plan (next section).

## Load test plan

### Tool choice — Locust

[Locust](https://github.com/locustio/locust) (~25k stars, MIT) is the load-test tool with a real OSS web UI. Out of the box at `http://localhost:8089` it shows live RPS, p50/p95/p99 latency, failure rate, charts, per-endpoint stats, and start/stop/spawn-rate controls — exactly the "frontend UI for load testing" requirement. User behavior is plain Python so streaming SSE chat completions and Socket.IO presence are easy to model.

Tools considered and rejected for this requirement:

- **k6** — best raw load tester, but no built-in web UI; live dashboard requires Grafana + InfluxDB sidecar.
- **JMeter** — desktop Swing GUI for test design only; no live web dashboard.
- **Gatling** — post-run static HTML report only; no live UI.
- **Artillery** — CLI/JSON output; UI requires the paid Artillery Cloud or a custom Grafana setup.

### Scaffolding

New directory `loadtest/`:

- `loadtest/locustfile.py` — user behavior (see scenarios below)
- `loadtest/requirements.txt` — `locust==2.*`, `python-socketio[asyncio_client]==5.*` (only if Socket.IO scenario is enabled)
- `loadtest/users.csv` — 50 pre-provisioned test accounts (email + password) created via Open WebUI admin or Google OAuth test domain. Gitignored, generated locally.
- `loadtest/README.md` — how to run, success criteria, how to read the dashboard.

### User scenarios (weighted)

Modeled on a realistic chat session — most time is spent reading/typing, not hammering the API. The Locust `wait_time = between(3, 10)` mimics human pacing.

| Task | Weight | What it hits | Why |
|---|---|---|---|
| `chat_completion` | 10 | `POST /api/chat/completions` (SSE stream, read until `[DONE]`) | Primary path — exercises LiteLLM, Postgres write, Redis pub/sub for streaming |
| `list_chats` | 5 | `GET /api/v1/chats/` | Reads from PG, hits both replicas via LB |
| `open_chat` | 4 | `GET /api/v1/chats/{id}` | Validates session affinity isn't required |
| `upload_rag_file` | 1 | `POST /api/v1/files/` (1 MB PDF) | Exercises Tika + MinIO + embedding pipeline |
| `query_rag` | 2 | `POST /api/chat/completions` with `files` reference | Exercises pgvector similarity search |

Auth runs once in `on_start` per simulated user (login via password — for OAuth deployments, mint a long-lived API key per test account from `/api/v1/auths/api_key` and reuse).

### Run modes

The deployment uses the Northflank-assigned hostname for now (custom domain is a separate, later plan). Resolve it once and export it:

```bash
# Find the public DNS for the openwebui service (requires NF_API_TOKEN sourced from .env)
export WEBUI_HOST="$(northflank get service \
  --projectId openwebui --serviceId openwebui -o json \
  | jq -r '.data.ports[0].dns')"
echo "https://${WEBUI_HOST}"
```

Then:

```bash
# 1. Smoke (5 users for 2 min — confirm wiring, dashboard at http://localhost:8089)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 5 -r 1 -t 2m --autostart

# 2. Target load (50 users, 1/s ramp, 15 min sustained)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 1 -t 15m --autostart --html report.html --csv loadtest/run

# 3. Spike (50 users in 30s — validates no thundering-herd on Postgres pool)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 5 -t 5m --autostart
```

Run from a laptop on a fast connection or from a small EC2 box in `us-east-1` (same region as the cluster) for clean numbers. 50 VUs is comfortably below Locust's single-process ceiling (~1000 VUs); no distributed worker setup needed.

When the custom domain ships, the only change is `WEBUI_HOST=chat.internal.brickeye.io` — the Locust file is unchanged.

### Success criteria

- **Errors**: < 0.5% over the 15-minute sustained run, **0** for non-`chat_completion` tasks.
- **Latency**:
  - `list_chats` / `open_chat` p95 < 400 ms
  - `chat_completion` time-to-first-token p95 < 2 s (most of the long tail is LiteLLM / model latency, not Open WebUI)
  - `upload_rag_file` p95 < 5 s for 1 MB
- **No `database is locked` / `QueuePool limit ... reached`** in either replica's logs (`northflank get service-logs openwebui --replica 0` / `1`). If they appear → bump `DATABASE_POOL_SIZE`.
- **Both replicas serve traffic** — sanity check via Northflank metrics that per-replica RPS is roughly 50/50.
- **Redis verifies token revocation across replicas** — manual sub-test: log out from a session on replica A (force via `nf-pin` cookie), confirm the token is rejected on replica B.
- **Cluster headroom holds** — node CPU < 70%, no `Pending` pods, no `OOMKilled` events during the 15-minute run. If any of these fail under 50 users, that's the data-driven signal to bump the workload pool per the "When to scale" subsection above.

### What we're explicitly not load-testing

- LiteLLM / the upstream LLM itself — out of scope; if first-token p95 is poor, that's a model-side issue, not Open WebUI scaling.
- Cold-start latency — the deployment is long-running; Northflank rolling deploys are tested separately by the rollout step.
- 1000+ concurrent users — out of scope; if the team grows past 100, revisit Step 4 (dedicated vector DB) and Step 7 (OpenTelemetry).

## What I am NOT doing (explicit non-goals)

- Not switching to Milvus/Qdrant — PGVector is sufficient for 40–50 users. The pgvector service is self-hosted but lightweight (single-purpose, minimal connections).
- Not using the Northflank PG addon for pgvector — confirmed impossible (addon returns null for extensions). The split-DB architecture (addon for app, self-hosted for vectors) is the chosen approach to let the user evaluate Northflank's managed PG performance.
- **Not preserving any data from the existing single-pod deployment** — confirmed with the user. SQLite chats, ChromaDB embeddings, uploaded files in `openwebui-data` are all discarded. Fresh install. This keeps the rollout to a single re-run of `openwebui-byoc-resources` with no export/import dance.
- Not using AWS S3 — chose Northflank's MinIO addon to keep everything on Northflank. **Caveat**: single-instance MinIO addon is backed by one EBS volume; durability is whatever EBS gives you, not S3's 11 nines. Acceptable for an internal tools deployment of 40–50 users; if anything in Open WebUI becomes business-critical (e.g. legally required chat retention), revisit and move uploads to AWS S3 or distributed MinIO.
- Not bumping the cluster node count — current 2 × t3.xlarge fits this work plus headroom for additional services. Only the AZ spread is fixed. See "When to scale the cluster" for triggers.
- Not enabling OpenTelemetry (Step 7) — easy to bolt on later, no scaling blocker.
- Not touching the custom-domain plan; the deployment continues to use the Northflank-assigned hostname (`${refs.openwebui.ports.0.dns}` → `https://<service>.code.run`). The custom-domain work in [.cursor/plans/custom-domain-route53.plan.md](.cursor/plans/custom-domain-route53.plan.md) layers on top later — none of the env wiring (`WEBUI_URL`, `CORS_ALLOW_ORIGIN`) needs to change today.
