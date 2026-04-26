# Services Reference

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

All three accept `-f <json-file>` or `-i '<json>'`. Consult the Northflank API docs for full payload schemas.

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
```

## Update service configuration

`update` performs partial updates (PATCH semantics); prefer it over `patch` for targeted changes.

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

## Patch (full replace) a service

`patch service <type>` fully replaces the service spec (PUT semantics). Use when you want to
declaratively set the entire config from a file.

```bash
northflank patch service combined \
  --project <projectId> --service <serviceId> \
  -f full-service-spec.json

northflank patch service deployment \
  --project <projectId> --service <serviceId> \
  -f deployment-spec.json
```

Alternatively use `put service` for the same effect:

```bash
northflank put service combined --project <projectId> --service <serviceId> -f spec.json
```

## Start / abort builds

```bash
# Trigger a new build
northflank start service build \
  --project <projectId> --service <serviceId>

# Abort a running build
northflank abort service build \
  --project <projectId> --service <serviceId>

# Get build logs
northflank get service build-logs \
  --project <projectId> --service <serviceId>
```

## Delete a service

```bash
northflank delete service --project <projectId> --service <serviceId>
```

**Destructive — confirm with user before executing.**
