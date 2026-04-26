# Open WebUI on Northflank BYOC — Architecture

This document describes the infrastructure and deployment topology for Open WebUI running on Northflank's AWS Bring-Your-Own-Cloud (BYOC) platform.

## Overview

Open WebUI on Northflank BYOC is deployed as two separate environments within a single Northflank project:

1. **Static Production Environment** — a single, stable stack managed by scheduled template runs.
2. **Preview Environments** — ephemeral stacks spun up per PR, with prod data restored from backups, auto-torn down on PR close or 7-day idle.

This architecture keeps production isolated, allows realistic PR testing with production-like data, and avoids project sprawl.

---

## Section 1: Production Stack Topology

The production environment runs a high-availability stack with redundancy and persistent backup.

```mermaid
flowchart LR
    subgraph GH["GitHub"]
      Repo[(open-webui repo)]
    end

    subgraph NF["Northflank Project: openwebui"]
      direction TB

      subgraph PROD["Static prod environment"]
        direction TB
        OWUI["openwebui x2<br/>DeploymentService<br/>(ghcr.io/open-webui/open-webui)"]
        PGV["pgvector x1<br/>DeploymentService"]
        TIKA["tika x1<br/>DeploymentService"]

        PG[("PostgreSQL 16<br/>addon (HA)")]
        REDIS[("Redis 7<br/>addon")]
        MINIO[("MinIO<br/>addon")]

        SG[/"openwebui-secrets<br/>SecretGroup"/]
        BOOT["minio-bootstrap<br/>ManualJob"]
        CRON["pgvector-backup<br/>CronJob (daily)"]
      end
    end

    subgraph AWS["AWS BYOC"]
      EKS["EKS cluster<br/>r6a.xlarge pool (2-4)"]
      S3[("S3<br/>backup bucket")]
    end

    Repo -. image pull .-> OWUI
    OWUI --> PG
    OWUI --> REDIS
    OWUI --> MINIO
    OWUI --> PGV
    OWUI --> TIKA
    SG -. injects env .-> OWUI
    BOOT --> MINIO
    CRON --> PG
    CRON --> S3
    NF --- EKS
```

### Prod Components

| Component | Type | Purpose | Sizing |
|-----------|------|---------|--------|
| **openwebui** | DeploymentService | Open WebUI app (2 replicas for HA) | `nf-compute-200` CPU plan |
| **openwebui-pg** | PostgreSQL Addon | Application database | `nf-compute-200`, 10 GB storage |
| **openwebui-redis** | Redis Addon | Session store, real-time messaging | `nf-compute-200`, 4 GB storage |
| **openwebui-minio** | MinIO Addon | Document/file storage (S3-compatible) | `nf-compute-200`, 10 GB storage |
| **openwebui-pgvector** | DeploymentService | Self-hosted pgvector (RAG vector DB) | `nf-compute-200`, 1 replica, 10 GB ephemeral |
| **tika** | DeploymentService | Apache Tika for document extraction (RAG) | `nf-compute-200`, 1 replica, 1 GB ephemeral |
| **minio-bootstrap** | ManualJob | Creates `openwebui` bucket on MinIO | Runs once after MinIO is ready |
| **pgvector-backup** | CronJob | Daily pg_dump to S3 (3-90 day retention) | Runs 03:00 UTC daily |

### Secret Management

- **openwebui-secrets**: Project-scoped, restricted to the openwebui service. Injects DB/Redis/S3 connection strings via addon dependencies, plus app-level secrets (WEBUI_SECRET_KEY, OAuth creds, API keys).
- **pgvector-dump-secrets**: Read-only S3 credentials for the backup CronJob.

---

## Section 2: Preview Environment (Per PR)

A preview environment is an ephemeral copy of prod, deployed once per open/synchronize PR event, torn down on close or idle timeout. Preview environments run **downsized addons** (suitable for 1–3 concurrent reviews) and restore their database from the latest prod backup.

```mermaid
flowchart LR
    GH["GitHub PR<br/>opened against main"] -->|native PR trigger| BP["Northflank Preview Blueprint"]

    subgraph PR["Ephemeral env: pr-${id}"]
      direction TB

      subgraph ADDONS["Addons (downsized)"]
        PG2[("pgvector-pr-N<br/>nf-compute-50, 5GB")]
        R2[("redis-pr-N")]
        M2[("minio-pr-N")]
      end

      RJ["pg-restore-pr-N<br/>Init Job (pulls latest.dump from S3)"]
      OWUI2["openwebui-pr-N x1<br/>local auth, no OAuth"]
      PGV2["pgvector-pr-N x1"]
      TIKA2["tika-pr-N x1"]
      MB["minio-bootstrap-pr-N"]

      SG2[/"openwebui-secrets-pr-N<br/>(addon refs + preview API keys)"/]
    end

    PROD_S3[("Prod backup S3<br/>latest.dump")] --> RJ
    BP --> ADDONS
    BP --> SG2
    ADDONS --> RJ
    RJ --> OWUI2
    SG2 -. injects env .-> OWUI2
    PSS[/"preview-shared-secrets<br/>(project-level, manual)"/] -. inherited .-> SG2
    OWUI2 --> PG2
    OWUI2 --> R2
    OWUI2 --> M2
    OWUI2 --> PGV2
    OWUI2 --> TIKA2
    MB --> M2

    URL["Auto subdomain<br/>http--openwebui-pr-N--*.code.run"] --> OWUI2
```

### Preview Addon Sizing

All addons are downscaled relative to prod to fit 1–3 concurrent previews on the existing r6a.xlarge workload pool (autoscale 2–4):

| Addon | Plan | Storage | Replicas |
|-------|------|---------|----------|
| pgvector-pr-N | nf-compute-50 | 5 GB | 1 |
| redis-pr-N | nf-compute-50 | 512 MB | 1 |
| minio-pr-N | nf-compute-50 | 2 GB | 1 |

### Preview Services

- **openwebui-pr-N**: 1 replica, reduced CPU/memory vs. prod. **Local auth only** (Google OAuth env vars are unset, forcing local username/password fallback).
- **openwebui-pgvector-pr-N**, **tika-pr-N**: 1 replica each, same images as prod.

### Database Restore

1. **pg-restore-pr-N Init Job** waits for pgvector addon to be healthy.
2. Downloads latest timestamped dump from `s3://{bucket}/backups/pgvector/latest.dump` (or falls back to most recent dated backup).
3. Runs `pg_restore --clean --if-exists --no-owner` to restore into the preview addon.
4. Unblocks the openwebui service to start.

### Secret Injection

- **preview-shared-secrets** (project-scoped, manually provisioned): Preview-only API keys (OPENAI_API_KEY, WEBUI_SECRET_KEY, AWS Bedrock creds).
- **openwebui-secrets-pr-N** (preview-restricted): Addon connection strings + preview shared keys.

---

## Section 3: PR Lifecycle

```mermaid
sequenceDiagram
    participant Dev
    participant GH as GitHub
    participant NF as Northflank
    participant S3
    participant Reviewer

    Dev->>GH: open PR against main
    GH->>NF: webhook (PR opened)
    NF->>NF: run preview blueprint with args.name=pr-N
    NF->>NF: provision pg/redis/minio addons
    NF->>S3: pull latest.dump (Init Job)
    NF->>NF: pg_restore into pgvector-pr-N
    NF->>NF: start openwebui-pr-N + pgvector + tika
    NF-->>Reviewer: preview URL ready

    Dev->>GH: push commit
    GH->>NF: webhook (PR synchronize)
    NF->>NF: redeploy openwebui-pr-N (addons untouched)

    Note over NF: 7-day idle TTL backstop

    Dev->>GH: close / merge PR
    GH->>NF: webhook (PR closed)
    NF->>NF: tear down env (services + addons + PVCs + secret group)
```

### Events and Behavior

1. **PR Opened**: Blueprint runs with a PR-derived environment name (e.g., `pr-42`). Addons and services spin up; pg-restore seeds the DB from the latest prod backup.
2. **PR Synchronized** (new commit): openwebui service redeploys; addons remain untouched (idempotent re-run).
3. **Idle 7 Days**: Northflank auto-pauses, then deletes the environment.
4. **PR Closed**: Northflank tears down services, addons, PVCs, and the scoped secret group.

---

## Networking and Access

### URLs

- **Prod**: Northflank auto-assigned subdomain under the cluster wildcard (e.g., `http--openwebui--<ns>.<region>.code.run`).
- **Preview**: PR-specific subdomain (e.g., `http--openwebui-pr-42--<ns>.<region>.code.run`).

Both are public URLs fronted by Open WebUI's local username/password (no SSO in previews).

### Tailscale (Out of Scope — Pending Northflank Support)

Prod and preview environments are currently not exposed on the Tailnet. There is an open Northflank support ticket for exposing Tailscale pod sidecars in preview blueprints. Once resolved, a Tailscale exit/connector node can be added to the preview blueprint to make previews reachable under `tag:northflank`.

---

## Data Integrity and Cleanup

### Backup Pipeline

- Prod **pgvector-backup** CronJob runs daily at 03:00 UTC.
- Dumps are timestamped (`backups/pgvector/YYYY-MM-DDTHHMSS.sql.gz`).
- A symlink/copy at `backups/pgvector/latest.dump` provides a stable restore key.
- Retains 30 daily + 90 weekly dumps.

### Preview Teardown

1. Northflank deletes services, then addons, then their PVCs.
2. **Manual post-cleanup check** (if previews accumulate): `kubectl get pvc -n <ns> | grep pr-` should return nothing. Any orphaned PVCs indicate a Northflank cleanup issue and should be reported.

---

## Known Limitations

- **Tailscale**: Preview blueprints do not currently expose a Tailscale connector. Reviewers access previews via the public Northflank URL (gated by local auth). This is a temporary limitation pending Northflank support for pod sidecars in preview blueprints.
- **Concurrent Preview Limit**: With the current r6a.xlarge workload pool (2–4 autoscaled nodes), 1–3 concurrent previews are supported. Beyond that, node pool expansion may be required.
- **Database Size**: Previews restore from the latest prod pgvector snapshot, including chat history, documents, and embeddings. For large prod databases, restores may take several minutes.
- **Production Isolation**: Preview blueprints do not deploy to the prod environment; prod is only updated via direct template runs.

---

## Cost and Resource Estimations

### Prod Stack

- **Monthly cost**: ~$1,500–$2,000 (r6a.xlarge pool + 3 HA addons + EBS volumes).

### Per-Preview Stack (7-day lifecycle)

- **Hourly cost**: ~$40–$50 (single r6a.xlarge node; divided by concurrent previews).
- **Per-preview cost**: ~$7–$10 per day (1–3 concurrent, amortized).

---

## Implementation and Troubleshooting

### Deploying the Preview Blueprint

1. Ensure `.env` has `NF_API_TOKEN` set.
2. Provision `preview-shared-secrets` SecretGroup in Northflank UI (project-scoped, unrestricted).
3. Run: `./scripts/northflank-create-preview-blueprint.sh northflank/preview-blueprint.json`
4. Wire the GitHub PR trigger in Northflank UI (repo, base branch `main`, events: opened, synchronize, closed).
5. Open a test PR; confirm the preview environment appears in Northflank UI.

### Debugging a Failing Preview

- **Preview doesn't deploy**: Check the blueprint run logs in Northflank → Pipelines → Previews.
- **pg-restore Init Job fails**: Check its logs; common causes:
  - `latest.dump` not found in S3 (confirm prod backup CronJob is running).
  - Database connection string malformed (verify pgvector addon connection is injected).
  - Insufficient disk space in the preview pgvector addon.
- **openwebui service won't start**: Check its logs; verify all addon connections are injected via the secret group.

### Cleanup on Issues

If a preview environment doesn't tear down automatically:
1. In Northflank UI, manually delete the environment.
2. Check for orphaned PVCs: `kubectl get pvc -n <ns> | grep pr-<id>` and delete if needed.

---

## See Also

- [Northflank Preview Blueprints Documentation](https://northflank.com/docs/v1/application/preview-blueprints)
- [Open WebUI GitHub Repository](https://github.com/open-webui/open-webui)
- [Project README](../README.md) — deployment instructions and configuration reference.
