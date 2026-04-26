---
name: use-northflank
description: >
  Operate Northflank via the CLI and official docs. Covers projects, services, addons, secrets,
  volumes, templates, jobs, workflows, pipelines, preview blueprints, sandboxes, AI models, cloud
  clusters, load balancers, and domains. Use when the user mentions Northflank, deployments,
  BYOC, port-forward, exec, logs, or any Northflank resource — even without naming the product if
  the context is this project. For behavior beyond this skill, fetch LLM-friendly markdown from
  https://northflank.com/docs/llms.txt (see "Official documentation" in the skill body).
---

# Use Northflank

## Official documentation

Northflank maintains an **LLM-oriented index** of all documentation pages: [northflank.com/docs/llms.txt](https://northflank.com/docs/llms.txt).

The docs are split into two areas:

- **[Application](https://northflank.com/docs/v1/application)** — concepts, getting started, tutorials, and per-feature guides (build, run, release, databases, networking, domains, BYOC, sandboxes, GPUs, observability, billing, and so on).
- **[API & CLI](https://northflank.com/docs/v1/api)** — API reference, **CLI**, JavaScript client, and operational topics (forwarding, exec, log tailing, metrics).

**Get any page as markdown** (for accurate, up-to-date details):

- Append **`.md`** to the page URL, for example: `https://northflank.com/docs/v1/api/use-the-cli.md`
- Or request markdown with a header: `curl -H "Accept: text/markdown" "https://northflank.com/docs/v1/application/getting-started/introduction-to-northflank"`

Start from `llms.txt` to find the right page, then fetch it. Use this for API request/response shapes, CLI flags, and platform behavior that is not covered below or in the local `references/*.md` files.

## Resource model

Northflank organizes infrastructure in a hierarchy:

- **Team / Org** — billing and access scope; set via `--teamId` or context.
- **Project** — a collection of services, addons, secrets, volumes in one environment.
- **Service** — a deployable unit: `build` (CI only), `deployment` (runs image), or `combined` (CI + CD).
- **Addon** — a managed database or cache (Postgres, Redis, MongoDB, MinIO, RabbitMQ, etc.).
- **Secret** — a secret group holding environment variables or files, scoped to a project.
- **Job** — a cron or manual one-off task.
- **Workflow** — project-scoped automation (see API docs: project workflows).
- **Pipeline** — release flow, preview environments, and related orchestration.
- **Template** — a declarative JSON blueprint to provision a full stack idempotently (IaC).
- **Volume** — persistent storage attached to services.
- **Cloud cluster** — a BYOC (Bring Your Own Cloud) Kubernetes cluster.
- **AI model** — managed AI/LLM endpoint resources at the project level (see API: project AI models).
- **Preview blueprint** — template-driven preview environments (plus pipeline-linked previews).

**Related platform concepts** (see Application docs in `llms.txt`): **Sandboxes** (isolated workloads), **external addons**, **domains** and subdomains, **egress IPs**, **gradual rollout** strategies, **GitOps**, **multi-project networking**, **Tailscale**, **GPUs**, **backup destinations**.

Most commands require `--project <projectId>` and `--service <serviceId>` (or `--addon`, `--job`). The CLI has a context system that supplies defaults.

## Secrets handling — NEVER expose values in the terminal

**Never write secret values inline in commands or output.** All credentials for this project live in `.env` (gitignored). The authoritative list of available variables is in `.env.example` at the repo root — read it to know what is available before constructing any command.

Always source secrets from `.env`:

```bash
# Read .env.example first to see what variables are available
cat .env.example

# Source .env before running commands that need credentials
set -a && source .env && set +a

# Reference variables by name — never paste their values
northflank login --token "$NF_API_TOKEN"
northflank list templates --teamId "$NF_TEAM_ID" -o json
```

Key variables defined in `.env.example` for this project:

| Variable | Purpose |
| --- | --- |
| `NF_API_TOKEN` | Northflank CLI / API authentication |
| `NF_TEAM_ID` | Team scope for multi-team orgs |
| `AWS_INTEGRATION_ID` | AWS BYOC cloud integration ID |
| `BYOC_CLUSTER_ID` | Northflank BYOC cluster ID |
| `TS_CLIENT_ID` / `TS_CLIENT_SECRET` | Tailscale OAuth credentials |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | Google OAuth credentials |
| `WEBUI_SECRET_KEY` | Open WebUI session secret |
| `OPENAI_API_KEY` | LiteLLM / OpenAI API key |
| `PGVECTOR_DB_PASSWORD` | pgvector database password |
| `DATABASE_URL` | Postgres connection URI |

If `.env` does not exist, tell the user to copy `.env.example` to `.env` and fill in the values — do not ask them to paste secrets into the terminal or chat.

## Preflight

```bash
which northflank                    # CLI installed?
northflank --version                # current: 0.11.6
northflank context show             # active context (team, project, service defaults)
northflank context ls               # list all saved contexts

# Authenticate from .env (never paste the token value directly)
set -a && source .env && set +a
northflank login --token "$NF_API_TOKEN"
northflank list projects -o json    # confirm auth and see available projects
```

Login:

```bash
# Always read token from .env, never inline the value
set -a && source .env && set +a
northflank login --token "$NF_API_TOKEN"
```

Switch context defaults:

```bash
northflank context use project      # set default project interactively
northflank context use service      # set default service interactively
```

## Common quick operations

```bash
# List resources
northflank list projects -o json
northflank list services --project <projectId> -o json
northflank list addons --project <projectId> -o json
northflank list secrets --project <projectId> -o json

# Inspect a service
northflank get service --project <projectId> --service <serviceId> -o json
northflank get service logs --project <projectId> --service <serviceId> -f   # tail logs
northflank get service containers --project <projectId> --service <serviceId> -o json

# Restart / scale
northflank restart service --project <projectId> --service <serviceId>
northflank scale service --project <projectId> --service <serviceId> -i '{"instanceCount": 2}'

# Port-forward
northflank forward service --project <projectId> --service <serviceId>
northflank forward addon --project <projectId> --addon <addonId>

# Exec into container
northflank exec service --project <projectId> --service <serviceId>

# Templates
northflank list templates -o json
northflank run template --template <templateId>
```

## Routing — when to read reference files

Load only what you need; one reference is usually enough. For **authoritative** CLI syntax, API paths, and new features (AI models, preview APIs, org-level APIs), use the [official index](https://northflank.com/docs/llms.txt) and fetch the relevant `.md` page.

| Intent | Reference | Use for |
| --- | --- | --- |
| Create or manage services | [references/services.md](references/services.md) | Build, combined, deployment services; build sources, ports, health checks, update |
| Create or manage addons | [references/addons.md](references/addons.md) | Databases, caches, backup schedules, credentials, restore |
| Secrets and environment vars | [references/secrets.md](references/secrets.md) | Project secrets, global secrets, secret links, runtime env |
| Operational tasks | [references/operations.md](references/operations.md) | Logs, port-forward, exec, scale, restart, pause/resume, volumes, SSH |
| Templates, jobs, BYOC, domains, workflows, pipelines | [references/resources.md](references/resources.md) | Templates, jobs, workflows, pipelines, preview blueprints, clusters, LBs, domains |
| API / CLI / HTTP / JS client | [Use the API](https://northflank.com/docs/v1/api/use-the-api.md), [Use the CLI](https://northflank.com/docs/v1/api/use-the-cli.md), [Introduction](https://northflank.com/docs/v1/api/introduction.md) | Endpoints, auth, idempotency, client usage |
| UI concepts and how features work | [Application docs index](https://northflank.com/docs/llms.txt) (Application section) | Tutorials, BYOC, sandboxes, databases, networking, security, billing |

## Execution rules

1. Use `--project` and `--service`/`--addon`/`--job` flags explicitly; don't rely on context defaults for mutations.
2. Use `-o json` for reliable parsing; use `-o yaml` when human-readable diffs matter.
3. Most create/update/patch/put commands accept `-f <file>` (JSON file) or `-i '<json>'` (inline). Prefer `-f` for complex payloads.
4. Templates are the preferred way to provision full stacks idempotently — `northflank run template --template <id>` after creating with `-f template.json`.
5. **Always confirm with the user before executing any destructive action.** Destructive actions include: `delete` (any resource), `reset` (addon/preview), `drain` (cluster node), `abort` (running build/run/restore), and `detach` (volume). State exactly what will be deleted or irreversibly changed and wait for explicit user approval before running the command.
6. After mutations, verify with a read-back: `northflank get <resource> ... -o json`.
7. **Never expose secret values in the terminal or in output.** Source all credentials from `.env` using `set -a && source .env && set +a` and reference them as `$VARIABLE_NAME`. Read `.env.example` to discover available variables.
8. When local references are incomplete or ambiguous, **fetch the official markdown** for that topic from [llms.txt](https://northflank.com/docs/llms.txt) (append `.md` to the doc URL or use `Accept: text/markdown`) before inventing payloads or flags.

## Response format

For all operational responses return:

1. What was done (action and scope).
2. The result (IDs, status, key output).
3. What to do next (or confirmation that the task is complete).
