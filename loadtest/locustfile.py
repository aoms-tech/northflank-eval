"""
Locust load tests for Open WebUI (50-VU style scenario).

Environment (set before `locust`):
  WEBUI_EMAIL / WEBUI_PASSWORD — password auth (signin)
  or WEBUI_TOKEN — Bearer token (skips signin)
Optional:
  CHAT_MODEL — model id for /api/chat/completions (default: first model from /api/models)

Token pre-fetch (recommended for large VU counts to avoid auth rate limiting):
  Run start-locust.sh — it pre-signs all users from users.csv and writes tokens.csv.
  on_start() will pop a token from that pool instead of making a live auth call.
"""

from __future__ import annotations

import csv
import json
import os
import threading
import time
from pathlib import Path

import requests
from locust import HttpUser, between, events, task

_token_lock = threading.Lock()
_token_pool: list[str] = []


@events.init.add_listener
def _load_token_pool(environment, **_kw) -> None:
    tokens_csv = Path(__file__).resolve().parent / "tokens.csv"
    if not tokens_csv.is_file():
        return
    with tokens_csv.open(newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            t = row.get("token", "").strip()
            if t:
                _token_pool.append(t)
    if _token_pool:
        print(f"[locustfile] Loaded {len(_token_pool)} pre-fetched tokens from tokens.csv")


def _fire_request_event(
    *,
    request_type: str,
    name: str,
    response_time: float,
    response_length: int,
    exception: Exception | None,
) -> None:
    events.request.fire(
        request_type=request_type,
        name=name,
        response_time=response_time,
        response_length=response_length,
        exception=exception,
    )


class OpenWebUIUser(HttpUser):
    wait_time = between(3, 10)

    def on_start(self) -> None:
        self.chat_model = os.environ.get("CHAT_MODEL", "").strip()

        # 1. Pre-fetched token pool (avoids concurrent sign-in rate limiting)
        with _token_lock:
            if _token_pool:
                self.token: str | None = _token_pool.pop(0)
                self.client.headers.update({"Authorization": f"Bearer {self.token}"})
                return

        # 2. Single shared token passed via env
        self.token = os.environ.get("WEBUI_TOKEN") or None
        if self.token:
            self.client.headers.update({"Authorization": f"Bearer {self.token}"})
            return

        # 3. Live sign-in using users.csv or WEBUI_EMAIL+WEBUI_PASSWORD
        email = os.environ.get("WEBUI_EMAIL", "")
        password = os.environ.get("WEBUI_PASSWORD", "")
        users_csv = Path(__file__).resolve().parent / "users.csv"
        if not email and users_csv.is_file():
            with users_csv.open(newline="", encoding="utf-8") as f:
                rows = list(csv.DictReader(f))
            if rows:
                idx = abs(hash(id(self))) % len(rows)
                row = rows[idx]
                email = row.get("email", "").strip()
                password = row.get("password", "").strip()
        if not email or not password:
            raise RuntimeError(
                "Set WEBUI_TOKEN or WEBUI_EMAIL+WEBUI_PASSWORD (or loadtest/users.csv)."
            )
        with self.client.post(
            "/api/v1/auths/signin",
            json={"email": email, "password": password},
            catch_response=True,
            name="signin",
        ) as r:
            if r.status_code != 200:
                r.failure(f"signin HTTP {r.status_code}")
                return
            try:
                data = r.json()
            except json.JSONDecodeError:
                r.failure("signin: not JSON")
                return
            token = data.get("token")
            if not token:
                r.failure("signin: no token in body")
                return
            self.token = token
            self.client.headers.update({"Authorization": f"Bearer {self.token}"})

    def _ensure_model(self) -> str:
        if self.chat_model:
            return self.chat_model
        for path in ("/api/v1/models", "/api/models", "/api/v1/models/"):
            with self.client.get(path, name="list_models", catch_response=True) as r:
                if r.status_code != 200:
                    continue
                try:
                    data = r.json()
                except json.JSONDecodeError:
                    continue
                models = data.get("data") or data.get("models") or []
                if isinstance(models, list) and models:
                    mid = models[0].get("id") or models[0].get("name")
                    if mid:
                        self.chat_model = mid
                        return self.chat_model
                break
        return "gpt-4o-mini"

    @task(10)
    def chat_completion(self) -> None:
        if not self.token:
            return
        model = self._ensure_model()
        payload = {
            "model": model,
            "messages": [{"role": "user", "content": "Say hello in exactly five words."}],
            "stream": True,
        }
        url = f"{self.host}/api/chat/completions"
        headers = dict(self.client.headers)
        headers.setdefault("Content-Type", "application/json")
        t0 = time.perf_counter()
        ttfb_ms: float | None = None
        total_len = 0
        exc: Exception | None = None
        try:
            with requests.post(
                url,
                json=payload,
                headers=headers,
                stream=True,
                timeout=120,
            ) as resp:
                if resp.status_code != 200:
                    exc = Exception(f"chat HTTP {resp.status_code}")
                else:
                    for chunk in resp.iter_content(chunk_size=1):
                        if chunk:
                            if ttfb_ms is None:
                                ttfb_ms = (time.perf_counter() - t0) * 1000.0
                            total_len += len(chunk)
                            if total_len > 8 and ttfb_ms is not None:
                                break
                    for _ in resp.iter_content(chunk_size=8192):
                        total_len += len(_)
        except requests.RequestException as e:
            exc = e
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        if ttfb_ms is not None:
            _fire_request_event(
                request_type="SSE",
                name="chat_completion_ttfb",
                response_time=ttfb_ms,
                response_length=0,
                exception=exc,
            )
        _fire_request_event(
            request_type="SSE",
            name="chat_completion_full",
            response_time=elapsed_ms,
            response_length=total_len,
            exception=exc,
        )

    @task(5)
    def list_chats(self) -> None:
        if not self.token:
            return
        self.client.get("/api/v1/chats/", name="list_chats")

    @task(4)
    def open_chat(self) -> None:
        if not self.token:
            return
        with self.client.get("/api/v1/chats/", name="list_chats_for_open", catch_response=True) as r:
            if r.status_code != 200:
                return
            try:
                data = r.json()
            except json.JSONDecodeError:
                return
        chats = data if isinstance(data, list) else data.get("chats") or data.get("data") or []
        if not chats:
            return
        cid = chats[0].get("id")
        if cid:
            self.client.get(f"/api/v1/chats/{cid}", name="open_chat")

    @task(1)
    def upload_rag_file(self) -> None:
        """Upload a valid 1MB PDF for RAG ingestion — skips if token missing."""
        if not self.token:
            return
        pdf_path = Path(__file__).resolve().parent / "loadtest-1mb.pdf"
        pdf = pdf_path.read_bytes()
        files = {"file": ("loadtest-1mb.pdf", pdf, "application/pdf")}
        self.client.post("/api/v1/files/", files=files, name="upload_rag_file")

    @task(2)
    def query_rag(self) -> None:
        if not self.token:
            return
        model = self._ensure_model()
        payload = {
            "model": model,
            "messages": [
                {
                    "role": "user",
                    "content": "Summarize any uploaded context in one sentence.",
                }
            ],
            "stream": True,
        }
        url = f"{self.host}/api/chat/completions"
        headers = dict(self.client.headers)
        headers.setdefault("Content-Type", "application/json")
        t0 = time.perf_counter()
        ttfb_ms: float | None = None
        total_len = 0
        exc: Exception | None = None
        try:
            with requests.post(
                url,
                json=payload,
                headers=headers,
                stream=True,
                timeout=120,
            ) as resp:
                if resp.status_code != 200:
                    exc = Exception(f"rag chat HTTP {resp.status_code}")
                else:
                    for chunk in resp.iter_content(chunk_size=1):
                        if chunk:
                            if ttfb_ms is None:
                                ttfb_ms = (time.perf_counter() - t0) * 1000.0
                            total_len += len(chunk)
                            if total_len > 8:
                                break
                    for _ in resp.iter_content(chunk_size=8192):
                        total_len += len(_)
        except requests.RequestException as e:
            exc = e
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        if ttfb_ms is not None:
            _fire_request_event(
                request_type="SSE",
                name="query_rag_ttfb",
                response_time=ttfb_ms,
                response_length=0,
                exception=exc,
            )
        _fire_request_event(
            request_type="SSE",
            name="query_rag_full",
            response_time=elapsed_ms,
            response_length=total_len,
            exception=exc,
        )
