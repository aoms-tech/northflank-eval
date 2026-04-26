# Open Web UI load tests (Locust)

This folder holds a **Locust** scenario aligned with the [scale-openwebui-40-50-users](../.cursor/plans/scale-openwebui-40-50-users.plan.md) plan: weighted tasks, custom **TTFB** metrics for SSE chat, and a default expectation that you run from **EC2 in `us-east-1`** (same region as the BYOC cluster) so p95 is not dominated by laptop Wi‑Fi.

## Setup

From the **repository root** (paths below match the plan and `locust -f loadtest/...`):

```bash
python3 -m venv loadtest/.venv && source loadtest/.venv/bin/activate
pip install -r loadtest/requirements.txt
```

Authentication (pick one):

- **API token:** export `WEBUI_TOKEN` (Bearer value from Open WebUI).
- **Password:** export `WEBUI_EMAIL` and `WEBUI_PASSWORD`.
- **CSV:** create `users.csv` (gitignored) with header `email,password` and one row per virtual user.

Optional: `CHAT_MODEL` — model id sent to `/api/chat/completions` (default: first model from `/api/models`).

## Resolve the host

```bash
export WEBUI_HOST="$(northflank get service \
  --projectId openwebui --serviceId openwebui -o json \
  | jq -r '.data.ports[0].dns')"
echo "https://${WEBUI_HOST}"
```

## Run (prefer EC2 us-east-1)

```bash
# Baseline (5 min, 50 users) — run before and after infra changes for comparison
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 1 -t 5m --autostart --html loadtest/baseline.html --csv loadtest/baseline

# Smoke
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 5 -r 1 -t 2m --autostart

# Target load (15 min)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 1 -t 15m --autostart --html loadtest/target.html --csv loadtest/target

# Spike (50 users in 30s ramp — thundering herd / pool check)
locust -f loadtest/locustfile.py --host "https://${WEBUI_HOST}" \
  -u 50 -r 5 -t 5m --autostart --html loadtest/spike.html --csv loadtest/spike
```

Open the Locust web UI at `http://localhost:8089` if you omit `--autostart`.

## Metrics

The Locust table includes synthetic rows:

- **`chat_completion_ttfb`** — time to first byte of the SSE body (milliseconds).
- **`chat_completion_full`** — full stream duration (not a pass/fail SLA by itself).

## Success criteria (from plan)

On the **15-minute / 50-user** run: errors **&lt; 0.5%**; non-chat tasks **0** errors; `list_chats` / `open_chat` p95 **&lt; 400 ms**; `chat_completion_ttfb` p95 **&lt; 2 s**; `upload_rag_file` p95 **&lt; 5 s** for the 1 MB placeholder. Confirm no `database is locked` / `QueuePool` exhaustion in Open WebUI logs. Run **acceptance gates** in the plan document before treating load numbers as valid.
