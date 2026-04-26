# Open WebUI on Northflank (BYOC)

This repository holds **Northflank IaC templates** and helper scripts to deploy [Open WebUI](https://github.com/open-webui/open-webui) on a **Bring Your Own Cloud (BYOC)** cluster on AWS, with optional **Google OAuth**, **password bootstrap**, and an **OpenAI-compatible** backend (e.g. LiteLLM).

Northflank does **not** ship a Terraform/OpenTofu provider for platform resources. **Templates** (JSON) plus the **API/CLI** are the supported way to define projects, services, secrets, and volumes. See [Infrastructure as code on Northflank](https://northflank.com/docs/v1/application/infrastructure-as-code/infrastructure-as-code).

---

## What gets deployed

| Phase | Template id (`name` in JSON) | Source file | Purpose |
|--------|------------------------------|-------------|---------|
| 1 | `openwebui-byoc-cluster` | `northflank/cluster-template.json` | Create a BYOC Kubernetes cluster on AWS (run **once** per environment). Workload pool spans **us-east-1a + us-east-1b** so two Open WebUI replicas can land in different AZs. |
| 2 | `openwebui-byoc-project` | `northflank/openwebui-project-template.json` | Create the Northflank project named `openwebui` on that cluster (run **once**). |
| 3 | `openwebui-byoc-resources` | `northflank/openwebui-resources-template.json` | **HA stack**: Northflank addons **PostgreSQL 16**, **Redis 7**, **MinIO**; self-hosted **pgvector** + **Tika**; **ManualJob + JobRun** for MinIO bucket bootstrap; **CronJob** pgvector backup to MinIO; **2× Open WebUI** replicas (`nf-compute-400`) with **`ENABLE_DB_MIGRATIONS=true`** (schema from app startup), health checks, rolling strategy, zonal redundancy, pinned **`ghcr.io/open-webui/open-webui:v0.9.2`**. No `openwebui-data` RWO volume (uploads → MinIO; app DB → addon; vectors → pgvector). |
| (opt) | `openwebui-byoc-migrate` | `northflank/openwebui-migrate-template.json` | Re-run **Alembic** only (`DATABASE_URL` + `WEBUI_SECRET_KEY` in `.env`) after upgrades without re-provisioning addons. |

The resources template uses **project context** (`projectId: "openwebui"`) so Northflank can [update existing resources by stable name/ID](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) when you re-run it.

**Split databases:** the Northflank Postgres addon supplies `DATABASE_URL` (app data, users, chats). A separate **pgvector** DeploymentService supplies `PGVECTOR_DB_URL` for RAG embeddings only — the managed addon does not expose the `pgvector` extension.

**Rough monthly footprint (order-of-magnitude):** 2× `nf-compute-400` (Open WebUI) + 7× `nf-compute-200` (Postgres, Redis, MinIO, pgvector, Tika, MinIO bucket ManualJob, pgvector backup CronJob) + EBS for pgvector/MinIO/addons + **your** BYOC EC2 node cost — use Northflank billing views for exact numbers.

**MinIO caveat:** the addon is backed by EBS-style durability, not multi-AZ S3. Fine for internal teams; move to AWS S3 if you need stricter retention or compliance.

**OAuth-only fresh install:** with `ENABLE_OAUTH_SIGNUP=false`, no one can register and the “first user becomes admin” path never runs. Ship the **first** resources run with `ENABLE_OAUTH_SIGNUP=true`, sign in once with the intended admin account, then re-run with `ENABLE_OAUTH_SIGNUP=false`. See [Bootstrap](#bootstrap-oauth-vs-password).

**Volume removal:** removing `openwebui-data` from the template typically **detaches** the volume rather than deleting it — delete the old volume in the Northflank UI after the run if you want to stop EBS billing ([IaC updates](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template)).

---

## Prerequisites

- A [Northflank](https://northflank.com) team and **API token** (Team → access / API; used as `NF_API_TOKEN`).
- An **AWS** cloud provider integration in Northflank (BYOC). Note its **integration id** (used as `AWS_INTEGRATION_ID`).
- **Optional but typical for production:** a Google Cloud **OAuth 2.0 Web** client for SSO. You need the public HTTPS URL of the Open WebUI service before the redirect URI is final:  
  `https://<northflank-assigned-host>/oauth/google/callback`
- A reachable **OpenAI-compatible API** (e.g. LiteLLM) with **base URL** and **API key** for the app container.

Tools for the scripts: **bash**, **curl**, **jq**.

---

## First-time setup (local secrets)

1. Copy the example env file and fill in values (do **not** commit `.env`):

   ```bash
   cp .env.example .env
   ```

2. At minimum set:

   - `NF_API_TOKEN` — Northflank API token  
   - `AWS_INTEGRATION_ID` — before running the cluster template  
   - After the cluster run succeeds: `BYOC_CLUSTER_ID` (from the template run — see below)  
   - For `./scripts/northflank-run-template.sh openwebui-byoc-project`: `TS_CLIENT_ID`, `TS_CLIENT_SECRET`, and optionally `TS_TAG` — used by the project’s **Tailscale** sidecar per [Northflank Tailscale docs](https://northflank.com/docs/v1/application/network/use-tailscale). If project creation fails with *This feature is not enabled for your account*, remove the `tailscale` block from `openwebui-project-template.json` or ask Northflank support to enable Tailscale for your team.  
   - For `openwebui-byoc-resources`: `WEBUI_SECRET_KEY`, `OPENAI_API_BASE_URL`, `OPENAI_API_KEY`, **`PGVECTOR_DB_PASSWORD`**, and **`RAG_EMBEDDING_MODEL`** (default in `.env.example`: `titan-embed-text-v1` — must exist on your LiteLLM proxy). Postgres `DATABASE_URL` is injected into the service from the addon (no duplicate in `.env`).  
   - For Google OAuth: `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_WORKSPACE_DOMAIN` (or skip initially — see [Bootstrap: OAuth vs password](#bootstrap-oauth-vs-password))  
   - Optional **`openwebui-byoc-migrate`**: `DATABASE_URL` + `WEBUI_SECRET_KEY` only if you re-run Alembic without the full stack — see [`.env.example`](.env.example).

See comments in [`.env.example`](.env.example) for field meanings and troubleshooting notes (e.g. **storage class** for volumes if your cluster’s default fails).

---

## Register the templates in Northflank

Templates must exist in your Northflank team before you can run them. From the repository root, **create** (first time) or **update** (after you edit the JSON) each file:

```bash
./scripts/northflank-create-template.sh northflank/cluster-template.json
./scripts/northflank-create-template.sh northflank/openwebui-project-template.json
./scripts/northflank-create-template.sh northflank/openwebui-resources-template.json
./scripts/northflank-create-template.sh northflank/openwebui-migrate-template.json
```

To push changes to a template that is already registered, use:

```bash
./scripts/northflank-create-template.sh --update northflank/openwebui-resources-template.json
./scripts/northflank-create-template.sh --update northflank/openwebui-migrate-template.json
```

(Requires `jq` for `--update`; the template’s top-level `name` field is the template id in the API path.)

The scripts read `NF_API_TOKEN` (or `NORTHFLANK_API_TOKEN`) and optional `NORTHFLANK_API_BASE` (default `https://api.northflank.com`) from the environment. If `.env` exists in the repo root, it is sourced automatically.

---

## Runbook: deploy from zero

### 1. Create the BYOC cluster

```bash
./scripts/northflank-run-template.sh openwebui-byoc-cluster
```

`cluster-template.json` is pinned to **AWS** and **us-east-1** (and specific node pools). Change the template if you need another region or sizing.

**Capture the cluster id** when the run finishes. The script prints hints; you can also query the run with the [Templates runs API](https://northflank.com/docs/v1/api/templates) or the Northflank UI. Set:

```bash
BYOC_CLUSTER_ID=<id-from-run>
```

in `.env`.

### 2. Create the Northflank project

```bash
./scripts/northflank-run-template.sh openwebui-byoc-project
```

This creates a project named **`openwebui`** on the cluster. Run this **once** per environment; use `concurrencyPolicy: forbid` in the project template to reduce accidental double-creation (see the JSON `options`).

### 3. Deploy Open WebUI (HA resources)

```bash
./scripts/northflank-run-template.sh openwebui-byoc-resources
```

This template targets the existing project via **`"projectId": "openwebui"`** in the workflow context (the project’s **name** in Northflank). Re-run it whenever you change template **arguments** or the template **JSON**. Step order: addons → pgvector + volume → Tika → migrate **JobRun** → MinIO bucket **JobRun** → 2-replica Open WebUI + SecretGroup → daily pgvector backup CronJob.

**Postgres `max_connections`:** after deploy, confirm `DATABASE_POOL_SIZE` × replicas + headroom stays below the addon limit (`psql "$DATABASE_URL" -c 'show max_connections;'` from a pod — see acceptance gates in [`.cursor/plans/scale-openwebui-40-50-users.plan.md`](.cursor/plans/scale-openwebui-40-50-users.plan.md)).

### 3b. Migrations only (optional)

```bash
./scripts/northflank-run-template.sh openwebui-byoc-migrate
```

Requires `DATABASE_URL` (Northflank Postgres addon URI) and `WEBUI_SECRET_KEY` in `.env`. The run script **waits for the template run to succeed** (unlike a fire-and-forget POST). It does **not** restart Open WebUI; restart manually if the schema changed.

After a successful **`openwebui-byoc-resources`** run, `northflank-run-template.sh` **polls until the template run completes**, then runs **`northflank restart service --noDefaults`** (with **`--teamId`**) so pods reload SecretGroup environment variables and the CLI does not prompt for a team. If your org has **more than one** team, set **`NF_TEAM_ID`** in `.env` (from `northflank list teams`); a single team is picked automatically. Set **`NF_SKIP_SERVICE_RESTART=1`** to skip wait and restart.

### 4. Get the app URL

After a successful resources run, the Open WebUI service gets a Northflank hostname. The run script prints **`curl`** lines so you can inspect the run with authentication (a bare **https://…/runs/…** URL in the browser **returns 401** because the Northflank API requires an `Authorization: Bearer` token). Prefer **`curl … | jq`** over piping **`northflank get template-run … | jq`**: if the CLI would prompt for a team (**`? Choose…`** or a **`- …`** bullet list), stdout is not JSON and **`jq` fails with `Invalid numeric literal at line 1, column 2`**. Fix that by setting **`NF_TEAM_ID`** in `.env` (same as for `northflank restart service`) or by using **`curl`** only. You can also find the URL in the Northflank UI on the `openwebui` service (HTTP port).

Point your **Google OAuth** redirect at:

`https://<that-host>/oauth/google/callback`

Then re-run `openwebui-byoc-resources` with Google settings filled in if you [started without OAuth](#bootstrap-oauth-vs-password).

---

## Bootstrap: OAuth vs password

`./scripts/northflank-run-template.sh openwebui-byoc-resources` reads your `.env`:

- If **`GOOGLE_CLIENT_ID`** and **`GOOGLE_CLIENT_SECRET`** are **set**, it enables OAuth signup and (by default) **disables** password auth.
- If they are **empty**, it deploys in **bootstrap** mode: password auth **on**, OAuth **off**, so you can open the app, get the public URL, create the Google client, add secrets to `.env`, and re-run the **same** template to switch to OAuth.

You can override behavior with `ENABLE_PASSWORD_AUTH` and `ENABLE_OAUTH_SIGNUP` in `.env` if needed.

---

## Changing configuration later

- **In Git / templates (repeatable):**  
  - Edit the relevant JSON (e.g. `billing.deploymentPlan` in `openwebui-resources-template.json` for **CPU/memory** class — Northflank expresses capacity via **deployment plans**, not raw millicores in this template).  
  - Edit `.env` for **argument** values.  
  - Re-register the template with `--update`, then run:

    ```bash
    ./scripts/northflank-run-template.sh openwebui-byoc-resources
    ```

  Re-running a template that [updates an existing project](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) should patch resources with the **same** stable names. If a field **cannot** be updated in place, the run may **fail** (Northflank will not silently skip).

- **Renaming resources in the template:** If you **rename** a service, project, or volume in JSON, the platform may create **new** resources **alongside** the old ones, which can duplicate cost and state. Rename carefully (often in the UI/API) or keep names stable in templates.

- **Renaming the Northflank project** from `openwebui` requires aligning the `projectId` in `openwebui-resources-template.json` with the actual project; do not re-run a “create project” template twice expecting a clean rename.

- **Ad hoc:** You can also change many settings in the **Northflank UI** (or API) on the live service. That is fine for one-offs; templates + Git are for a single **declarative** path.

- **Autorun:** These templates set `"autorun": false`. Saving JSON does not apply changes until you **run** the template (or you enable [automatic template runs](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#run-a-template-automatically) in the Northflank template settings, optionally with [GitOps](https://northflank.com/docs/v1/application/infrastructure-as-code/gitops-on-northflank)).

---

## Idempotency (what “safe to re-run” means)

- **`openwebui-byoc-cluster`** and **`openwebui-byoc-project`**: treat as **once per environment** unless you know you need a second cluster/project. A second run can create **another** cluster or project.  
- **`openwebui-byoc-resources`**: designed to be **re-run** for the **same** project.  
- **`openwebui-byoc-migrate`**: safe to re-run when you need Alembic only (e.g. after bumping the pinned Open WebUI image).

---

## Load testing

See [`loadtest/README.md`](loadtest/README.md): Locust scenarios, **TTFB** metrics for SSE chat, and guidance to run from **EC2 in us-east-1**. Full acceptance gates and success criteria live in [`.cursor/plans/scale-openwebui-40-50-users.plan.md`](.cursor/plans/scale-openwebui-40-50-users.plan.md).

---

## Reference links

- [Run a template / update a template](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) — when template runs create vs update resources.  
- [Set project context](https://northflank.com/docs/v1/application/infrastructure-as-code/write-a-template#set-project-context) — how `projectId` scopes nested workflows.  
- [Open WebUI environment variables](https://docs.openwebui.com) — for extra env you can add to the SecretGroup in `openwebui-resources-template.json`.  
- [Open WebUI scaling](https://docs.openwebui.com/getting-started/advanced-topics/scaling) — multi-replica requirements (Postgres, Redis, shared storage, etc.).  
- [`.cursor/plans/scale-openwebui-40-50-users.plan.md`](.cursor/plans/scale-openwebui-40-50-users.plan.md) — acceptance gates, rollout order, and load-test criteria for this layout.

If a template **validate** fails on first push, common fixes are: MinIO/Postgres **`connectionDetails`** field names differ from `${refs.*.connectionDetails.uri|endpoint|accessKey|secretKey}` — copy the exact keys from a live addon in the Northflank UI and adjust the JSON; and **`deployment.strategy.type: custom`** may require a Northflank feature flag — try `rollout-steady` or `rollout-balanced` instead.

---

## Repository layout

| Path | Description |
|------|-------------|
| `northflank/cluster-template.json` | BYOC cluster (`openwebui-byoc-cluster`) |
| `northflank/openwebui-project-template.json` | Project only (`openwebui-byoc-project`) |
| `northflank/openwebui-resources-template.json` | HA Open WebUI stack (`openwebui-byoc-resources`) |
| `northflank/openwebui-migrate-template.json` | Migrate job only (`openwebui-byoc-migrate`) |
| `loadtest/` | Locust load tests + README |
| `scripts/northflank-create-template.sh` | POST template create/update to Northflank |
| `scripts/northflank-run-template.sh` | POST template run with args from `.env` |
| `.env.example` | Documented variable list (copy to `.env`) |
