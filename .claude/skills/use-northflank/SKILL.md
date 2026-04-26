---
name: use-northflank
description: >
  Operate Northflank infrastructure via the CLI: list, create, update, delete, scale, restart, and
  inspect projects, services, addons, secrets, volumes, templates, jobs, and cloud clusters. Use this
  skill whenever the user mentions Northflank, deployments, services, addons, databases, secrets,
  port-forwarding, exec, logs, templates, BYOC clusters, or any Northflank resource operations,
  even if they don't say "Northflank" explicitly but the context is this project.
---

# Use Northflank

## Resource model

Northflank organizes infrastructure in a hierarchy:

- **Team / Org** — billing and access scope; set via `--teamId` or context.
- **Project** — a collection of services, addons, secrets, volumes in one environment.
- **Service** — a deployable unit: `build` (CI only), `deployment` (runs image), or `combined` (CI + CD).
- **Addon** — a managed database or cache (Postgres, Redis, MongoDB, etc.).
- **Secret** — a secret group holding environment variables or files, scoped to a project.
- **Job** — a cron or manual one-off task.
- **Template** — a declarative JSON blueprint to provision a full stack idempotently.
- **Volume** — persistent storage attached to services.
- **Cloud cluster** — a BYOC (Bring Your Own Cloud) Kubernetes cluster.

Most commands require `--project <projectId>` and `--service <serviceId>` (or `--addon`, `--job`). The CLI has a context system that supplies defaults.

## Preflight

```bash
which northflank                    # CLI installed?
northflank --version                # current: 0.11.6
northflank context show             # active context (team, project, service defaults)
northflank context ls               # list all saved contexts
northflank list projects -o json    # confirm auth and see available projects
```

Login:

```bash
northflank login                    # browser OAuth
northflank login --token <TOKEN>    # API token (non-interactive)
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

Load only what you need; one reference is usually enough.

| Intent | Reference | Use for |
| --- | --- | --- |
| Create or manage services | [references/services.md](references/services.md) | Build, combined, deployment services; build sources, ports, health checks, update |
| Create or manage addons | [references/addons.md](references/addons.md) | Databases, caches, backup schedules, credentials, restore |
| Secrets and environment vars | [references/secrets.md](references/secrets.md) | Project secrets, global secrets, secret links, runtime env |
| Operational tasks | [references/operations.md](references/operations.md) | Logs, port-forward, exec, scale, restart, pause/resume, volumes, SSH |
| Templates, jobs, cloud clusters | [references/resources.md](references/resources.md) | Templates, jobs (cron/manual), workflows, BYOC clusters, load balancers |

## Execution rules

1. Use `--project` and `--service`/`--addon`/`--job` flags explicitly; don't rely on context defaults for mutations.
2. Use `-o json` for reliable parsing; use `-o yaml` when human-readable diffs matter.
3. Most create/update/patch/put commands accept `-f <file>` (JSON file) or `-i '<json>'` (inline). Prefer `-f` for complex payloads.
4. Templates are the preferred way to provision full stacks idempotently — `northflank run template --template <id>` after creating with `-f template.json`.
5. **Always confirm with the user before executing any destructive action.** Destructive actions include: `delete` (any resource), `reset` (addon/preview), `drain` (cluster node), `abort` (running build/run/restore), and `detach` (volume). State exactly what will be deleted or irreversibly changed and wait for explicit user approval before running the command.
6. After mutations, verify with a read-back: `northflank get <resource> ... -o json`.

## Response format

For all operational responses return:

1. What was done (action and scope).
2. The result (IDs, status, key output).
3. What to do next (or confirmation that the task is complete).
