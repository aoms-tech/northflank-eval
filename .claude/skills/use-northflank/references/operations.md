# Operations Reference

> **Northflank docs:** [llms.txt](https://northflank.com/docs/llms.txt). API topics: [Forwarding](https://northflank.com/docs/v1/api/forwarding.md), [Execute command](https://northflank.com/docs/v1/api/execute-command.md), [Log tailing](https://northflank.com/docs/v1/api/log-tailing.md), [Copy files](https://northflank.com/docs/v1/api/copy-files.md), [Retrieve metrics](https://northflank.com/docs/v1/api/retrieve-metrics.md). Application: [View logs](https://northflank.com/docs/v1/application/observe/view-logs.md), [Access running containers locally](https://northflank.com/docs/v1/application/run/access-running-containers-locally.md).

## Table of Contents

- [Logs](#logs)
- [Port-forwarding](#port-forwarding)
- [Exec and SSH](#exec-and-ssh)
- [File upload/download](#file-uploaddownload)
- [Scaling](#scaling)
- [Restart and pause/resume](#restart-and-pauseresume)
- [Volumes](#volumes)
- [Gradual rollouts](#gradual-rollouts)

## Logs

### Service logs

```bash
# Stream (tail) logs
northflank get service logs \
  --project <projectId> --service <serviceId> \
  -f

# Last N lines
northflank get service logs \
  --project <projectId> --service <serviceId> \
  --lineLimit 200 -o json

# Filter by text
northflank get service logs \
  --project <projectId> --service <serviceId> \
  --textIncludes "ERROR" --lineLimit 100

# Filter by regex
northflank get service logs \
  --project <projectId> --service <serviceId> \
  --regexIncludes "panic|fatal"

# Logs for a specific container
northflank get service logs \
  --project <projectId> --service <serviceId> \
  --container <containerId>

# Logs by time range
northflank get service logs \
  --project <projectId> --service <serviceId> \
  --startTime 2024-01-01T00:00:00Z --endTime 2024-01-01T01:00:00Z

# Build logs
northflank get service build-logs \
  --project <projectId> --service <serviceId>

# Service metrics
northflank get service metrics \
  --project <projectId> --service <serviceId> -o json
```

Log `--types` choices: `cdn`, `mesh`, `ingress`, `runtime`. Default is `runtime`.

### Addon logs

```bash
northflank get addon logs --project <projectId> --addon <addonId> -f
northflank get addon metrics --project <projectId> --addon <addonId> -o json
```

### Job logs

```bash
northflank get job logs --project <projectId> --job <jobId> -o json
northflank get job build-logs --project <projectId> --job <jobId>
northflank get job metrics --project <projectId> --job <jobId> -o json
```

## Port-forwarding

Port-forwarding tunnels a Northflank service or addon port to localhost.

```bash
# Forward a specific service
northflank forward service \
  --project <projectId> --service <serviceId>

# Forward a specific addon
northflank forward addon \
  --project <projectId> --addon <addonId>

# Forward all services and addons in a project
northflank forward all --project <projectId>
```

The CLI will prompt for which port to forward if there are multiple. Useful for connecting local tools to remote databases.

## Exec and SSH

```bash
# Interactive exec into a service container
northflank exec service \
  --project <projectId> --service <serviceId>

# Exec into a job container
northflank exec job \
  --project <projectId> --job <jobId>

# SSH into a service (if SSH is enabled)
northflank ssh --project <projectId> --service <serviceId>
```

## File upload/download

```bash
# Download a file from a service container
northflank download service file \
  --project <projectId> --service <serviceId> \
  --remotePath /app/data.csv --localPath ./data.csv

# Download from a job container
northflank download job file \
  --project <projectId> --job <jobId> \
  --remotePath /tmp/output.txt --localPath ./output.txt

# Upload a file to a service container
northflank upload service file \
  --project <projectId> --service <serviceId> \
  --localPath ./config.json --remotePath /app/config.json

# Upload to a job container
northflank upload job file \
  --project <projectId> --job <jobId> \
  --localPath ./data.csv --remotePath /tmp/data.csv
```

## Scaling

```bash
# Scale a service
northflank scale service \
  --project <projectId> --service <serviceId> \
  -i '{"instanceCount": 3}'

# Scale an addon (replica count)
northflank scale addon \
  --project <projectId> --addon <addonId> \
  -i '{"replicas": 2}'

# Scale a job
northflank scale job \
  --project <projectId> --job <jobId> \
  -i '{"instanceCount": 1}'
```

## Restart and pause/resume

```bash
# Restart a service (rolling restart)
northflank restart service --project <projectId> --service <serviceId>

# Restart an addon
northflank restart addon --project <projectId> --addon <addonId>

# Pause (stop) a service
northflank pause service --project <projectId> --service <serviceId>

# Resume (start) a paused service
northflank resume service --project <projectId> --service <serviceId>

# Pause / resume an addon
northflank pause addon --project <projectId> --addon <addonId>
northflank resume addon --project <projectId> --addon <addonId>

# Pause / resume a job
northflank pause job --project <projectId> --job <jobId>
northflank resume job --project <projectId> --job <jobId>

# Suspend a job (stops scheduled runs)
northflank suspend job --project <projectId> --job <jobId>
```

## Volumes

```bash
# List volumes
northflank list volumes --project <projectId> -o json

# Create a volume
northflank create volume \
  --project <projectId> \
  -i '{"name":"my-vol","spec":{"storage":10240,"storageClass":"ssd"}}'

# Get volume info
northflank get volume --project <projectId> --volume <volumeId> -o json

# Update a volume
northflank update volume --project <projectId> --volume <volumeId> -f volume.json

# Attach a volume to a service
northflank attach volume \
  --project <projectId> --volume <volumeId> --service <serviceId> \
  -i '{"mountPath":"/data"}'

# Detach a volume
northflank detach volume \
  --project <projectId> --volume <volumeId> --service <serviceId>
```

**Detach is destructive if the service writes to the volume — confirm with user before executing.**

```bash
# Backup a volume
northflank backup volume --project <projectId> --volume <volumeId>

# List volume backups
northflank get volume backups --project <projectId> --volume <volumeId> -o json

# Delete a volume
northflank delete volume --project <projectId> --volume <volumeId>
```

**Delete volume permanently destroys all stored data. Confirm with user before executing.**

## Gradual rollouts (team / account)

Gradual rollout strategies are **account-level** (not project-scoped). They require the **Account > GradualRollouts** API permissions. Use `-i` / `-f` with the payload shape from the API docs.

```bash
# Create a strategy
northflank create gradual-rollout-strategy -f gradual-rollout.json

# Update a strategy (see `northflank patch gradual-rollout-strategy -h` for the exact id flag on your CLI)
northflank patch gradual-rollout-strategy \
  --gradualRolloutStrategyId <strategyId> \
  -f patch.json

# Delete (completes rollout / removes the strategy)
northflank delete gradual-rollout-strategy --gradualRolloutStrategyId <strategyId>
```

See [create gradual rollout strategy](https://northflank.com/docs/v1/api/team/rollout-strategies/create-gradual-rollout-strategy.md) and the Application guide [Continuous integration and delivery](https://northflank.com/docs/v1/application/release/continuous-integration-and-delivery-on-northflank.md) for when to use rollouts on services.

**Deleting or changing a rollout strategy affects live traffic. Confirm with the user before executing.**
