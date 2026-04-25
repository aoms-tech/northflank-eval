# Open WebUI on Northflank (BYOC)

This repository holds **Northflank IaC templates** and helper scripts to deploy [Open WebUI](https://github.com/open-webui/open-webui) on a **Bring Your Own Cloud (BYOC)** cluster on AWS, with optional **Google OAuth**, **password bootstrap**, and an **OpenAI-compatible** backend (e.g. LiteLLM).

Northflank does **not** ship a Terraform/OpenTofu provider for platform resources. **Templates** (JSON) plus the **API/CLI** are the supported way to define projects, services, secrets, and volumes. See [Infrastructure as code on Northflank](https://northflank.com/docs/v1/application/infrastructure-as-code/infrastructure-as-code).

---

## What gets deployed

| Phase | Template id (`name` in JSON) | Source file | Purpose |
|--------|------------------------------|-------------|---------|
| 1 | `openwebui-byoc-cluster` | `northflank/cluster-template.json` | Create a BYOC Kubernetes cluster on AWS (run **once** per environment). |
| 2 | `openwebui-byoc-project` | `northflank/openwebui-project-template.json` | Create the Northflank project named `openwebui` on that cluster (run **once**). |
| 3 | `openwebui-byoc-resources` | `northflank/openwebui-resources-template.json` | Deploy or update the Open WebUI **service**, **secret group**, and **data volume** in that project (run **any time** config changes). |

There is also a **legacy** single template `openwebui-byoc-app` in `northflank/openwebui-template.json` that creates project + app in one go. The three-phase split is **recommended** so the resources template can be re-run safely: it uses **project context** so Northflank can [update existing resources by stable name/ID](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) instead of only creating new ones.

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
   - For `./scripts/northflank-run-template.sh openwebui-byoc-project`: `TS_CLIENT_ID`, `TS_CLIENT_SECRET`, and optionally `TS_TAG` — the script **always** requires the TS variables (the template file still **declares** those argument keys; the checked-in `openwebui-project-template.json` does not yet attach a Tailscale sidecar to the project, so you may be passing unused args until you extend the `Project` spec with Tailscale per [Northflank Tailscale docs](https://northflank.com/docs/v1/application/network/use-tailscale)).  
   - For `openwebui-byoc-resources`: `WEBUI_SECRET_KEY`, `OPENAI_API_BASE_URL`, `OPENAI_API_KEY`  
   - For Google OAuth: `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_WORKSPACE_DOMAIN` (or skip initially — see [Bootstrap: OAuth vs password](#bootstrap-oauth-vs-password))

See comments in [`.env.example`](.env.example) for field meanings and troubleshooting notes (e.g. **storage class** for volumes if your cluster’s default fails).

---

## Register the templates in Northflank

Templates must exist in your Northflank team before you can run them. From the repository root, **create** (first time) or **update** (after you edit the JSON) each file:

```bash
./scripts/northflank-create-template.sh northflank/cluster-template.json
./scripts/northflank-create-template.sh northflank/openwebui-project-template.json
./scripts/northflank-create-template.sh northflank/openwebui-resources-template.json
```

To push changes to a template that is already registered, use:

```bash
./scripts/northflank-create-template.sh --update northflank/openwebui-resources-template.json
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

### 3. Deploy Open WebUI (service, secrets, volume)

```bash
./scripts/northflank-run-template.sh openwebui-byoc-resources
```

This template targets the existing project via **`"projectId": "openwebui"`** in the workflow context (the project’s **name** in Northflank). Re-run it whenever you change template **arguments** or the template **JSON** (e.g. deployment plan, env vars, volume size).

After a successful **`openwebui-byoc-resources`** run, `northflank-run-template.sh` **polls until the template run completes**, then runs **`northflank restart service --noDefaults`** (with **`--teamId`**) so pods reload SecretGroup environment variables and the CLI does not prompt for a team. If your org has **more than one** team, set **`NF_TEAM_ID`** in `.env` (from `northflank list teams`); a single team is picked automatically. Set **`NF_SKIP_SERVICE_RESTART=1`** to skip wait and restart.

### 4. Get the app URL

After a successful resources run, the Open WebUI service gets a Northflank hostname. The run script prints **`northflank get template-run`** and **`curl`** lines so you can inspect the run with authentication (a bare **https://…/runs/…** URL in the browser **returns 401** because the Northflank API requires an `Authorization: Bearer` token). You can also find the URL in the Northflank UI on the `openwebui` service (HTTP port).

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
- The **legacy** `openwebui-byoc-app` template (monolithic) is easier to run twice by mistake and **duplicate** projects; prefer the **three templates** for production workflows.

---

## Optional: legacy one-shot template

`northflank/openwebui-template.json` defines `openwebui-byoc-app` (project + resources in one workflow). Register and run it with:

```bash
./scripts/northflank-create-template.sh northflank/openwebui-template.json
./scripts/northflank-run-template.sh openwebui-byoc-app
```

Use this only if you understand the [duplicate run](#idempotency-what-safe-to-re-run-means) implications.

---

## Reference links

- [Run a template / update a template](https://northflank.com/docs/v1/application/infrastructure-as-code/run-a-template#update-a-template) — when template runs create vs update resources.  
- [Set project context](https://northflank.com/docs/v1/application/infrastructure-as-code/write-a-template#set-project-context) — how `projectId` scopes nested workflows.  
- [Open WebUI environment variables](https://docs.openwebui.com) — for extra env you can add to the SecretGroup in `openwebui-resources-template.json`.

---

## Repository layout

| Path | Description |
|------|-------------|
| `northflank/cluster-template.json` | BYOC cluster (`openwebui-byoc-cluster`) |
| `northflank/openwebui-project-template.json` | Project only (`openwebui-byoc-project`) |
| `northflank/openwebui-resources-template.json` | Service + secrets + volume (`openwebui-byoc-resources`) |
| `northflank/openwebui-template.json` | Legacy all-in-one (`openwebui-byoc-app`) |
| `scripts/northflank-create-template.sh` | POST template create/update to Northflank |
| `scripts/northflank-run-template.sh` | POST template run with args from `.env` |
| `.env.example` | Documented variable list (copy to `.env`) |
