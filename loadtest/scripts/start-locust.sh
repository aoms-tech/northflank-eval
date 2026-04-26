#!/usr/bin/env bash
# Start Locust web UI targeting the deployed Open WebUI.
#
# Usage:
#   bash loadtest/scripts/start-locust.sh
#   LOCUST_PORT=9090 bash loadtest/scripts/start-locust.sh
#
# Auth (in priority order):
#   1. users.csv present → each VU signs in as a unique test user (best for realistic load)
#      Run: bash loadtest/scripts/create-test-users.sh [N]  to provision them first
#   2. WEBUI_TOKEN → all VUs share one pre-fetched bearer token (fast, single user)
#   3. WEBUI_EMAIL + WEBUI_PASSWORD → sign in once, share token across VUs
#
# WEBUI_URL is resolved from Northflank automatically if not set.

set -euo pipefail

_SCRIPT="${BASH_SOURCE[0]:-${(%):-%x}}"
REPO_ROOT="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"
LOADTEST_DIR="$REPO_ROOT/loadtest"
LOCUSTFILE="$LOADTEST_DIR/locustfile.py"
[[ -f "$REPO_ROOT/.env" ]] && set -a && source "$REPO_ROOT/.env" && set +a

WEBUI_EMAIL="${WEBUI_EMAIL:-admin@brickeye.com}"
WEBUI_URL="${WEBUI_URL:-}"
LOCUST_PORT="${LOCUST_PORT:-8089}"
RESULTS_DIR="$LOADTEST_DIR/results"
USERS_CSV="$LOADTEST_DIR/users.csv"
mkdir -p "$RESULTS_DIR"

# ---- resolve WEBUI_URL from Northflank if not set --------------------------
if [[ -z "$WEBUI_URL" ]]; then
  nf_token="${NF_API_TOKEN:-}"
  if [[ -n "$nf_token" ]]; then
    echo "Resolving WEBUI_URL from Northflank …" >&2
    dns="$(curl -sS \
      -H "Authorization: Bearer ${nf_token}" \
      "https://api.northflank.com/v1/projects/openwebui/services/openwebui" \
      | jq -r '.data.ports[0].dns // empty' 2>/dev/null || true)"
    [[ -n "$dns" ]] && WEBUI_URL="https://${dns}"
  fi
fi

if [[ -z "$WEBUI_URL" ]]; then
  echo "error: WEBUI_URL is not set and could not be resolved from Northflank." >&2
  echo "  Set WEBUI_URL=https://<host> in .env or export it before running." >&2
  exit 1
fi

# ---- auth mode selection ---------------------------------------------------
AUTH_MODE=""
if [[ -f "$USERS_CSV" ]] && [[ "$(wc -l < "$USERS_CSV")" -gt 1 ]]; then
  # CSV has at least one data row beyond the header
  USER_COUNT=$(( $(wc -l < "$USERS_CSV") - 1 ))
  AUTH_MODE="csv"
elif [[ -n "${WEBUI_TOKEN:-}" ]]; then
  AUTH_MODE="token"
elif [[ -n "${WEBUI_PASSWORD:-}" ]]; then
  AUTH_MODE="password"
else
  echo "error: no auth credentials found." >&2
  echo "  Option A (recommended): bash loadtest/scripts/create-test-users.sh [N]" >&2
  echo "  Option B: export WEBUI_TOKEN=<bearer-token>" >&2
  echo "  Option C: set WEBUI_PASSWORD in .env (runs as single admin user)" >&2
  exit 1
fi

# ---- for password mode: sign in once so VUs don't all hit auth at spawn ----
if [[ "$AUTH_MODE" == "password" ]]; then
  echo "Signing in as ${WEBUI_EMAIL} to obtain a shared bearer token …" >&2
  signin_out="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg e "$WEBUI_EMAIL" --arg p "$WEBUI_PASSWORD" '{email:$e,password:$p}')")"
  WEBUI_TOKEN="$(printf '%s' "$signin_out" | jq -r '.token // empty' 2>/dev/null || true)"
  if [[ -z "$WEBUI_TOKEN" ]]; then
    echo "error: sign-in failed. Response:" >&2
    printf '%s\n' "$signin_out" >&2
    exit 1
  fi
  AUTH_MODE="token"
  echo "Signed in OK." >&2
fi

# ---- pre-fetch tokens for csv mode so VUs don't all sign in simultaneously -
TOKENS_CSV="$LOADTEST_DIR/tokens.csv"
if [[ "$AUTH_MODE" == "csv" ]]; then
  echo "Pre-fetching tokens for ${USER_COUNT} users (sequential, avoids rate limits) …" >&2
  printf 'email,token\n' > "$TOKENS_CSV"
  fail_count=0
  while IFS=',' read -r email password; do
    [[ "$email" == "email" ]] && continue                       # skip header
    [[ "$password" == "EXISTING-RESET-REQUIRED" ]] && continue  # skip broken rows
    resp="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
      -H "Content-Type: application/json" \
      -d "$(jq -n --arg e "$email" --arg p "$password" '{email:$e,password:$p}')")"
    tok="$(printf '%s' "$resp" | jq -r '.token // empty' 2>/dev/null || true)"
    if [[ -n "$tok" ]]; then
      printf '%s,%s\n' "$email" "$tok" >> "$TOKENS_CSV"
    else
      echo "  warning: sign-in failed for ${email}" >&2
      (( fail_count++ )) || true
    fi
    sleep 0.4   # stay well under Open WebUI's per-IP rate limit (~5 req/min window)
  done < "$USERS_CSV"
  ok_count=$(( $(wc -l < "$TOKENS_CSV") - 1 ))
  echo "Pre-fetch complete: ${ok_count} tokens ready, ${fail_count} failed." >&2
  if [[ "$ok_count" -lt 1 ]]; then
    echo "error: no valid tokens — aborting." >&2
    exit 1
  fi
fi

# ---- locate locust binary --------------------------------------------------
LOCUST_BIN="$LOADTEST_DIR/.venv/bin/locust"
if [[ ! -x "$LOCUST_BIN" ]]; then
  echo "locust not found at $LOCUST_BIN — installing …" >&2
  python3 -m venv "$LOADTEST_DIR/.venv"
  "$LOADTEST_DIR/.venv/bin/pip" install -q -r "$LOADTEST_DIR/requirements.txt"
fi

# ---- run -------------------------------------------------------------------
RUN_LABEL="$(date +%Y%m%dT%H%M%S)"
echo >&2
echo "Target  : $WEBUI_URL" >&2
if [[ "$AUTH_MODE" == "csv" ]]; then
  echo "Auth    : users.csv (${USER_COUNT} unique users — each VU signs in independently)" >&2
else
  echo "Auth    : shared token (single user — all VUs)" >&2
fi
echo "Results : $RESULTS_DIR/${RUN_LABEL}_*" >&2
echo "Web UI  : http://localhost:${LOCUST_PORT}" >&2
echo >&2

exec env \
  WEBUI_EMAIL="" \
  WEBUI_PASSWORD="" \
  WEBUI_TOKEN="${WEBUI_TOKEN:-}" \
  "$LOCUST_BIN" \
    -f "$LOCUSTFILE" \
    --host "$WEBUI_URL" \
    --web-port "$LOCUST_PORT" \
    --html "$RESULTS_DIR/${RUN_LABEL}.html" \
    --csv "$RESULTS_DIR/${RUN_LABEL}"
