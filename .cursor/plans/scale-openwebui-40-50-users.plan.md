---
name: scale-openwebui-40-50-users
overview: Beef up the Northflank Open WebUI deployment from a single SQLite/ChromaDB pod to a 2-replica HA setup backed by a Northflank-managed Postgres addon, a self-hosted pgvector/pgvector:pg16 DeploymentService (PGVECTOR_DB_URL), managed Redis (7.2.x), in-cluster Tika, a Northflank MinIO addon for S3-compatible storage, and external embeddings (titan-embed-text-v1 via LiteLLM). **Shipped:** SecretGroup wires PG/Redis/MinIO via **addonDependencies** (template `connectionDetails.*` refs did not validate for Postgres). **DB schema:** `ENABLE_DB_MIGRATIONS=true` on the Open WebUI service so migrations run at pod startup (no in-workflow migrate job; optional **openwebui-byoc-migrate** template remains for manual Alembic). **BYOC:** one availability zone per node pool in JSON (API limit); sys pool vs wrk pool use different AZs. Sized for 40–50 concurrent users on the existing AWS BYOC cluster.
todos:
  - id: addons-pg-redis
    content: Northflank postgresql + redis + minio addons in openwebui-resources-template.json (Redis 7.2.13, Redis addon storage 4096 MiB minimum)
    status: completed
  - id: pgvector-service
    content: Self-hosted pgvector/pgvector:pg16 + 10 GB volume for RAG only (Northflank PG addon has no pgvector extension)
    status: completed
  - id: addon-minio
    content: MinIO addon (2025.10.15) + bucket bootstrap ManualJob+JobRun with mc image pin
    status: completed
  - id: minio-bucket-bootstrap
    content: ManualJob+JobRun (Northflank pattern) for mc mb --ignore-existing on openwebui bucket; addonDependencies for MinIO creds
    status: completed
  - id: tika
    content: Internal Tika DeploymentService (nf-compute-200); apache/tika pin
    status: completed
  - id: drop-volume
    content: openwebui-data volume removed from template; detach+delete legacy volume in Northflank when upgrading from single-pod
    status: completed
  - id: scale-service
    content: openwebui 2× replicas, nf-compute-400, rolling strategy, zonalRedundancy in deployment.strategy, gracePeriodSeconds 90, GET /health probes
    status: completed
  - id: secret-group
    content: openwebui-secrets uses addonDependencies (POSTGRES_URI→DATABASE_URL, REDIS_MASTER_URL→REDIS_URL, MinIO keys→S3_*); ENABLE_DB_MIGRATIONS=true; S3_ADDRESSING_STYLE=path
    status: completed
  - id: migration-job
    content: "Superseded: no migrate ManualJob inside openwebui-byoc-resources — Northflank does not inject addon creds into ManualJob env the same way as SecretGroups; separate job led to SQLite Alembic. Migrations run on replica startup instead."
    status: cancelled
  - id: cluster-az-spread
    content: BYOC API each node pool availabilityZones array max length 1; cluster template uses us-east-1a (sys) and us-east-1b (wrk). Multi-AZ workload spread uses deployment zonal strategy + two pools, not two AZ strings on one pool.
    status: completed
  - id: scripts-env
    content: northflank-run-template.sh + .env.example — RAG_EMBEDDING_MODEL, PGVECTOR_DB_PASSWORD, migrate-only template, wait-for-success + optional service restart
    status: completed
  - id: readme
    content: README runbook aligned (split DB, MinIO caveat, OAuth bootstrap, no duplicate DATABASE_URL for resources)
    status: completed
  - id: pin-image-tags
    content: Pinned ghcr.io/open-webui/open-webui:v0.9.2, apache/tika:3.0.0.0-full, mc client RELEASE.2025-04-08T15-39-49Z (archive URL in bucket bootstrap), alpine:3.20 for backup CronJob + bootstrap base
    status: completed
  - id: healthchecks
    content: Liveness + readiness on /health:8080; readiness periodSeconds 10 (Northflank minimum); no successThreshold on liveness
    status: completed
  - id: anti-affinity
    content: Rolling deployment.strategy custom with zonalRedundancy required (Northflank-native); topology spread via K8s raw fields deferred if unsupported in template-only workflow
    status: completed
  - id: graceful-shutdown
    content: terminationGracePeriodSeconds 90 on openwebui (preStop hook not added in shipped JSON — optional follow-up)
    status: completed
  - id: migration-job-as-job
    content: "Superseded: Northflank workflow uses ManualJob+JobRun for bucket bootstrap; migrate job removed from resources workflow"
    status: cancelled
  - id: migration-env-override
    content: Cancelled with migration-job — replicas use ENABLE_DB_MIGRATIONS=true for startup migrations (tradeoff two replicas may both attempt migrate; mitigate by brief 1-replica first boot if needed)
    status: cancelled
  - id: admin-bootstrap
    content: "OAuth-only fresh install: first deploy ENABLE_OAUTH_SIGNUP=true, admin logs in, re-run with false — document in README"
    status: pending
  - id: volume-cleanup-precheck
    content: Volume removed from template detaches only; delete openwebui-data via API/UI after upgrade to avoid orphan billing
    status: completed
  - id: pg-max-conn-check
    content: Verify PG max_connections vs DATABASE_POOL_SIZE×2 replicas + headroom (no separate migrate job connection in shipped design)
    status: completed
  - id: pgvector-backup
    content: "CronJob pgvector-backup: alpine + apk postgresql16-client + aws-cli, pg_dump|gzip to MinIO; addonDependencies for S3 creds"
    status: completed
  - id: secret-key-pin
    content: Pin WEBUI_SECRET_KEY in .env; do not use randomSecret on template re-runs
    status: pending
  - id: cost-estimate
    content: One-line monthly cost estimate in README (plans shifted to nf-compute-200 for several services; refresh numbers)
    status: pending
  - id: acceptance-gates
    content: Plan section 'Acceptance gates' exists — execute A–F against live cluster (A6/A7 aligned to startup migrations + ManualJob JobRun)
    status: completed
  - id: loadtest-baseline
    content: Run 5m Locust baseline before/after scale (optional if no 1-replica baseline exists)
    status: pending
  - id: loadtest-ttfb
    content: Custom TTFB in locustfile.py (scaffold present — confirm in repo)
    status: pending
  - id: loadtest-ec2-default
    content: Document EC2 us-east-1 as default Locust driver in loadtest/README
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
    content: loadtest/ directory with locustfile, requirements, README, gitignore for users.csv
    status: completed
  - id: loadtest-run
    content: Run the 50-VU Locust scenario against scaled deployment and capture pass/fail vs success criteria
    status: completed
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
    r1 --> redis[("Northflank Addon<br/>Redis 7.2.x<br/>WEBSOCKET_MANAGER=redis")]
    r2 --> redis
    r1 --> tika["DeploymentService<br/>apache/tika :9998<br/>CONTENT_EXTRACTION_ENGINE=tika"]
    r2 --> tika
    r1 --> minio[("Northflank Addon<br/>MinIO 2025.10.15<br/>STORAGE_PROVIDER=s3")]
    r2 --> minio
    r1 --> litellm["LiteLLM proxy<br/>chat + titan-embed-text-v1"]
    r2 --> litellm
    boot["Startup on each replica<br/>ENABLE_DB_MIGRATIONS=true"] --> pg
    bucket["ManualJob+JobRun: minio-bucket-bootstrap<br/>mc mb openwebui"] --> minio
    backup["CronJob: openwebui-pgvector-dump-cron<br/>daily pg_dump → MinIO"] --> pgv
    backup --> minio
```

## Why this shape for 40–50 users

The scaling doc puts < 50 users in "small team, single instance," but the user wants zero-downtime deploys, so we cross into the "Multiple instances / HA" row of the [Quick Reference table](https://docs.openwebui.com/getting-started/advanced-topics/scaling#quick-reference-when-do-i-need-what). That row makes Postgres, Redis, an external vector DB, and shared storage **required**, and content extraction + external embeddings **strongly recommended** — exactly the components below.

**Split-DB architecture**: the Northflank `postgresql` addon handles the main Open WebUI database (`DATABASE_URL`) — giving us managed HA (Patroni), backups, and connection pooling to evaluate. A separate self-hosted `pgvector/pgvector:pg16` DeploymentService handles vector search only (`PGVECTOR_DB_URL`) — required because the Northflank PG addon does not expose the pgvector extension (confirmed via API). MinIO (Northflank addon, version 2025.10.15, confirmed available) keeps file storage on Northflank — no separate AWS bucket or IAM user. Embeddings use `titan-embed-text-v1` via LiteLLM (confirmed working, 1536 dims, HTTP 200).

## Files changed (as implemented)

- [northflank/openwebui-resources-template.json](northflank/openwebui-resources-template.json) — 3 addons + pgvector + Tika + **ManualJob+JobRun** bucket bootstrap + **CronJob** pgvector backup + 2-replica Open WebUI; **SecretGroup `addonDependencies`** for PG/Redis/MinIO; **`ENABLE_DB_MIGRATIONS=true`** on the service; health checks; rolling + zonal strategy; **no** in-workflow DB migrate job.
- [northflank/openwebui-migrate-template.json](northflank/openwebui-migrate-template.json) — optional one-step **openwebui-byoc-migrate** (Alembic only) for upgrades without full stack.
- [northflank/cluster-template.json](northflank/cluster-template.json) — **one AZ per node pool** (API constraint); system pool `us-east-1a`, workload pool `us-east-1b`.
- [scripts/northflank-run-template.sh](scripts/northflank-run-template.sh) — `RAG_EMBEDDING_MODEL`, `PGVECTOR_DB_PASSWORD`, migrate template branch, template-run success wait, optional `northflank restart service`.
- [.env.example](.env.example) / [README.md](README.md) — split-DB, addon wiring, OAuth bootstrap, **`DATABASE_URL` only for optional migrate template** (not for `openwebui-byoc-resources`).
- [loadtest/](loadtest/) — Locust scaffold, TTFB hooks, README.

## Resource template (implemented; supersedes prior numbered spec)

Canonical JSON: [northflank/openwebui-resources-template.json](northflank/openwebui-resources-template.json).

1. **Addons (workflow order):** `openwebui-pg` (postgresql 16, TLS, `nf-compute-200`), `openwebui-redis` (redis **7.2.13**, TLS, **storage 4096** MiB minimum), `openwebui-minio` (2025.10.15, TLS). `Condition` steps wait until each addon is running.

2. **Add a `pgvector/pgvector:pg16` `DeploymentService`** `ref: openwebui-pgvector`:
   - Image: `pgvector/pgvector:pg16`
   - Internal port 5432, `public: false`
   - `nf-compute-200` plan
   - 10 GB EBS volume mounted at `/var/lib/postgresql/data`
   - Env: `POSTGRES_DB=openwebui`, `POSTGRES_USER=openwebui`, `POSTGRES_PASSWORD` from a separate secret arg
   - Solely for `PGVECTOR_DB_URL` / RAG. Northflank PG addon does **not** expose pgvector. Open WebUI creates vector-side schema on use.

3. **`tika` DeploymentService** — `apache/tika:3.0.0.0-full`, internal HTTP 9998, **`nf-compute-200`** (not `nf-compute-100`; API returned “deployment plan not found” for -100).

4. **No `openwebui-data` volume** in template; `ephemeralStorage: 4096` on Open WebUI. Legacy volume must be **detached + deleted** in Northflank when upgrading from single-pod (RWO blocks 2 replicas).

5. **Open WebUI** — `instances: 2`, **`ghcr.io/open-webui/open-webui:v0.9.2`**, `nf-compute-400`, `UVICORN_WORKERS=1`, rolling **`strategy.type: custom`** with `maxSurge` / `maxUnavailable` / **`zonalRedundancy`**, **`gracePeriodSeconds: 90`**. Liveness + readiness **`GET /health:8080`**; readiness **`periodSeconds: 10`** (Northflank minimum); no `successThreshold` on liveness. Optional **preStop sleep** from the original design is **not** in the shipped JSON.

6. **`openwebui-secrets` SecretGroup** — static vars + **`addonDependencies`** on the three addons: e.g. **`POSTGRES_URI` → `DATABASE_URL`**, **`REDIS_MASTER_URL` → `REDIS_URL`**, MinIO **`MINIO_ENDPOINT` / `ACCESS_KEY` / `SECRET_KEY`** → `S3_*`. **`ENABLE_DB_MIGRATIONS=true`** so schema is applied at **pod startup** (no separate migrate step in this workflow). **`S3_ADDRESSING_STYLE=path`**. Template-time `${refs.*.connectionDetails.uri}` for Postgres **failed Northflank validation**; SecretGroup addon linking is the supported path.

7. **Bucket bootstrap** — **`ManualJob` + `JobRun`** `minio-bucket-bootstrap` on **`alpine:3.20`** downloading a **pinned** `mc` binary (`mc.RELEASE.2025-04-08T15-39-49Z` from MinIO’s `linux-amd64/archive` — same release as the `minio/mc` Docker tag); **`addonDependencies`** on the job for MinIO creds (same reason as above). The `minio/mc` image is scratch-based without a shell, so the job uses Alpine + pinned client instead of the container image directly.

8. **No in-workflow Postgres migrate job.** A ManualJob with `alembic` did not receive `DATABASE_URL` and ran **SQLite** migrations; optional **[openwebui-migrate-template.json](northflank/openwebui-migrate-template.json)** remains for **manual** Alembic. **Tradeoff:** two replicas may both run startup migrations; if needed, scale to **1** replica for first boot.

9. **`openwebui-pgvector-dump-cron` CronJob** — `alpine:3.20`, install `postgresql16-client` + `aws-cli`, `pg_dump | gzip` to MinIO; **`addonDependencies`** for MinIO; `backoffLimit`, **`jobType`: `cron`**, and **`schedule`** / **`concurrencyPolicy`** at spec root (not `settings.cron`). **`billing.buildPlan`** removed where it caused 404.

10. **`max_connections`** — budget **`DATABASE_POOL_SIZE` × 2** + monitoring (no separate migrate job).

11. **`WEBUI_SECRET_KEY`** — fixed in `.env`; avoid `randomSecret` on template re-runs.

## Cluster template change

Edit [northflank/cluster-template.json](northflank/cluster-template.json):

- **Northflank API constraint:** each node pool may list **only one** `availabilityZones` entry. Implemented: **`openwebui-sys-np` → `us-east-1a`**, **`openwebui-wrk-np` → `us-east-1b`**, each `nodeCount: 2`. Cross-AZ latency is acceptable for this stack; HA is **replicas + managed addons**, not “two AZs on one pool.” Open WebUI uses **`zonalRedundancy`** in the service spec for replica spread.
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

- Add `RAG_EMBEDDING_MODEL` and `PGVECTOR_DB_PASSWORD` to the `openwebui-byoc-resources` `case` branch (`need` checks + `ARGS_JSON` entries). No S3 args — MinIO is wired via SecretGroup `addonDependencies` in the template.
- Add `openwebui-byoc-migrate` for the **optional** [openwebui-migrate-template.json](northflank/openwebui-migrate-template.json) one-step workflow (`DATABASE_URL` + `WEBUI_SECRET_KEY` only). **Not** part of the main resources run; use after image upgrades if you want a dedicated Alembic pass.
- Optional `northflank restart service openwebui` after a successful resources run.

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
   - Create addons + `openwebui-pgvector`, `tika`, **`ManualJob` + `JobRun` for `minio-bucket-bootstrap`**, `openwebui-pgvector-dump-cron` (CronJob), and roll **`openwebui`** to 2 replicas with SecretGroup + health checks + **`ENABLE_DB_MIGRATIONS=true`** (no separate migrate Job in this workflow).
   - Detach the `openwebui-data` Volume — manually delete it after the run per pre-flight.
   - Roll the `openwebui` service to 2 replicas with the new SecretGroup, healthchecks, rolling + zonal strategy, and graceful shutdown where configured.
4. **Trigger the bucket `JobRun`** if the ManualJob did not auto-run; replicas apply Postgres schema at **startup** (watch logs for migration lines). First upload requires the `openwebui` bucket to exist.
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
| A1 | All workflow steps green | Inspect the template run JSON (e.g. `curl` to `…/v1/templates/openwebui-byoc-resources/runs/<id>` with Bearer token, then `jq`) so every step shows `success`. Prefer **curl + jq** over piping **`northflank get template-run`** into `jq` if the CLI would prompt for a team (stdout then is not JSON). |
| A2 | Both `openwebui` replicas `Running` | `northflank get service openwebui` → 2/2 ready, restart count == 0 |
| A3 | Replicas in different AZs | `kubectl get pods -l app=openwebui -o wide` → distinct `topology.kubernetes.io/zone` labels (or equivalent in Northflank UI) |
| A4 | All addons green | `openwebui-pg`, `openwebui-redis`, `openwebui-minio` each show `available` |
| A5 | `openwebui-pgvector` + `tika` services `Running` | Each shows 1/1 ready |
| A6 | Postgres schema present | App logs show startup migrations against **Postgres** (not SQLite); or `psql` / `alembic_version` row exists on the Northflank PG addon DB |
| A7 | MinIO bucket exists | `minio-bucket-bootstrap` **JobRun** succeeded; or `mc ls` shows `openwebui` bucket |
| A8 | `openwebui-pgvector-dump-cron` CronJob scheduled | Northflank UI shows next-run timestamp set |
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
| E4 | Backup CronJob actually backs up | Manually trigger `openwebui-pgvector-dump-cron` once → check `s3://openwebui/backups/pgvector/` | Dump file present, > 0 bytes |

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
# 0. (BEFORE HA rollout) Baseline against today's 1-replica deployment for apples-to-apples comparison.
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
