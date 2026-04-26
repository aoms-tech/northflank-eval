# Services Reference

> **Northflank docs:** Full index in [llms.txt](https://northflank.com/docs/llms.txt). Conceptual: [Run containers and micro-services](https://northflank.com/docs/v1/application/run/run-containers-and-micro-services.md), [Build your code](https://northflank.com/docs/v1/application/build/build-your-code-on-northflank.md). API reference: [project services](https://northflank.com/docs/v1/api/project/services/get-service.md) (see sidebar for create/patch/put). Fetch any page as `.md` or with `Accept: text/markdown`.

## Table of Contents

- [Service types](#service-types)
- [Create a service](#create-a-service)
- [List and inspect](#list-and-inspect)
- [Update service configuration](#update-service-configuration)
- [Patch (full replace) a service](#patch-full-replace-a-service)
- [Start / abort builds](#start--abort-builds)
- [Delete a service](#delete-a-service)

## Service types

| Type | CLI subcommand | Use case |
| --- | --- | --- |
| `build` | `create service build` | CI only — builds image from source, no runtime |
| `deployment` | `create service deployment` | CD only — runs a pre-built image |
| `combined` | `create service combined` | CI + CD — builds and runs in one service |

All three accept `-f <json-file>` or `-i '<json>'`. Use the API docs for full payload schemas (e.g. [create combined service](https://northflank.com/docs/v1/api/project/services/create-combined-service.md)).

## Create a service

```bash
# Combined service from a Git repo
northflank create service combined \
  --project <projectId> \
  -f service-def.json

# Deployment service from a Docker image
northflank create service deployment \
  --project <projectId> \
  -i '{"name":"my-api","billing":{"deploymentPlan":"nf-compute-20"},"deployment":{"docker":{"configType":"customDocker","dockerFilePath":"/Dockerfile"}}}'

# Build service (CI only)
northflank create service build \
  --project <projectId> \
  -f build-service.json
```

Key JSON fields for combined/build services:

```json
{
  "name": "my-service",
  "billing": { "deploymentPlan": "nf-compute-20" },
  "vcsData": {
    "projectUrl": "https://github.com/org/repo",
    "projectType": "github"
  },
  "buildSettings": {
    "dockerfile": { "buildContext": "/", "dockerFilePath": "/Dockerfile" }
  },
  "deployment": {
    "instances": 1,
    "internal": { "id": "my-build-service", "branch": "main", "buildSHA": "latest" }
  }
}
```

## List and inspect

```bash
northflank list services --project <projectId> -o json
northflank get service --project <projectId> --service <serviceId> -o json
northflank get service deployment --project <projectId> --service <serviceId> -o json
northflank get service containers --project <projectId> --service <serviceId> -o json
northflank get service ports --project <projectId> --service <serviceId> -o json
northflank get service health-checks --project <projectId> --service <serviceId> -o json
northflank get service builds --project <projectId> --service <serviceId> -o json
northflank get service branches --project <projectId> --service <serviceId> -o json
northflank get service runtime-environment --project <projectId> --service <serviceId> -o json
northflank get service build-arguments --project <projectId> --service <serviceId> -o json
northflank get service pull-requests --project <projectId> --service <serviceId> -o json
```

## Update service configuration

`northflank update service <facet>` changes one slice of config (ports, health checks, runtime env, build source, etc.) — use for the supported subcommands below.

`northflank patch service <build|combined|deployment>` maps to the **Patch service** API (partial update of the whole service object). `northflank put service <type>` maps to **Put** (create or replace the full service definition).

```bash
# Update deployment image / scaling
northflank update service deployment \
  --project <projectId> --service <serviceId> \
  -i '{"deployment":{"instances":3}}'

# Update build source branch
northflank update service build-source \
  --project <projectId> --service <serviceId> \
  -i '{"vcsData":{"projectBranch":"main"}}'

# Update ports
northflank update service ports \
  --project <projectId> --service <serviceId> \
  -f ports.json

# Update health checks
northflank update service health-checks \
  --project <projectId> --service <serviceId> \
  -f health-checks.json

# Set runtime environment variables
northflank update service runtime-environment \
  --project <projectId> --service <serviceId> \
  -i '{"variables":{"MY_VAR":"value"}}'

# Set build arguments
northflank update service build-arguments \
  --project <projectId> --service <serviceId> \
  -i '{"variables":{"NODE_ENV":"production"}}'

# Update build options (Dockerfile path, build context, etc.)
northflank update service build-options \
  --project <projectId> --service <serviceId> \
  -f build-options.json
```

## Patch vs put a service

- **`patch service <type>`** — **partial** update of the service (API `PATCH`). Merge/replace fields in the request body; keeps unspecified fields.
- **`put service <type>`** — **create or full replace** (API `PUT`). Use a complete spec file or when creating via CLI with `-f` / `-i` without a prior service.

```bash
northflank patch service combined \
  --project <projectId> --service <serviceId> \
  -f partial-update.json

northflank put service combined --project <projectId> -f full-service-spec.json
northflank put service deployment --project <projectId> -f deployment-spec.json
```

## Start / abort builds

```bash
# Trigger a new build
northflank start service build \
  --project <projectId> --service <serviceId>

# Abort a specific build (get build id from `northflank get service builds` or the dashboard)
northflank abort service build \
  --project <projectId> --service <serviceId> --build <buildId>

# Get build logs
northflank get service build-logs \
  --project <projectId> --service <serviceId>
```

## Delete a service

```bash
northflank delete service --project <projectId> --service <serviceId>
```

**Destructive — confirm with user before executing.**
