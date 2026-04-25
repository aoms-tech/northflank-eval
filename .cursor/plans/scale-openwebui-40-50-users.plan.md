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
  - id: pin-image-tags
    content: "Pin moving image tags: ghcr.io/open-webui/open-webui:<version> (not :main), apache/tika:3.0.0.0-full (not :latest), minio/mc:<date-tag> (not :latest). pgvector/pgvector:pg16 is acceptable as-is."
    status: pending
  - id: healthchecks
    content: "Add liveness + readiness probes to openwebui DeploymentService hitting GET /health on port 8080 (initialDelaySeconds: 20, periodSeconds: 10, failureThreshold: 3). Without readiness probe the LB sends traffic to not-yet-ready pods and rolling deploys produce 502s."
    status: pending
  - id: anti-affinity
    content: "Add explicit podAntiAffinity / topologySpreadConstraints on topology.kubernetes.io/zone for openwebui DeploymentService — do NOT rely on the K8s default scheduler being zone-aware. Confirms one replica per AZ given the AZ-spread cluster fix."
    status: pending
  - id: graceful-shutdown
    content: "On openwebui DeploymentService set terminationGracePeriodSeconds: 90 and a preStop hook of sleep 10 so the LB drains in-flight SSE chat completions before SIGTERM during rolling deploys."
    status: pending
  - id: migration-job-as-job
    content: "Use a regular Job (auto-runs in workflow), NOT a ManualJob, for both openwebui-migrate and minio-bucket-bootstrap. ManualJob requires a human trigger; first deploy will boot replicas against an empty PG / missing bucket and fail."
    status: pending
  - id: migration-env-override
    content: "Migrate Job must explicitly set ENABLE_DB_MIGRATIONS=true in its OWN runtimeEnvironment, NOT inherit the openwebui-secrets SecretGroup (which sets it to false for the replicas). Easiest: do not attach the SecretGroup to the migrate Job; pass only DATABASE_URL + WEBUI_SECRET_KEY directly."
    status: pending
  - id: admin-bootstrap
    content: "Solve the OAuth-only fresh-install admin chicken-and-egg: ship first run with ENABLE_OAUTH_SIGNUP=true so the first Workspace user becomes admin, then re-run resources with ENABLE_OAUTH_SIGNUP=false to lock signup. Document in README runbook."
    status: pending
  - id: volume-cleanup-precheck
    content: "Before running openwebui-byoc-resources, confirm Northflank's behavior for a Volume removed from the template (almost certainly detach-only, not delete). If detach-only, plan to manually delete openwebui-data via the UI / CLI immediately after the run to stop EBS billing."
    status: pending
  - id: pg-max-conn-check
    content: "Verify Northflank PG addon nf-compute-200 max_connections is comfortably above DATABASE_POOL_SIZE × replicas + migrate job + monitoring (~35). If max_connections < ~75 either bump the addon plan or lower DATABASE_POOL_SIZE."
    status: pending
  - id: pgvector-backup
    content: "Add a daily Job that runs pg_dump against PGVECTOR_DB_URL and writes the dump to s3://openwebui/backups/pgvector/$(date).sql.gz on MinIO. Self-hosted pgvector has no managed backup; without this a single EBS corruption forces re-uploading and re-embedding every RAG document."
    status: pending
  - id: secret-key-pin
    content: "Pin WEBUI_SECRET_KEY to a fixed value in .env (do not use ${fn.randomSecret(...)} in template arguments). A re-run that regenerates the key invalidates every active session."
    status: pending
  - id: cost-estimate
    content: "Add a one-line monthly cost estimate to README: 2× nf-compute-400 + 4× nf-compute-200 + 1× nf-compute-100 + EBS volumes + AWS BYOC node cost."
    status: pending
  - id: acceptance-gates
    content: "Add a new 'Acceptance gates (run before load test)' section to the plan with infra / connectivity / functional / HA / durability / observability checks. Every gate A–E must pass before Locust runs."
    status: pending
  - id: loadtest-baseline
    content: "Run a 5-minute Locust baseline against today's 1-replica deployment BEFORE the migration so the after-numbers have an apples-to-apples comparison."
    status: pending
  - id: loadtest-ttfb
    content: "Implement custom TTFB metric in locustfile.py for chat_completion: fire environment.events.request.fire(...) on first SSE byte received, separately from full-stream duration."
    status: pending
  - id: loadtest-ec2-default
    content: "Make EC2 in us-east-1 the default Locust runner (same region as cluster), with laptop documented only as a quick-and-dirty fallback. Laptop network jitter pollutes p95."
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
    job["Job: openwebui-migrate<br/>ENABLE_DB_MIGRATIONS=true"] --> pg
    bucket["Job: minio-bucket-bootstrap<br/>mc mb openwebui"] --> minio
    backup["CronJob: pgvector-backup<br/>daily pg_dump → MinIO"] --> pgv
    backup --> minio
```

## Why this shape for 40–50 users

The scaling doc puts < 50 users in "small team, single instance," but the user wants zero-downtime deploys, so we cross into the "Multiple instances / HA" row of the [Quick Reference table](https://docs.openwebui.com/getting-started/advanced-topics/scaling#quick-reference-when-do-i-need-what). That row makes Postgres, Redis, an external vector DB, and shared storage **required**, and content extraction + external embeddings **strongly recommended** — exactly the components below.

**Split-DB architecture**: the Northflank `postgresql` addon handles the main Open WebUI database (`DATABASE_URL`) — giving us managed HA (Patroni), backups, and connection pooling to evaluate. A separate self-hosted `pgvector/pgvector:pg16` DeploymentService handles vector search only (`PGVECTOR_DB_URL`) — required because the Northflank PG addon does not expose the pgvector extension (confirmed via API). MinIO (Northflank addon, version 2025.10.15, confirmed available) keeps file storage on Northflank — no separate AWS bucket or IAM user. Embeddings use `titan-embed-text-v1` via LiteLLM (confirmed working, 1536 dims, HTTP 200).

## Files changed

- [northflank/openwebui-resources-template.json](northflank/openwebui-resources-template.json) — major rewrite (3 addons + 2 DeploymentServices + 2 Jobs + 1 CronJob + 2-replica Open WebUI service with healthchecks, anti-affinity, graceful shutdown)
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

3. **Add a `tika` `DeploymentService`** (`ref: tika`, image `apache/tika:3.0.0.0-full` — pinned, do NOT use `:latest`; internal port 9998 only, `public: false`, no domain), `nf-compute-100` plan, no volume.

4. **Drop the `openwebui-data` Volume** (RWO can't bind to two pods on different nodes). Keep `ephemeralStorage: 4096` per replica for cache/scratch only.

5. **Bump the Open WebUI service**:
   - `instances: 2`
   - `billing.deploymentPlan: nf-compute-400` (more RAM headroom now that PG/Redis/Tika/MinIO are off-process)
   - **Pin the image tag**: `ghcr.io/open-webui/open-webui:0.6.x` (or the latest stable release). Do NOT use `:main` — it is a moving target and re-running the template a week later can pull a different binary than the migrate Job ran against.
   - Keep `UVICORN_WORKERS=1` per [Step 3 Option A](https://docs.openwebui.com/getting-started/advanced-topics/scaling#option-a-container-orchestration-recommended).
   - Set `deployment.deploymentStrategy: rolling` with `maxSurge: 1, maxUnavailable: 0` for zero-downtime.
   - **Health checks** — both required for zero-downtime rolling deploys:
     - `livenessProbe`: `httpGet /health on 8080`, `initialDelaySeconds: 30, periodSeconds: 10, failureThreshold: 3`.
     - `readinessProbe`: `httpGet /health on 8080`, `initialDelaySeconds: 20, periodSeconds: 5, failureThreshold: 3`. Without this, the Northflank LB sends traffic to the pod the second it starts and you get 502s during every deploy.
   - **Graceful shutdown** for in-flight SSE chat streams:
     - `terminationGracePeriodSeconds: 90` (chat completions can run 30+ seconds).
     - `lifecycle.preStop: ["sh", "-c", "sleep 10"]` so the LB has time to drain before SIGTERM.
   - **Pod anti-affinity** — explicit, do NOT rely on the K8s default scheduler being zone-aware:
     - Add `topologySpreadConstraints` on `topology.kubernetes.io/zone` with `maxSkew: 1, whenUnsatisfiable: DoNotSchedule, labelSelector: app=openwebui`. With the AZ-spread cluster fix this guarantees one replica per AZ; without it both replicas can land on the same node despite two AZs being available.
     - If Northflank's `DeploymentService` spec doesn't expose topology spread directly, fall back to `podAntiAffinity` with `requiredDuringSchedulingIgnoredDuringExecution` on the same zone topologyKey.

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

7. **Add a `Job` step `openwebui-migrate`** (regular `Job`, **not** `ManualJob` — `ManualJob` requires a human trigger and the workflow will succeed while leaving the replicas to boot against an empty PG and crash). Ordered after the PG addon and before the openwebui DeploymentService:
   - Image: same pinned tag as the openwebui service (e.g. `ghcr.io/open-webui/open-webui:0.6.x`) — must match so schema and binary stay in lockstep.
   - Command override: simply boot with `ENABLE_DB_MIGRATIONS=true` and exit after migrations (Open WebUI's recommended pattern — it does not expose `alembic` as a first-class CLI).
   - **Env override (critical)**: `ENABLE_DB_MIGRATIONS=true` set in the Job's OWN `runtimeEnvironment`, NOT inherited from the `openwebui-secrets` SecretGroup (which sets it to `false` for the replicas). Cleanest approach: do NOT attach the SecretGroup to this Job — pass only `DATABASE_URL` and `WEBUI_SECRET_KEY` directly in the Job spec.
   - This is the "designated primary" the doc requires; the two replicas always run `ENABLE_DB_MIGRATIONS=false`.
   - `restartPolicy: Never`, `backoffLimit: 1` — schema migrations are non-idempotent enough that a retry loop is worse than a clear failure.

8. **Add a `Job` step `minio-bucket-bootstrap`** (again, regular `Job` not `ManualJob`) after the MinIO addon and before the openwebui DeploymentService:
   - Image: `minio/mc:RELEASE.2025-04-08T15-39-49Z` (or whatever the current pinned tag is — do NOT use `:latest`).
   - Command override: `sh -lc "mc alias set nf $S3_ENDPOINT_URL $S3_ACCESS_KEY_ID $S3_SECRET_ACCESS_KEY && mc mb --ignore-existing nf/openwebui"`
   - Env: same `S3_ENDPOINT_URL` / `S3_ACCESS_KEY_ID` / `S3_SECRET_ACCESS_KEY` from addon refs.
   - Open WebUI does not auto-create the bucket; without this Job the first upload fails with `NoSuchBucket`. The `--ignore-existing` flag makes the Job safe to re-run.

9. **Pin Tika image** in step 3 above: `apache/tika:3.0.0.0-full` (not `:latest`). Tika is a single replica with no health probe — acceptable single point of failure for 40–50 users (RAG ingestion breaks if Tika dies; chat keeps working). If RAG becomes business-critical, scale Tika to 2 replicas with a load-balanced internal port.

10. **Add a daily `CronJob` step `pgvector-backup`** (the Northflank PG addon ships managed backups; the self-hosted pgvector service does not):
    - Image: `postgres:16-alpine` (small, has `pg_dump`).
    - Schedule: `0 3 * * *` (3am UTC).
    - Command: `sh -lc "pg_dump \"$PGVECTOR_DB_URL\" | gzip | aws --endpoint-url \"$S3_ENDPOINT_URL\" s3 cp - s3://openwebui/backups/pgvector/$(date -u +%Y-%m-%dT%H%M%S).sql.gz"`. Add a second command to delete dumps older than 14 days.
    - Env: `PGVECTOR_DB_URL` + `S3_*` from the SecretGroup.
    - Without this, a single EBS volume corruption on `openwebui-pgvector` forces re-uploading and re-embedding every RAG document. With this, recovery is `pg_restore` from the most recent MinIO object.

11. **Verify Northflank PG addon `max_connections`** before going live. With `DATABASE_POOL_SIZE=15` × 2 replicas + the migrate Job + Northflank's own monitoring connections, you'll sit at ~35. The `nf-compute-200` plan should support this comfortably (managed PG defaults are typically 100–200), but confirm via `psql "$DATABASE_URL" -c "SHOW max_connections;"` after provisioning. If max is < ~75, either bump the addon plan or lower `DATABASE_POOL_SIZE` to 10.

12. **Pin `WEBUI_SECRET_KEY` to a fixed value in `.env`** — do NOT use `${fn.randomSecret(32, 'hex')}` in template arguments. Re-running the resources template is supposed to be safe; if a re-run regenerates the key, every active session is invalidated and every user is force-logged-out mid-conversation.

## Cluster template change

Edit [northflank/cluster-template.json](northflank/cluster-template.json):

- **Single-line change**: spread `openwebui-wrk-np` across `availabilityZones: ["us-east-1a", "us-east-1b"]` (currently only `["us-east-1b"]`). With `nodeCount: 2` unchanged, K8s will spread one node per AZ — but pods will only land one-per-AZ if the openwebui DeploymentService also has explicit `topologySpreadConstraints` on `topology.kubernetes.io/zone` (see step 5 of "Resource template changes"). Without **both** changes you can still end up with both replicas on the same node — one AZ outage = total downtime, defeating the HA story.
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
- Add a new `openwebui-byoc-migrate` template id (separate one-step workflow that runs the migrate `Job` only) with its own `case` branch — used after schema changes / version upgrades without re-running the full resources workflow. (This separate template *is* effectively a manual trigger; the migrate `Job` inside the main resources workflow auto-runs on every deploy, which is what we want for first install. The standalone template is for re-running migrations without touching addons or replicas.)
- Existing post-run `restart_openwebui_service` already does a rolling restart per replica via Northflank.

[.env.example](.env.example):

- Add `RAG_EMBEDDING_MODEL` (confirmed value: `titan-embed-text-v1`).
- Add `PGVECTOR_DB_PASSWORD` — a new secret arg for the self-hosted pgvector service password.
- Update the "wired automatically from addon refs" comment block to include `PGVECTOR_DB_URL` (wired from `PGVECTOR_DB_PASSWORD` arg + internal service hostname, not from an addon ref).

## Rollout sequence (one-time)

**Confirmed: this is a destructive, fresh-install rollout.** The current SQLite DB, embedded ChromaDB, and uploaded files in `openwebui-data` will be discarded. No backup or export step is needed. All users sign up again on first login (Google OAuth or password, depending on `.env`).

### Pre-flight (do these before the workflow run, not during)

- **Confirm Volume removal semantics.** Read [Northflank's IaC update behavior](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) for a `Volume` step removed from a template. Almost certainly Northflank only detaches (does not delete) — declarative IaC tools rarely delete persistent storage automatically. Plan to manually delete `openwebui-data` via the UI or `northflank delete volume` immediately after the run to stop EBS billing.
- **Confirm AZ-spread update path.** Determine whether changing `availabilityZones` on an existing node pool is an in-place update or requires a new pool. If new pool is required, apply the change via the Northflank UI on the live pool to avoid a heavyweight cluster template re-run.
- **Resolve admin bootstrap.** With OAuth-only configs (`ENABLE_OAUTH_SIGNUP=false`), nobody can self-register on a fresh install — the first-login-becomes-admin behavior never fires. Plan: ship the first run with `ENABLE_OAUTH_SIGNUP=true`, log in once with the intended admin Google account so they get the `admin` role, then re-run `openwebui-byoc-resources` with `ENABLE_OAUTH_SIGNUP=false` to lock signup. Document this 2-step in the README.
- **Pin `WEBUI_SECRET_KEY`** in `.env` to a fixed value (do not use `${fn.randomSecret(...)}`). A re-run that regenerates this key invalidates every session.

### Run

1. Re-register all three templates with `--update`.
2. Run `openwebui-byoc-cluster` ONLY because of the AZ-spread fix (skipped if you applied the AZ change via UI per pre-flight).
3. Run `openwebui-byoc-resources` once. Northflank's diff will:
   - Create the `openwebui-pg`, `openwebui-redis`, `openwebui-minio`, `openwebui-pgvector`, `tika`, `openwebui-migrate` (Job), `minio-bucket-bootstrap` (Job), and `pgvector-backup` (CronJob) resources.
   - Detach the `openwebui-data` Volume — manually delete it after the run per pre-flight.
   - Roll the `openwebui` service to 2 replicas with the new SecretGroup, healthchecks, anti-affinity, and graceful shutdown wired up.
4. The migrate Job runs against the empty PG (creates schema from scratch); the bucket-bootstrap Job creates the `openwebui` bucket on MinIO; then the 2 replicas start clean.
5. Sign in once with the intended admin Google account (or the password admin if password mode) so they get the `admin` role.
6. Re-run `openwebui-byoc-resources` with `ENABLE_OAUTH_SIGNUP=false` to lock signup.
7. **Run the acceptance gates (next section).** Every gate A–E must pass before Locust runs.
8. Run the load test plan.

## Acceptance gates (run before load test)

These gates run against **one human user** and take ~30 minutes total. They catch the failure modes that would otherwise show up as Locust noise (broken AZ spread, bad probes, missing bucket, mis-attached SecretGroup, etc.). **Every gate in A–E must pass before running Locust.** F establishes the "before" snapshot the load test will be measured against.

If any gate fails, fix it and re-verify the failed gate plus all downstream gates before continuing.

### A. Infrastructure — everything provisioned and healthy

| # | Check | Pass signal |
|---|---|---|
| A1 | All workflow steps green | `northflank get template-run --runId <id>` shows every step `success` |
| A2 | Both `openwebui` replicas `Running` | `northflank get service openwebui` → 2/2 ready, restart count == 0 |
| A3 | Replicas in different AZs | `kubectl get pods -l app=openwebui -o wide` → distinct `topology.kubernetes.io/zone` labels (or equivalent in Northflank UI) |
| A4 | All addons green | `openwebui-pg`, `openwebui-redis`, `openwebui-minio` each show `available` |
| A5 | `openwebui-pgvector` + `tika` services `Running` | Each shows 1/1 ready |
| A6 | Migrate Job exit code 0 | `northflank get job-run openwebui-migrate` → succeeded; logs end cleanly with migrations applied |
| A7 | Bucket-bootstrap Job exit code 0 | Same; logs show `Bucket created successfully` or `already owned by you` |
| A8 | pgvector-backup CronJob scheduled | Northflank UI shows next-run timestamp set |
| A9 | Old `openwebui-data` volume gone | Northflank UI shows no orphaned volume billing (manually deleted per pre-flight) |
| A10 | Cluster headroom intact | `kubectl top nodes` → CPU < 50%, memory < 60% before any load |

### B. Connectivity — each replica can reach every dependency

Run from inside one replica's shell, then repeat on the other:

```bash
northflank exec service openwebui --replica 0 -- bash
# repeat with --replica 1
```

| # | Check | Command | Pass signal |
|---|---|---|---|
| B1 | App DB reachable + schema exists | `psql "$DATABASE_URL" -c "\dt"` | Lists `user`, `chat`, `auth`, etc. |
| B2 | pgvector DB reachable + extension installed | `psql "$PGVECTOR_DB_URL" -c "SELECT extname FROM pg_extension;"` | Includes `vector` |
| B3 | Redis reachable | `redis-cli -u "$REDIS_URL" PING` | `PONG` |
| B4 | MinIO reachable + bucket exists | `aws --endpoint-url "$S3_ENDPOINT_URL" s3 ls s3://openwebui` | Empty list, no error |
| B5 | Tika reachable | `curl -s http://tika:9998/version` | Returns Tika version string |
| B6 | LiteLLM chat models reachable | `curl -s "$OPENAI_API_BASE_URL/models" -H "Authorization: Bearer $OPENAI_API_KEY"` | `200`, lists models |
| B7 | LiteLLM embedding model reachable | `curl -s "$OPENAI_API_BASE_URL/embeddings" -H "Authorization: Bearer $OPENAI_API_KEY" -H "Content-Type: application/json" -d '{"model":"titan-embed-text-v1","input":"hello"}'` | `200`, returns 1536-dim vector |

**Both replicas must pass all of B.** If only replica 0 passes, it's a SecretGroup attachment bug or a network policy gap — do not proceed.

### C. Functional smoke — one human, end-to-end

| # | Check | How | Pass signal |
|---|---|---|---|
| C1 | App responds publicly | `curl -sI https://${WEBUI_HOST}/health` | `200 OK` |
| C2 | First user can sign in | Browser, OAuth or password | Lands on chat page, no redirect loop |
| C3 | Admin role bootstrapped | UI → Settings → Users | First user has `admin` role |
| C4 | Send chat message | UI → new chat → "Say hello in 5 words" | Tokens stream, response completes |
| C5 | Chat persists | Refresh page | Conversation in left sidebar |
| C6 | Upload RAG doc (1-page PDF) | UI → upload | Upload succeeds (no `NoSuchBucket`) |
| C7 | RAG file in MinIO | `aws --endpoint-url ... s3 ls s3://openwebui --recursive` | File visible |
| C8 | Tika extracted the file | `northflank get service-logs tika --since 5m` | Sees the POST, no errors |
| C9 | Embeddings written to pgvector | `psql "$PGVECTOR_DB_URL" -c "SELECT count(*) FROM langchain_pg_embedding;"` (or whichever table Open WebUI creates) | Count > 0 |
| C10 | RAG query returns citation | UI → chat with the file attached → "what does this document say?" | Answer references the file |

### D. HA — the whole point of the rewrite

| # | Check | How | Pass signal |
|---|---|---|---|
| D1 | Session works across replicas | Sign in → grab cookie → `curl /api/v1/users/me` against replica 0 then replica 1 (use `nf-pin` cookie or internal pod IPs) | Both return same user, no 401 |
| D2 | Kill one replica, traffic continues | `kubectl delete pod openwebui-<n>` while running `while true; do curl -w "%{http_code}\n" -s -o /dev/null https://${WEBUI_HOST}/health; sleep 1; done` for 60s | **Zero non-200 responses** during the kill window |
| D3 | Rolling deploy, zero downtime | `northflank restart service openwebui` while running the same curl loop | **Zero non-200 responses** |
| D4 | Logout invalidates everywhere | Sign in, copy cookie, log out via UI, replay cookie against the other replica | `401` |
| D5 | Streaming survives sibling restart | Start a long chat completion → kill the *other* replica mid-stream | Stream completes (cookie pinned to surviving replica) |

### E. Data durability

| # | Check | How | Pass signal |
|---|---|---|---|
| E1 | PG persists across replica restart | Send chat → `northflank restart service openwebui` → chat still in sidebar | Yes |
| E2 | MinIO persists across MinIO restart | Upload file → restart MinIO addon → file still retrievable | Yes |
| E3 | pgvector persists across restart | Upload RAG file → restart `openwebui-pgvector` service → re-query the file | RAG answer still cites the file |
| E4 | Backup Job actually backs up | Manually trigger `pgvector-backup` once → check `s3://openwebui/backups/pgvector/` | Dump file present, > 0 bytes |

### F. Pre-load-test observability baseline

| # | Check | How | Pass signal |
|---|---|---|---|
| F1 | No error patterns in 1h of idle | `northflank get service-logs openwebui --since 1h \| rg -i "error\|locked\|queuepool\|refused\|timeout"` | Empty (or only known-benign warnings) |
| F2 | Pod restart count == 0 since deploy | Northflank UI service page | Yes |
| F3 | PG connection count well below ceiling | `psql "$DATABASE_URL" -c "SELECT count(*) AS used, (SELECT setting::int FROM pg_settings WHERE name='max_connections') AS max FROM pg_stat_activity;"` | `used` < 30% of `max` |
| F4 | Redis idle, no errors | `redis-cli -u "$REDIS_URL" INFO stats \| rg "rejected_connections\|total_error"` | All zero |
| F5 | Node CPU/mem baseline captured | `kubectl top nodes` snapshot saved to a file | Recorded for after-load comparison |

---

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
- `loadtest/users.csv` — 50 pre-provisioned test accounts (email + password or pre-minted API key). Gitignored, generated locally. For OAuth-only deployments, mint a long-lived API key per test account from `/api/v1/auths/api_key` after seeding users via the admin API.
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

Auth runs once in `on_start` per simulated user (login via password — for OAuth deployments, use the pre-minted API key per `users.csv` row).

**Note on "50 users".** A Locust VU is always-on; with `wait_time = between(3, 10)` and a 10-second average chat, 50 VUs ≈ 5–15 actively-streaming users at any instant. That maps reasonably to "40–50 humans, ~10 actively chatting peak," but do not interpret success criteria as "we proved 50 simultaneous chat completions."

### Custom TTFB metric (required for the success criteria below)

By default Locust records `chat_completion` request time as the *full* SSE stream duration, which conflates Open WebUI latency with model generation time. To get the "p95 TTFB < 2s" criterion, the `chat_completion` task must:

1. Open the SSE response with `stream=True`.
2. Capture `time.perf_counter()` before sending and again on the first byte of the response body.
3. Fire `environment.events.request.fire(request_type="SSE", name="chat_completion_ttfb", response_time=ttfb_ms, response_length=0, exception=None)`.
4. Continue reading the stream and fire a second event `chat_completion_full` for total duration.

The Locust dashboard will then show `chat_completion_ttfb` and `chat_completion_full` as two separate rows with independent p50/p95/p99.

### Run modes

**Where to run from.** Default: a small EC2 box (e.g. `t3.small`) in `us-east-1` — same region as the BYOC cluster — so network latency does not pollute p95 numbers. Laptop runs are documented as a quick-and-dirty fallback only; coffee-shop wifi can add 50–200 ms of jitter that masks real latency improvements from the 2-replica scale-out.

Resolve the host once and export it:

```bash
export WEBUI_HOST="$(northflank get service \
  --projectId openwebui --serviceId openwebui -o json \
  | jq -r '.data.ports[0].dns')"
echo "https://${WEBUI_HOST}"
```

Then:

```bash
# 0. (BEFORE migration) Baseline against today's 1-replica deployment for apples-to-apples comparison.
#    Run this on the existing single-pod stack BEFORE openwebui-byoc-resources is re-run.
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 1 -t 5m --autostart --html loadtest/baseline.html --csv loadtest/baseline

# 1. Smoke (5 users for 2 min — confirm wiring, dashboard at http://localhost:8089)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 5 -r 1 -t 2m --autostart

# 2. Target load (50 users, 1/s ramp, 15 min sustained)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 1 -t 15m --autostart --html loadtest/target.html --csv loadtest/target

# 3. Spike (50 users in 30s — validates no thundering-herd on Postgres pool)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 5 -t 5m --autostart --html loadtest/spike.html --csv loadtest/spike
```

50 VUs is comfortably below Locust's single-process ceiling (~1000 VUs); no distributed worker setup needed.

When the custom domain ships, the only change is `WEBUI_HOST=chat.internal.brickeye.io` — the Locust file is unchanged.

### Success criteria

Measured on the **target load** run (run #2, 50 VUs / 15 min sustained):

- **Errors**: < 0.5% over the 15-minute run, **0** for non-`chat_completion` tasks.
- **Latency** (custom TTFB metric required — see "Custom TTFB metric" subsection):
  - `list_chats` / `open_chat` p95 < 400 ms
  - `chat_completion_ttfb` p95 < 2 s (TTFB only — `chat_completion_full` is bounded by model generation and is not a pass/fail signal)
  - `upload_rag_file` p95 < 5 s for 1 MB
- **No `database is locked` / `QueuePool limit ... reached`** in either replica's logs (`northflank get service-logs openwebui --replica 0` / `1`). If they appear → bump `DATABASE_POOL_SIZE` (and re-check PG `max_connections` ceiling per gate F3).
- **Both replicas serve traffic** — verifiable two ways:
  1. Northflank metrics: per-replica RPS roughly 50/50 (within ±15%).
  2. If Northflank doesn't surface per-replica RPS, add an `X-Replica-Id: $HOSTNAME` response header via Open WebUI middleware and have the locustfile tally header counts at the end of the run.
- **Cluster headroom holds** — node CPU < 70%, no `Pending` pods, no `OOMKilled` events during the 15-minute run. If any of these fail under 50 users, that's the data-driven signal to bump the workload pool per the "When to scale" subsection above.
- **Comparison vs baseline (run #0)** — the 2-replica run should show: error rate same or lower, p95 latency same or lower, no new error patterns. If 2-replica is *worse* than 1-replica on any axis, investigate before declaring success (likely PG pool, Redis pub/sub, or LB stickiness misconfig).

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
