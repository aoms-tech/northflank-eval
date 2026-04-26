#!/usr/bin/env python3
"""Run inside the Open WebUI container — acceptance gate B (connectivity). See scripts/acceptance-gate-b.sh."""
from __future__ import annotations

import json
import os
import sys

import boto3
import psycopg2
import redis
import requests


def fail(msg: str) -> None:
    print(f"FAIL {msg}", flush=True)
    sys.exit(1)


def ok(msg: str) -> None:
    print(f"PASS {msg}", flush=True)


def main() -> None:
    # B1 — app DB
    dsn = os.environ.get("DATABASE_URL", "")
    if not dsn:
        fail("B1: DATABASE_URL unset")
    try:
        conn = psycopg2.connect(dsn)
        cur = conn.cursor()
        cur.execute(
            "SELECT tablename FROM pg_tables WHERE schemaname = 'public' AND tablename IN ('user','chat','auth')"
        )
        rows = {r[0] for r in cur.fetchall()}
        conn.close()
    except Exception as e:
        fail(f"B1: Postgres app DB: {e}")
    if not rows.intersection({"user", "chat", "auth"}):
        fail("B1: expected public tables user/chat/auth")
    ok("B1 app DB (user/chat/auth present)")

    # B2 — pgvector
    pgv = os.environ.get("PGVECTOR_DB_URL", "")
    if not pgv:
        fail("B2: PGVECTOR_DB_URL unset")
    try:
        conn = psycopg2.connect(pgv)
        cur = conn.cursor()
        cur.execute("SELECT extname FROM pg_extension")
        exts = {r[0] for r in cur.fetchall()}
        conn.close()
    except Exception as e:
        fail(f"B2: pgvector DB: {e}")
    if "vector" not in exts:
        fail("B2: vector extension missing")
    ok("B2 pgvector extension")

    # B3 — Redis
    rurl = os.environ.get("REDIS_URL", "")
    if not rurl:
        fail("B3: REDIS_URL unset")
    try:
        r = redis.from_url(rurl)
        if r.ping() is not True:
            fail("B3: Redis PING not True")
    except Exception as e:
        fail(f"B3: Redis: {e}")
    ok("B3 Redis PING")

    # B4 — MinIO / S3
    ep = os.environ.get("S3_ENDPOINT_URL", "")
    bucket = os.environ.get("S3_BUCKET_NAME", "openwebui")
    key = os.environ.get("S3_ACCESS_KEY_ID", "")
    sec = os.environ.get("S3_SECRET_ACCESS_KEY", "")
    region = os.environ.get("S3_REGION_NAME", "us-east-1")
    if not ep or not key or not sec:
        fail("B4: S3_* env incomplete")
    try:
        cli = boto3.client(
            "s3",
            endpoint_url=ep,
            aws_access_key_id=key,
            aws_secret_access_key=sec,
            region_name=region,
        )
        cli.list_objects_v2(Bucket=bucket, MaxKeys=1)
    except Exception as e:
        fail(f"B4: MinIO list: {e}")
    ok("B4 MinIO bucket reachable")

    # B5 — Tika
    try:
        rr = requests.get("http://tika:9998/version", timeout=10)
        rr.raise_for_status()
        if not rr.text.strip():
            fail("B5: empty Tika version body")
    except Exception as e:
        fail(f"B5: Tika: {e}")
    ok("B5 Tika /version")

    # B6 — LiteLLM models
    base = os.environ.get("OPENAI_API_BASE_URL", "").rstrip("/")
    okey = os.environ.get("OPENAI_API_KEY", "")
    if not base or not okey:
        fail("B6: OPENAI_API_BASE_URL / OPENAI_API_KEY unset")
    h = {"Authorization": f"Bearer {okey}"}
    try:
        mr = requests.get(f"{base}/models", headers=h, timeout=30)
        if mr.status_code != 200:
            fail(f"B6: models HTTP {mr.status_code}")
        if not mr.text.strip():
            fail("B6: empty models body")
    except Exception as e:
        fail(f"B6: models: {e}")
    ok("B6 LiteLLM /models")

    # B7 — embeddings
    model = os.environ.get("RAG_EMBEDDING_MODEL", "titan-embed-text-v1")
    try:
        er = requests.post(
            f"{base}/embeddings",
            headers={**h, "Content-Type": "application/json"},
            data=json.dumps({"model": model, "input": "hello"}),
            timeout=60,
        )
        if er.status_code != 200:
            fail(f"B7: embeddings HTTP {er.status_code}")
        data = er.json().get("data") or []
        emb = (data[0] or {}).get("embedding") or []
        if len(emb) != 1536:
            fail(f"B7: embedding dim {len(emb)} (want 1536)")
    except Exception as e:
        fail(f"B7: embeddings: {e}")
    ok("B7 LiteLLM embeddings (1536-dim)")

    print("--- Gate B summary: all checks passed ---")


if __name__ == "__main__":
    main()
