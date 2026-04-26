# Secrets & Environment Variables Reference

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

## Secret links

Secret links attach a secret group (project or global) to a service or job, making its variables available at runtime.

```bash
# Get secret links for a service
northflank get secret-link \
  --project <projectId> --service <serviceId> -o json

# Create a secret link (attach secret group to service)
# Use the Northflank API directly or the web console for secret link creation;
# the CLI manages links via the service's runtime-environment update.
```

For linking, use `northflank update service runtime-environment` with `secretMounts` in the payload, or manage via the Northflank dashboard.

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
