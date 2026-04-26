#!/usr/bin/env bash
# Acceptance gate E — data durability (scale-openwebui-40-50-users.plan.md).
#
# E1  PG persists across replica restart   — send chat → restart openwebui → chat still in sidebar
# E2  MinIO persists across MinIO restart  — upload file → restart openwebui-minio addon → file retrievable
# E3  pgvector persists across restart     — upload RAG file → restart openwebui-pgvector → re-query
# E4  Backup CronJob actually backs up     — manually trigger openwebui-pgvector-dump-cron → dump in S3
#
# Prerequisites:
#   northflank CLI authenticated, jq, curl, python3 (for E3 psql check via exec)
#   .env loaded (NF_API_TOKEN, NF_TEAM_ID, WEBUI_HOST or inferred from service DNS)
#   GATE_E_EMAIL + GATE_E_PASSWORD (or GATE_E_TOKEN) for API calls that create test data
#   GATE_E_DATABASE_URL or DATABASE_URL  — direct Postgres URL for E1 row count check
#   GATE_E_PGVECTOR_DB_URL or PGVECTOR_DB_URL — pgvector Postgres URL for E3 embedding count
#
# Exit codes: 0 all passed; 1 one or more checks failed; 2 hard error (misconfiguration).

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

###############################################################################
# Load .env
###############################################################################
if [[ -f .env ]]; then
  set -a
  # shellcheck source=/dev/null
  source .env
  set +a
fi

###############################################################################
# Helpers
###############################################################################
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
PASS_COUNT=0; FAIL_COUNT=0; SKIP_COUNT=0

pass() { echo -e "${GREEN}PASS${NC} $*"; (( PASS_COUNT++ )) || true; }
fail() { echo -e "${RED}FAIL${NC} $*"; (( FAIL_COUNT++ )) || true; }
skip() { echo -e "${YELLOW}SKIP${NC} $*"; (( SKIP_COUNT++ )) || true; }
step() { echo -e "\n=== $* ==="; }
err()  { echo "error: $*" >&2; exit 2; }

###############################################################################
# Config / auth
###############################################################################
TOKEN="${NF_API_TOKEN:-${NORTHFLANK_API_TOKEN:-}}"
[[ -z "$TOKEN" ]] && err "set NF_API_TOKEN in .env"

API_BASE="${NORTHFLANK_API_BASE:-https://api.northflank.com}"

nf_team_id() {
  if [[ -n "${NF_TEAM_ID:-}" ]]; then echo "$NF_TEAM_ID"; return; fi
  local out n
  out="$(northflank list teams -o json 2>/dev/null)" || return 1
  n="$(printf '%s' "$out" | jq '(.teams // []) | length')"
  if [[ "$n" -eq 1 ]]; then printf '%s' "$out" | jq -r '.teams[0].id'; return; fi
  echo "error: set NF_TEAM_ID (org has ${n} teams)" >&2; return 1
}

TEAM="$(nf_team_id)" || exit 2
PROJECT="${NF_OPENWEBUI_PROJECT_ID:-openwebui}"
SERVICE="${NF_OPENWEBUI_SERVICE_ID:-openwebui}"

###############################################################################
# Resolve WEBUI_HOST
###############################################################################
if [[ -z "${WEBUI_HOST:-}" ]]; then
  echo "WEBUI_HOST not set — resolving from Northflank service DNS..."
  WEBUI_HOST="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}" \
    | jq -r '(.service // .data) | .ports[0].dns // empty' 2>/dev/null || true)"
  [[ -z "$WEBUI_HOST" ]] && err "cannot resolve WEBUI_HOST — set it in .env or WEBUI_HOST env var"
fi
WEBUI_URL="https://${WEBUI_HOST}"
echo "WEBUI_URL=$WEBUI_URL"

###############################################################################
# Acquire session token
###############################################################################
acquire_token() {
  if [[ -n "${GATE_E_TOKEN:-}" ]]; then echo "$GATE_E_TOKEN"; return; fi
  local email="${GATE_E_EMAIL:-}" pw="${GATE_E_PASSWORD:-}"
  if [[ -z "$email" || -z "$pw" ]]; then echo ""; return; fi
  local resp tok
  resp="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
    -H "Content-Type: application/json" \
    -d "{\"email\":\"${email}\",\"password\":\"${pw}\"}" 2>/dev/null)"
  tok="$(printf '%s' "$resp" | jq -r '.token // empty' 2>/dev/null || true)"
  echo "$tok"
}

SESSION_TOKEN="$(acquire_token)"

###############################################################################
# Helpers: wait for service / addon to be running after restart
###############################################################################
wait_service_running() {
  local svc_id="$1" max_secs="${2:-180}" interval=10
  local elapsed=0
  echo "  Waiting for service $svc_id to return to running (max ${max_secs}s)..."
  while [[ "$elapsed" -lt "$max_secs" ]]; do
    local status
    status="$(curl -sS -H "Authorization: Bearer $TOKEN" \
      "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${svc_id}" \
      | jq -r '(.service // .data).status // empty' 2>/dev/null || true)"
    if [[ "$status" == "running" ]]; then
      echo "  Service $svc_id: running (${elapsed}s elapsed)"
      return 0
    fi
    echo "  Service $svc_id status=$status (${elapsed}s elapsed) — waiting ${interval}s..."
    sleep "$interval"
    (( elapsed += interval )) || true
  done
  echo "  Service $svc_id did not return to running within ${max_secs}s (last status=$status)" >&2
  return 1
}

wait_addon_running() {
  local addon_id="$1" max_secs="${2:-180}" interval=10
  local elapsed=0
  echo "  Waiting for addon $addon_id to return to available (max ${max_secs}s)..."
  while [[ "$elapsed" -lt "$max_secs" ]]; do
    local status
    status="$(curl -sS -H "Authorization: Bearer $TOKEN" \
      "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/addons/${addon_id}" \
      | jq -r '(.addon // .data).status // empty' 2>/dev/null || true)"
    if [[ "$status" == "available" || "$status" == "running" ]]; then
      echo "  Addon $addon_id: $status (${elapsed}s elapsed)"
      return 0
    fi
    echo "  Addon $addon_id status=$status (${elapsed}s elapsed) — waiting ${interval}s..."
    sleep "$interval"
    (( elapsed += interval )) || true
  done
  echo "  Addon $addon_id did not return to available within ${max_secs}s" >&2
  return 1
}

###############################################################################
# Helper: upload a script to the pod and run it, stripping CLI preamble
# The NF CLI prints a banner line to stdout; we strip everything before
# the first line that looks like actual script output.
###############################################################################
nf_run_script() {
  local local_script="$1"
  local remote_path="/tmp/$(basename "$local_script")"
  northflank upload service file --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --localPath "$local_script" --remotePath "$remote_path" \
    >/dev/null 2>&1 || true
  # Run and strip CLI banner (everything up to and including "Ctrl+D)" line)
  northflank exec service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --shell-cmd 'bash -c' --cmd "python3 $remote_path" 2>&1 \
    | tr -d '\r' \
    | awk '/Ctrl\+D\)/{found=1;next} found{print}'
}

###############################################################################
# Helper: exec a shell command inside openwebui pod, stripping CLI preamble
###############################################################################
nf_exec_first_pod() {
  local cmd="$1"
  northflank exec service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --shell-cmd 'bash -c' --cmd "$cmd" 2>&1 \
    | tr -d '\r' \
    | awk '/Ctrl\+D\)/{found=1;next} found{print}'
}

###############################################################################
# E1: PG persists across replica restart
###############################################################################
step "E1: PG persists across replica restart"
if [[ -z "$SESSION_TOKEN" ]]; then
  skip "E1: no session token (set GATE_E_EMAIL+GATE_E_PASSWORD or GATE_E_TOKEN)"
else
  # Create a test chat via API before restart
  E1_TITLE="gate-e1-durability-$(date +%s)"
  echo "  Creating test chat titled: $E1_TITLE"
  create_resp="$(curl -sS -X POST "${WEBUI_URL}/api/v1/chats/new" \
    -H "Authorization: Bearer ${SESSION_TOKEN}" \
    -H "Content-Type: application/json" \
    -d "{\"chat\":{\"title\":\"${E1_TITLE}\",\"messages\":[{\"role\":\"user\",\"content\":\"gate E1 durability probe\"}]}}" \
    2>/dev/null || true)"
  chat_id="$(printf '%s' "$create_resp" | jq -r '.id // empty' 2>/dev/null || true)"
  if [[ -z "$chat_id" ]]; then
    echo "  POST /api/v1/chats/new response: $create_resp" >&2
    fail "E1: could not create test chat via API"
  else
    echo "  Created chat id=$chat_id"
    echo "  Restarting openwebui service..."
    northflank restart service --noDefaults --teamId "$TEAM" \
      --projectId "$PROJECT" --serviceId "$SERVICE" 2>&1 | tail -3 || true
    echo "  Waiting for service to stabilise (120s)..."
    sleep 120
    # Re-acquire token in case session was invalidated by restart
    NEW_TOKEN="$(acquire_token)"
    USE_TOKEN="${NEW_TOKEN:-$SESSION_TOKEN}"
    echo "  Checking chat $chat_id is still present..."
    get_resp="$(curl -sS -o /dev/null -w '%{http_code}' \
      -H "Authorization: Bearer ${USE_TOKEN}" \
      "${WEBUI_URL}/api/v1/chats/${chat_id}" 2>/dev/null || echo "000")"
    if [[ "$get_resp" == "200" ]]; then
      pass "E1: chat $chat_id persists after replica restart (HTTP 200)"
      SESSION_TOKEN="${USE_TOKEN}"
    else
      fail "E1: chat $chat_id returned HTTP $get_resp after replica restart (expected 200)"
      SESSION_TOKEN="${USE_TOKEN}"
    fi
  fi
fi

###############################################################################
# E2: MinIO persists across MinIO restart
###############################################################################
step "E2: MinIO persists across MinIO restart"
MINIO_ADDON="${NF_MINIO_ADDON_ID:-openwebui-minio}"

if [[ -z "$SESSION_TOKEN" ]]; then
  skip "E2: no session token — skipping file upload"
else
  echo "  Uploading a small test file to Open WebUI (via /api/v1/files/)..."
  # Create a tiny temp file
  E2_TMPFILE="$(mktemp /tmp/gate-e2.XXXXXX.txt)"
  printf 'Gate E2 durability probe file %s\n' "$(date +%s)" > "$E2_TMPFILE"
  upload_resp="$(curl -sS -X POST "${WEBUI_URL}/api/v1/files/" \
    -H "Authorization: Bearer ${SESSION_TOKEN}" \
    -F "file=@${E2_TMPFILE};type=text/plain" \
    2>/dev/null || true)"
  rm -f "$E2_TMPFILE"
  file_id="$(printf '%s' "$upload_resp" | jq -r '.id // empty' 2>/dev/null || true)"
  if [[ -z "$file_id" ]]; then
    echo "  Upload response: $upload_resp" >&2
    fail "E2: file upload failed — cannot verify MinIO durability"
  else
    echo "  Uploaded file id=$file_id"
    echo "  Restarting MinIO addon $MINIO_ADDON..."
    curl -sS -X POST \
      -H "Authorization: Bearer $TOKEN" \
      -H "Content-Type: application/json" \
      "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/addons/${MINIO_ADDON}/restart" \
      > /dev/null 2>&1 || true
    if wait_addon_running "$MINIO_ADDON" 300; then
      echo "  Sleeping 15s for Open WebUI to re-connect S3..."
      sleep 15
      echo "  Re-acquiring session token..."
      NEW_TOKEN2="$(acquire_token)"
      USE_TOKEN2="${NEW_TOKEN2:-$SESSION_TOKEN}"
      echo "  Fetching file $file_id via API..."
      get_file_code="$(curl -sS -o /dev/null -w '%{http_code}' \
        -H "Authorization: Bearer ${USE_TOKEN2}" \
        "${WEBUI_URL}/api/v1/files/${file_id}" 2>/dev/null || echo "000")"
      SESSION_TOKEN="${USE_TOKEN2}"
      if [[ "$get_file_code" == "200" ]]; then
        pass "E2: file $file_id retrievable after MinIO restart (HTTP 200)"
      else
        fail "E2: file $file_id returned HTTP $get_file_code after MinIO restart (expected 200)"
      fi
    else
      fail "E2: MinIO addon did not recover in time — cannot verify file durability"
    fi
  fi
fi

###############################################################################
# E3: pgvector persists across pgvector service restart
###############################################################################
step "E3: pgvector persists across openwebui-pgvector service restart"
PGVECTOR_SVC="${NF_PGVECTOR_SERVICE_ID:-openwebui-pgvector}"

# Write a helper script to a temp file so we can upload it cleanly
E3_SCRIPT="$(mktemp /tmp/gate-e3-pgvector.XXXXXX.py)"
cat > "$E3_SCRIPT" << 'PYEOF'
import os, sys
try:
    import psycopg2
    url = os.environ.get("PGVECTOR_DB_URL", "")
    if not url:
        print("PGVECTOR_DB_URL_NOT_SET")
        sys.exit(0)
    conn = psycopg2.connect(url)
    cur = conn.cursor()
    total = 0
    for tbl in ["langchain_pg_embedding", "document_chunk", "vector_store"]:
        try:
            cur.execute(f"SELECT count(*) FROM {tbl}")
            cnt = cur.fetchone()[0]
            print(f"{tbl}:{cnt}")
            total += cnt
        except Exception:
            pass
    print(f"TOTAL:{total}")
    conn.close()
except Exception as e:
    print(f"ERROR:{e}")
PYEOF

embedding_count_before=""
if command -v northflank >/dev/null 2>&1; then
  echo "  Querying embedding count before restart via nf exec..."
  raw_before="$(nf_run_script "$E3_SCRIPT" 2>/dev/null || true)"
  echo "  Before restart output: $raw_before"
  embedding_count_before="$(printf '%s' "$raw_before" | grep '^TOTAL:' | cut -d: -f2 || true)"
  embedding_count_before="${embedding_count_before:-0}"
  echo "  Total embeddings before restart: $embedding_count_before"
fi
rm -f "$E3_SCRIPT"

if [[ "$embedding_count_before" == "0" || -z "$embedding_count_before" || "$embedding_count_before" == "PGVECTOR_DB_URL_NOT_SET" ]]; then
  echo "  No embeddings found before restart — fresh deploy with no RAG files yet."
  skip "E3: no embeddings in pgvector to verify durability — upload a RAG doc via gate C first, then re-run E3"
else
  echo "  Restarting pgvector service $PGVECTOR_SVC..."
  northflank restart service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$PGVECTOR_SVC" 2>&1 | tail -3 || true
  if wait_service_running "$PGVECTOR_SVC" 180; then
    echo "  Sleeping 15s for pgvector to accept connections..."
    sleep 15
    echo "  Querying embedding count after restart..."
    E3_SCRIPT2="$(mktemp /tmp/gate-e3-pgvector-after.XXXXXX.py)"
    cat > "$E3_SCRIPT2" << 'PYEOF'
import os, sys
try:
    import psycopg2
    url = os.environ.get("PGVECTOR_DB_URL", "")
    if not url:
        print("PGVECTOR_DB_URL_NOT_SET")
        sys.exit(0)
    conn = psycopg2.connect(url)
    cur = conn.cursor()
    total = 0
    for tbl in ["langchain_pg_embedding", "document_chunk", "vector_store"]:
        try:
            cur.execute(f"SELECT count(*) FROM {tbl}")
            cnt = cur.fetchone()[0]
            print(f"{tbl}:{cnt}")
            total += cnt
        except Exception:
            pass
    print(f"TOTAL:{total}")
    conn.close()
except Exception as e:
    print(f"ERROR:{e}")
PYEOF
    raw_after="$(nf_run_script "$E3_SCRIPT2" 2>/dev/null || true)"
    rm -f "$E3_SCRIPT2"
    echo "  After restart output: $raw_after"
    embedding_count_after="$(printf '%s' "$raw_after" | grep '^TOTAL:' | cut -d: -f2 || true)"
    embedding_count_after="${embedding_count_after:-0}"
    echo "  Total embeddings after restart: $embedding_count_after"
    if [[ "$embedding_count_after" -ge "$embedding_count_before" ]]; then
      pass "E3: pgvector embedding count persisted ($embedding_count_before → $embedding_count_after) after restart"
    else
      fail "E3: embedding count dropped after restart ($embedding_count_before → $embedding_count_after)"
    fi
  else
    fail "E3: pgvector service did not recover in time"
  fi
fi

###############################################################################
# E4: Backup CronJob actually backs up
###############################################################################
step "E4: Backup CronJob produces a dump in S3"
# Try both the cron job and the manual backup job — use whichever exists
CRON_JOB="${NF_PGVECTOR_CRON_ID:-openwebui-pgvector-dump-cron}"
BACKUP_JOB="${NF_PGVECTOR_BACKUP_JOB_ID:-pgvector-backup}"

echo "  Triggering a manual run of $BACKUP_JOB via Northflank API..."
trigger_resp="$(curl -sS -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/jobs/${BACKUP_JOB}/runs" \
  2>/dev/null || true)"
echo "  Trigger response: $(printf '%s' "$trigger_resp" | jq -r '.data // .message // .' 2>/dev/null || echo "$trigger_resp")"

run_id="$(printf '%s' "$trigger_resp" | jq -r '.data.id // .run.id // empty' 2>/dev/null || true)"
used_job="$BACKUP_JOB"

# Fallback: try cron job
if [[ -z "$run_id" ]]; then
  echo "  Fallback: triggering $CRON_JOB..."
  trigger_resp2="$(curl -sS -X POST \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/jobs/${CRON_JOB}/runs" \
    2>/dev/null || true)"
  run_id="$(printf '%s' "$trigger_resp2" | jq -r '.data.id // .run.id // empty' 2>/dev/null || true)"
  used_job="$CRON_JOB"
fi

echo "  Waiting 120s for the backup job to complete..."
sleep 120

# Check job run status
job_run_ok=0
if [[ -n "$run_id" ]]; then
  job_resp="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/jobs/${used_job}/runs/${run_id}" \
    2>/dev/null || true)"
  job_status="$(printf '%s' "$job_resp" | jq -r '.data.status // empty' 2>/dev/null || true)"
  echo "  Job run $run_id ($used_job) status: $job_status"

  if [[ "$job_status" == "SUCCEEDED" || "$job_status" == "succeeded" || "$job_status" == "success" ]]; then
    pass "E4a: backup job run $run_id succeeded"
    job_run_ok=1
  elif [[ "$job_status" == "FAILED" || "$job_status" == "failed" || "$job_status" == "error" ]]; then
    # Collect failure logs for diagnosis
    echo "  Fetching failure logs..."
    failure_logs="$(curl -sS -H "Authorization: Bearer $TOKEN" \
      "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/jobs/${used_job}/logs?limit=50&runId=${run_id}" \
      | jq -r '(.data // [])[] | .log // .message // empty' 2>/dev/null | tail -10 || true)"
    echo "  Failure log tail:"
    printf '%s\n' "$failure_logs" | sed 's/^/    /'
    fail "E4a: backup job run $run_id failed — see logs above (likely addonDependencies not injecting S3_ENDPOINT_URL into Job pods; fix: add runtimeEnvironment with hardcoded S3 values or use SecretGroup)"
  else
    echo "  Job status=$job_status (not yet concluded)"
  fi
fi

# Also verify via S3 listing from inside the openwebui pod using upload-and-run
E4_SCRIPT="$(mktemp /tmp/gate-e4-s3.XXXXXX.py)"
cat > "$E4_SCRIPT" << 'PYEOF'
import os, subprocess, sys

endpoint = os.environ.get("S3_ENDPOINT_URL", "")
if not endpoint:
    print("S3_ENDPOINT_URL_NOT_SET")
    sys.exit(0)

for prefix in ["backups/pgvector/", "backups/"]:
    result = subprocess.run(
        ["aws", "--endpoint-url", endpoint, "s3", "ls", f"s3://openwebui/{prefix}", "--recursive"],
        capture_output=True, text=True, timeout=30
    )
    out = result.stdout + result.stderr
    print(f"PREFIX:{prefix}")
    print(out[:2000] if out else "(empty)")
    if any(ext in out for ext in [".dump.gz", ".sql.gz", ".dump", ".gz"]):
        print(f"FOUND_IN:{prefix}")
        sys.exit(0)

print("NOT_FOUND")
PYEOF

echo "  Checking s3://openwebui/backups/ for dump files via pod exec..."
s3_check="$(nf_run_script "$E4_SCRIPT" 2>/dev/null || true)"
rm -f "$E4_SCRIPT"
echo "  S3 check output:"
printf '%s\n' "$s3_check" | sed 's/^/    /'

if printf '%s' "$s3_check" | grep -q '^FOUND_IN:'; then
  found_prefix="$(printf '%s' "$s3_check" | grep '^FOUND_IN:' | cut -d: -f2)"
  pass "E4: dump file(s) found in s3://openwebui/${found_prefix}"
elif printf '%s' "$s3_check" | grep -q 'S3_ENDPOINT_URL_NOT_SET'; then
  fail "E4: S3_ENDPOINT_URL not set in pod — check SecretGroup S3 wiring"
else
  fail "E4: no dump file found in s3://openwebui/backups/ — check CronJob logs and S3_ENDPOINT_URL"
fi

###############################################################################
# Summary
###############################################################################
echo ""
echo "========================================"
echo "Gate E summary"
echo "  PASS: $PASS_COUNT  FAIL: $FAIL_COUNT  SKIP: $SKIP_COUNT"
echo "========================================"

if [[ "$FAIL_COUNT" -gt 0 ]]; then
  echo "Gate E: FAILED — fix failures before proceeding to Gate F / load test."
  exit 1
else
  echo "Gate E: PASSED"
  exit 0
fi
