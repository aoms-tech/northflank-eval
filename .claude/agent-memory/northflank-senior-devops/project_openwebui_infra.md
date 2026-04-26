---
name: OpenWebUI Project Infrastructure
description: Northflank project structure, services, addons, and cluster config for the openwebui deployment
type: project
---

Org: brickeye (org-level API token in ~/.northflank/config.json)
Team: software (ID: software)
Project: openwebui (ID: openwebui)
Cluster: openwebui-byoc (BYOC, us-east-1, namespace ns-yjgs2y7dzs67)

**Services:**
- openwebui — deployment service, 2 replicas, ghcr.io/open-webui/open-webui:v0.9.2, port 8080, DNS: http--openwebui--yjgs2y7dzs67.yk8gmq7925.code.run
- openwebui-pgvector — deployment service, self-hosted pgvector for RAG
- tika — deployment service, Apache Tika for document extraction (internal)

**Addons:**
- openwebui-pg — PostgreSQL 16, 2 replicas, 10GB SSD, plan nf-compute-200, TLS enabled
- openwebui-redis — Redis 7.2.13
- openwebui-minio — MinIO

**Key secret group:** openwebui-secrets (environment-arguments type)
- DATABASE_URL injected via addon link from openwebui-pg: postgresql://<user>:<pass>@primary.openwebui-pg--yjgs2y7dzs67.yk8gmq7925.code.run:5432/<db>?sslmode=require
- PGVECTOR_DB_URL — separate pgvector instance
- REDIS_URL — from openwebui-redis addon link
- S3_ENDPOINT_URL — from openwebui-minio addon link
- OPENAI_API_BASE_URL — https://brickeye-ai-proxy.up.r... (AI proxy)
- WEBUI_URL — Northflank-assigned domain
- ENABLE_DB_MIGRATIONS=true, ENABLE_WEBSOCKET_SUPPORT, WEBSOCKET_MANAGER, WEBSOCKET_REDIS_LOCK_TIMEOUT set

**Why:** Production Open WebUI stack on BYOC cluster with Google OAuth, LiteLLM proxy, Tailscale networking.
**How to apply:** When debugging openwebui service issues, check openwebui-pg addon health first — DATABASE_URL points to internal Northflank DNS. The Peewee ORM connection (legacy path in open_webui/internal/db.py) runs at import time before uvicorn starts; any PG connectivity blip causes an instant exit code 1.
