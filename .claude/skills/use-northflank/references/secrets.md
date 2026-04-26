# Secrets & Environment Variables Reference

> **Northflank docs:** [llms.txt](https://northflank.com/docs/llms.txt). Application: [Inject secrets](https://northflank.com/docs/v1/application/secure/inject-secrets.md), [Manage secret groups](https://northflank.com/docs/v1/application/secure/manage-secret-groups.md), [Reference global secrets](https://northflank.com/docs/v1/application/secure/reference-global-secrets.md). API: [project secrets](https://northflank.com/docs/v1/api/project/secrets/get-project-secret.md), [update secret addon link](https://northflank.com/docs/v1/api/project/secrets/update-project-secret-addon-link.md).

## Table of Contents

- [Project secrets (secret groups)](#project-secrets-secret-groups)
- [Global secrets](#global-secrets)
- [Secret links](#secret-links)
- [Runtime environment on services](#runtime-environment-on-services)
- [Build arguments on services](#build-arguments-on-services)

## Project secrets (secret groups)

A **secret** in Northflank is a named group of key-value environment variables or files, scoped to a project. Services and jobs inherit secrets via secret links.

```bash
# List secrets in a project
northflank list secrets --project <projectId> -o json

# Get a secret group
northflank get secret --project <projectId> --secret <secretId> -o json

# Get secret values (requires Project > Secrets > General > Read)
northflank get secret-details --project <projectId> --secret <secretId> -o json

# Create a secret group
northflank create secret \
  --project <projectId> \
  -i '{"name":"my-env","secretType":"environment","data":{"KEY":"value","DB_URL":"postgres://..."}}'

# Update a secret group (replaces all key-values)
northflank update secret \
  --project <projectId> --secret <secretId> \
  -i '{"data":{"KEY":"newvalue"}}'

# Patch (partial update)
northflank patch secret \
  --project <projectId> --secret <secretId> \
  -i '{"data":{"NEW_KEY":"value"}}'

# Full replace
northflank put secret --project <projectId> --secret <secretId> -f secret.json

# Delete a secret group
northflank delete secret --project <projectId> --secret <secretId>
```

`secretType` options: `"environment"` (env vars), `"file"` (mounted files).

## Global secrets

Global secrets are account-level secret groups that can be linked to multiple projects.

```bash
northflank list global-secrets -o json
northflank get global-secret --secret <secretId> -o json
northflank create global-secret -i '{"name":"shared-creds","secretType":"environment","data":{"API_KEY":"..."}}'
northflank update global-secret --secret <secretId> -i '{"data":{"API_KEY":"new"}}'
northflank patch global-secret --secret <secretId> -i '{"data":{"EXTRA":"val"}}'
northflank put global-secret --secret <secretId> -f global-secret.json
northflank delete global-secret --secret <secretId>
```

## Secret links (addon ↔ project secret)

**Secret links** connect a **project secret** to an **addon** (for example, injecting DB credentials from an addon). They are *not* the same as mounting a secret group onto a service — for that, use `update service runtime-environment` / `secretMounts` or the UI.

```bash
# Get link details (addon + secret)
northflank get secret-link \
  --project <projectId> --secret <secretId> --addon <addonId> -o json

# Create or update a link (payload from API docs / dashboard export)
northflank update secret-link \
  --project <projectId> --secret <secretId> --addon <addonId> \
  -f secret-link.json

# Unlink addon from the project secret
northflank delete secret-link \
  --project <projectId> --secret <secretId> --addon <addonId>
```

To attach a **secret group** to a **service** so env vars or files are available at runtime, use `northflank update service runtime-environment` with the appropriate `secretMounts` (see [get runtime environment](https://northflank.com/docs/v1/api/project/services/get-service-runtime-environment.md) / application docs on inject secrets) or the Northflank UI.

## Runtime environment on services

The runtime environment for a service includes both inline variables and inherited secret groups.

```bash
# Get effective runtime env (merged from all sources)
northflank get service runtime-environment \
  --project <projectId> --service <serviceId> -o json

# Get details including which secret group each var comes from
northflank get service runtime-environment-details \
  --project <projectId> --service <serviceId> -o json

# Set inline runtime variables (merges with existing)
northflank update service runtime-environment \
  --project <projectId> --service <serviceId> \
  -i '{"variables":{"PORT":"8080","LOG_LEVEL":"info"}}'
```

For jobs:

```bash
northflank get job runtime-environment --project <projectId> --job <jobId> -o json
northflank update job runtime-environment --project <projectId> --job <jobId> -i '{"variables":{"KEY":"val"}}'
```

## Build arguments on services

Build arguments are passed to the Dockerfile build process (equivalent to Docker `--build-arg`).

```bash
# Get build arguments
northflank get service build-arguments \
  --project <projectId> --service <serviceId> -o json

# Get details including inheritance
northflank get service build-argument-details \
  --project <projectId> --service <serviceId> -o json

# Set build arguments
northflank update service build-arguments \
  --project <projectId> --service <serviceId> \
  -i '{"variables":{"NODE_ENV":"production","BUILD_TARGET":"prod"}}'
```
