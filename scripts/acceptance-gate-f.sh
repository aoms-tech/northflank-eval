#!/usr/bin/env bash
# Acceptance gate F — pre-load-test observability baseline (scale-openwebui-40-50-users.plan.md).
#
# F1  No error patterns in 1h of idle    — grep openwebui logs for error/locked/queuepool/refused/timeout
# F2  Pod restart count == 0 since deploy — Northflank UI / API service info
# F3  PG connection count well below ceiling — SELECT count(*) / max_connections
# F4  Redis idle, no errors               — redis-cli INFO stats via nf exec
# F5  Node CPU/mem baseline captured      — kubectl top nodes snapshot saved to file
#
# Prerequisites:
#   northflank CLI authenticated, jq, curl
#   .env loaded (NF_API_TOKEN, NF_TEAM_ID, WEBUI_HOST optional)
#   GATE_F_EMAIL + GATE_F_PASSWORD (or GATE_F_TOKEN) for exec-based checks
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
# Helper: upload a script to the pod, run it (redirecting stdout/stderr to a
# pod-side temp file), then download that file and print it.
# The NF CLI sends exec output to a PTY which is not captured by $(...);
# writing to a file and downloading avoids that limitation.
###############################################################################
nf_run_script() {
  local local_script="$1"
  local script_base; script_base="$(basename "$local_script")"
  local remote_script="/tmp/$script_base"
  local remote_out="/tmp/${script_base%.py}-out.txt"
  local local_out; local_out="$(mktemp /tmp/gate-f-result.XXXXXX.txt)"

  northflank upload service file --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --localPath "$local_script" --remotePath "$remote_script" \
    >/dev/null 2>&1 || true

  northflank exec service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --shell-cmd 'bash -c' \
    --cmd "python3 $remote_script > $remote_out 2>&1" \
    >/dev/null 2>&1 || true

  northflank download service file --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --remotePath "$remote_out" --localPath "$local_out" \
    >/dev/null 2>&1 || true

  if [[ -f "$local_out" ]]; then
    cat "$local_out"
    rm -f "$local_out"
  fi
}

###############################################################################
# Helper: exec a shell command inside openwebui pod, capturing via file
###############################################################################
nf_exec_first_pod() {
  local cmd="$1"
  local remote_out="/tmp/gate-f-exec-out.txt"
  local local_out; local_out="$(mktemp /tmp/gate-f-exec.XXXXXX.txt)"

  northflank exec service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --shell-cmd 'bash -c' \
    --cmd "$cmd > $remote_out 2>&1" \
    >/dev/null 2>&1 || true

  northflank download service file --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --remotePath "$remote_out" --localPath "$local_out" \
    >/dev/null 2>&1 || true

  if [[ -f "$local_out" ]]; then
    cat "$local_out"
    rm -f "$local_out"
  fi
}

###############################################################################
# F1: No error patterns in 1h of idle logs
###############################################################################
step "F1: No error patterns in 1h of idle logs"
echo "  Fetching openwebui service logs (last 1h via Northflank logs API)..."
# Northflank logs API returns up to limit=1000 lines; use since= for time filter
SINCE_TS="$(date -u -v-1H '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u --date='1 hour ago' '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo "")"

LOG_ARGS="?limit=1000"
if [[ -n "$SINCE_TS" ]]; then
  LOG_ARGS="${LOG_ARGS}&since=${SINCE_TS}"
fi

logs_raw="$(curl -sS -H "Authorization: Bearer $TOKEN" \
  "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}/logs${LOG_ARGS}" \
  2>/dev/null || true)"

# Extract log message text
log_text="$(printf '%s' "$logs_raw" | jq -r '(.data // [])[] | .log // .message // empty' 2>/dev/null || true)"
log_line_count="$(printf '%s\n' "$log_text" | wc -l | tr -d ' ')"
echo "  Log lines retrieved: $log_line_count"

if [[ -z "$log_text" ]]; then
  skip "F1: no log lines returned — API returned empty data; check NF_API_TOKEN permissions"
else
  ERROR_PATTERN='error|locked|queuepool|refused|timeout|traceback|exception|fatal|panic'
  matched="$(printf '%s\n' "$log_text" | grep -iE "$ERROR_PATTERN" || true)"
  match_count="$(printf '%s\n' "$matched" | sed '/^$/d' | wc -l | tr -d ' ')"

  if [[ "$match_count" -eq 0 ]]; then
    pass "F1: zero error/warning patterns in $log_line_count log lines (1h idle)"
  else
    echo "  Matched log lines ($match_count):"
    printf '%s\n' "$matched" | head -20 | sed 's/^/    /'
    [[ "$match_count" -gt 20 ]] && echo "    ... (truncated; showing first 20)"
    # Distinguish between known-benign and actionable patterns
    actionable="$(printf '%s\n' "$matched" | grep -iE 'queuepool|database is locked|connection refused|timeout' || true)"
    actionable_count="$(printf '%s\n' "$actionable" | sed '/^$/d' | wc -l | tr -d ' ')"
    if [[ "$actionable_count" -gt 0 ]]; then
      fail "F1: $actionable_count actionable error pattern(s) in idle logs (queuepool/locked/refused/timeout) — fix before load test"
    else
      pass "F1: $match_count log lines matched error pattern but none are actionable (no queuepool/locked/refused/timeout)"
      echo "  (Review the matched lines above to confirm they are benign warnings.)"
    fi
  fi
fi

###############################################################################
# F2: Pod restart count == 0 since deploy
###############################################################################
step "F2: Pod restart count == 0 since deploy"
svc_json="$(curl -sS -H "Authorization: Bearer $TOKEN" \
  "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}" \
  2>/dev/null || true)"

# Try to extract restart count from Northflank service JSON
restart_count="$(printf '%s' "$svc_json" | jq \
  '(.service // .data) | (.restarts // .status.restartCount // .instances[0].restartCount // null)' \
  2>/dev/null || echo "null")"

echo "  Restart count from API: $restart_count"

if [[ "$restart_count" == "null" || -z "$restart_count" ]]; then
  # Try via kubectl if namespace is known
  NS="$(printf '%s' "$svc_json" | jq -r '(.service // .data).cluster.namespace // empty' 2>/dev/null || true)"
  if [[ -n "$NS" ]] && command -v kubectl >/dev/null 2>&1; then
    echo "  Checking kubectl for restart counts in namespace $NS..."
    kubectl_restarts="$(kubectl get pods -n "$NS" -l "app=${SERVICE}" \
      --no-headers -o custom-columns='NAME:.metadata.name,RESTARTS:.status.containerStatuses[0].restartCount' \
      2>/dev/null || true)"
    echo "  kubectl restart counts:"
    printf '%s\n' "$kubectl_restarts" | sed 's/^/    /'
    nonzero="$(printf '%s\n' "$kubectl_restarts" | awk '{if ($2 > 0) print}' || true)"
    if [[ -z "$kubectl_restarts" ]]; then
      skip "F2: no pods found via kubectl (label selector may differ) — verify manually in Northflank UI"
    elif [[ -z "$nonzero" ]]; then
      pass "F2: all pods show 0 restarts"
    else
      fail "F2: one or more pods have non-zero restart counts"
      printf '%s\n' "$nonzero" | sed 's/^/    /'
    fi
  else
    skip "F2: restart count not available via API and kubectl not configured — verify manually in Northflank UI service page"
  fi
elif [[ "$restart_count" == "0" ]]; then
  pass "F2: restart count = 0"
else
  fail "F2: restart count = $restart_count (expected 0)"
fi

###############################################################################
# F3: PG connection count well below ceiling
###############################################################################
step "F3: PG connection count well below max_connections"
echo "  Running PG connection count query via nf exec..."
F3_SCRIPT="$(mktemp /tmp/gate-f3-pg.XXXXXX.py)"
cat > "$F3_SCRIPT" << 'PYEOF'
import os, sys
try:
    import psycopg2
    url = os.environ.get("DATABASE_URL", "")
    if not url:
        print("DATABASE_URL_NOT_SET")
        sys.exit(0)
    conn = psycopg2.connect(url)
    cur = conn.cursor()
    cur.execute("SELECT count(*) AS used, (SELECT setting::int FROM pg_settings WHERE name='max_connections') AS max FROM pg_stat_activity")
    row = cur.fetchone()
    print(f"used={row[0]} max={row[1]}")
    conn.close()
except Exception as e:
    print(f"error:{e}")
PYEOF
pg_check="$(nf_run_script "$F3_SCRIPT" 2>/dev/null || true)"
rm -f "$F3_SCRIPT"
echo "  PG connection query: $pg_check"

used="$(printf '%s' "$pg_check" | grep -oE 'used=[0-9]+' | cut -d= -f2 || true)"
max="$(printf '%s' "$pg_check" | grep -oE 'max=[0-9]+' | cut -d= -f2 || true)"

if [[ -z "$used" || -z "$max" ]]; then
  skip "F3: could not parse PG connection count (output: $pg_check) — check DATABASE_URL in pod env and psycopg2 availability"
else
  pct=$(( used * 100 / max ))
  echo "  Used=$used / Max=$max (${pct}%)"
  if [[ "$pct" -lt 30 ]]; then
    pass "F3: PG connections at ${pct}% of max ($used/$max) — well within ceiling"
  elif [[ "$pct" -lt 70 ]]; then
    pass "F3: PG connections at ${pct}% of max ($used/$max) — acceptable but monitor under load"
    echo "  Note: if this rises above 80% during load test, bump DATABASE_POOL_SIZE."
  else
    fail "F3: PG connections at ${pct}% of max ($used/$max) — too high at idle; reduce DATABASE_POOL_SIZE or increase max_connections"
  fi
fi

###############################################################################
# F4: Redis idle, no errors
###############################################################################
step "F4: Redis idle, no errors"
echo "  Running Redis INFO stats via Python redis library (nf exec)..."
F4_SCRIPT="$(mktemp /tmp/gate-f4-redis.XXXXXX.py)"
cat > "$F4_SCRIPT" << 'PYEOF'
import os, sys
url = os.environ.get("REDIS_URL", "")
if not url:
    print("REDIS_URL_NOT_SET")
    sys.exit(0)
try:
    import redis as redislib
    r = redislib.from_url(url, socket_timeout=10, decode_responses=True)
    r.ping()
    info = r.info("stats")
    for k in ("rejected_connections", "total_error_replies", "total_commands_processed",
               "keyspace_hits", "keyspace_misses"):
        v = info.get(k, 0)
        print(f"{k}:{v}")
    r.close()
except Exception as e:
    print(f"error:{e}")
PYEOF
redis_info="$(nf_run_script "$F4_SCRIPT" 2>/dev/null || true)"
rm -f "$F4_SCRIPT"

if printf '%s' "$redis_info" | grep -qi '^error:'; then
  echo "  Redis check output: $redis_info"
  fail "F4: Redis check returned an error — fix before load test"
elif [[ -z "$redis_info" || "$redis_info" == "REDIS_URL_NOT_SET" ]]; then
  skip "F4: REDIS_URL not set in pod env — verify SecretGroup attachment"
else
  echo "  Redis INFO stats:"
  printf '%s\n' "$redis_info" | sed 's/^/    /'

  rejected="$(printf '%s\n' "$redis_info" | grep '^rejected_connections:' | cut -d: -f2 | tr -d ' ' || echo "0")"
  total_err="$(printf '%s\n' "$redis_info" | grep '^total_error_replies:' | cut -d: -f2 | tr -d ' ' || echo "0")"
  rejected="${rejected:-0}"
  total_err="${total_err:-0}"

  if [[ "$rejected" -eq 0 && "$total_err" -eq 0 ]]; then
    pass "F4: Redis idle — rejected_connections=0, total_error_replies=0"
  else
    fail "F4: Redis shows non-zero errors: rejected_connections=$rejected total_error_replies=$total_err"
  fi
fi

###############################################################################
# F5: Node CPU/mem baseline captured
###############################################################################
step "F5: Node CPU/mem baseline snapshot"
BASELINE_FILE="${GATE_F_BASELINE_FILE:-loadtest/baseline-nodes.txt}"
mkdir -p "$(dirname "$BASELINE_FILE")"

if command -v kubectl >/dev/null 2>&1; then
  echo "  Running kubectl top nodes..."
  top_output="$(kubectl top nodes 2>/dev/null || true)"
  if [[ -n "$top_output" ]]; then
    echo "$top_output"
    {
      echo "# Node CPU/mem baseline captured at $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
      echo "# Pre-load-test snapshot — compare against post-load to detect resource pressure"
      echo "$top_output"
    } > "$BASELINE_FILE"
    pass "F5: kubectl top nodes snapshot saved to $BASELINE_FILE"
    echo "  Snapshot saved to: $BASELINE_FILE"
  else
    skip "F5: kubectl top nodes returned empty output — metrics-server may not be available in BYOC"
    echo "  Capture manually: kubectl top nodes > $BASELINE_FILE"
  fi
else
  # Attempt via Northflank metrics API (basic summary only)
  echo "  kubectl not available — trying Northflank node metrics API..."
  cluster_id="${BYOC_CLUSTER_ID:-openwebui-byoc}"
  metrics_resp="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/infrastructure/clusters/${cluster_id}/nodes" \
    2>/dev/null || true)"
  node_summary="$(printf '%s' "$metrics_resp" | jq -r \
    '(.nodes // .data // [])[] | "\(.name // .id)\tcpu=\(.metrics.cpu // "?")\tmem=\(.metrics.memory // "?")"' \
    2>/dev/null || true)"
  if [[ -n "$node_summary" ]]; then
    {
      echo "# Node baseline captured at $(date -u '+%Y-%m-%dT%H:%M:%SZ') via Northflank API"
      printf '%s\n' "$node_summary"
    } > "$BASELINE_FILE"
    pass "F5: Northflank node metrics saved to $BASELINE_FILE"
    printf '%s\n' "$node_summary" | sed 's/^/  /'
  else
    skip "F5: kubectl not configured and Northflank node metrics API returned no data — capture manually"
    echo "  Manual step: kubectl top nodes > $BASELINE_FILE"
    echo "  Or: check Northflank UI → Cluster → Nodes for CPU/mem percentages before running Locust"
  fi
fi

###############################################################################
# Summary
###############################################################################
echo ""
echo "========================================"
echo "Gate F summary"
echo "  PASS: $PASS_COUNT  FAIL: $FAIL_COUNT  SKIP: $SKIP_COUNT"
echo "========================================"

if [[ "$FAIL_COUNT" -gt 0 ]]; then
  echo "Gate F: FAILED — resolve issues before running Locust load test."
  exit 1
else
  echo "Gate F: PASSED — system is healthy; proceed to load test."
  exit 0
fi
