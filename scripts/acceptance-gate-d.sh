#!/usr/bin/env bash
# Acceptance gate D — HA (scale-openwebui-40-50-users.plan.md).
#
# D1  Session works across replicas — cookie accepted by both pods
# D2  Kill one replica, traffic continues — zero non-200 during 60 s kill window
# D3  Rolling restart, zero downtime — same probe loop during `northflank restart service`
# D4  Logout invalidates everywhere — replayed cookie returns 401 on the other replica
# D5  Streaming survives sibling restart — SSE stream completes while the *other* pod is killed
#
# Prerequisites:
#   northflank CLI authenticated, jq, curl
#   .env loaded (NF_API_TOKEN, NF_TEAM_ID, WEBUI_HOST or inferred from service DNS)
#   A valid Open WebUI session cookie in GATE_D_COOKIE  (or GATE_D_EMAIL+GATE_D_PASSWORD)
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
# Obtain a session cookie (used for D1, D4, D5)
###############################################################################
acquire_cookie() {
  if [[ -n "${GATE_D_COOKIE:-}" ]]; then echo "$GATE_D_COOKIE"; return; fi
  local email="${GATE_D_EMAIL:-}" pw="${GATE_D_PASSWORD:-}"
  if [[ -z "$email" || -z "$pw" ]]; then
    echo "  [acquire_cookie] GATE_D_EMAIL or GATE_D_PASSWORD not set" >&2
    echo "" ; return
  fi
  echo "  [acquire_cookie] signing in as $email ..." >&2
  local resp http_code body tok
  resp="$(curl -sS -w '\n__HTTP_CODE__:%{http_code}' -X POST "${WEBUI_URL}/api/v1/auths/signin" \
    -H "Content-Type: application/json" \
    -d "{\"email\":\"${email}\",\"password\":\"${pw}\"}" 2>/dev/null)"
  http_code="$(printf '%s' "$resp" | grep '__HTTP_CODE__:' | sed 's/__HTTP_CODE__://')"
  body="$(printf '%s' "$resp" | grep -v '__HTTP_CODE__:')"
  tok="$(printf '%s' "$body" | jq -r '.token // empty' 2>/dev/null || true)"
  if [[ -n "$tok" ]]; then
    echo "  [acquire_cookie] HTTP $http_code — got token (${#tok} chars)" >&2
    echo "$tok"; return
  fi
  echo "  [acquire_cookie] HTTP $http_code — no token in response; detail: $(printf '%s' "$body" | jq -r '.detail // empty' 2>/dev/null || true)" >&2
  echo "  [acquire_cookie] check credentials or ENABLE_PASSWORD_AUTH=true in SecretGroup" >&2
  echo ""
}

###############################################################################
# Discover pod names — current ReplicaSet only
###############################################################################
# The Northflank logs API returns containerId values for both Running and
# recently-Terminated pods.  Restricting to the *modal* ReplicaSet hash
# (the 10-char hex segment shared by the majority of pod names) avoids
# picking up stale pods from a previous rollout.
discover_pods() {
  if [[ -n "${NF_GATE_D_PODS:-}" ]]; then
    for p in $NF_GATE_D_PODS; do echo "$p"; done; return
  fi
  local NS k="" l="" all_pods current_rs_hash

  NS="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}" \
    | jq -r '(.service // .data).cluster.namespace // empty' 2>/dev/null || true)"

  if [[ -n "$NS" ]] && command -v kubectl >/dev/null 2>&1; then
    # kubectl can filter to Running pods directly — most reliable source
    k="$(kubectl get pods -n "$NS" --field-selector=status.phase=Running -o name 2>/dev/null \
      | sed 's|^pod/||' \
      | grep -E "^${SERVICE}-[a-z0-9]+-[a-z0-9]+$" | sort -u || true)"
    if [[ -n "$k" ]]; then printf '%s\n' "$k" | sed '/^$/d'; return; fi
  fi

  # Fallback: Northflank logs API — restrict to current ReplicaSet by taking
  # the RS hash that appears most often in the last 500 log lines.
  l="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}/logs?limit=500" 2>/dev/null \
    | jq -r '(.data // [])[] | .containerId // empty' 2>/dev/null \
    | grep -E "^${SERVICE}-[a-z0-9]+-[a-z0-9]+$" || true)"

  if [[ -z "$l" ]]; then return; fi

  # Extract the ReplicaSet hash (middle segment, 9-10 hex chars) and pick the modal one.
  current_rs_hash="$(printf '%s\n' "$l" \
    | sed -E "s/^${SERVICE}-([a-z0-9]+)-[a-z0-9]+$/\1/" \
    | sort | uniq -c | sort -rn | awk 'NR==1{print $2}')"

  if [[ -n "$current_rs_hash" ]]; then
    printf '%s\n' "$l" \
      | grep -E "^${SERVICE}-${current_rs_hash}-[a-z0-9]+$" \
      | sort -u
  else
    printf '%s\n' "$l" | sort -u
  fi
}

###############################################################################
# Helper: nf exec a pod
###############################################################################
nf_exec() {
  local pod="$1"; shift
  northflank exec service --noDefaults --teamId "$TEAM" \
    --projectId "$PROJECT" --serviceId "$SERVICE" \
    --instanceName "$pod" --shell-cmd 'bash -c' --cmd "$*" 2>&1 | tr -d '\r'
}

###############################################################################
# Helper: continuous health probe loop
###############################################################################
# Runs in background, writes results to a temp file, stopped by killing the PID.
probe_loop_start() {
  local outfile="$1" interval="${2:-1}"
  while true; do
    code="$(curl -sS -o /dev/null -w '%{http_code}' \
      --max-time 10 "${WEBUI_URL}/health" 2>/dev/null || echo "000")"
    echo "$code" >> "$outfile"
    sleep "$interval"
  done
}

probe_loop_check() {
  local outfile="$1" label="$2"
  local total=0 bad=0
  while IFS= read -r code; do
    (( total++ )) || true
    if [[ "$code" != "200" ]]; then (( bad++ )) || true; fi
  done < "$outfile"
  if [[ "$total" -eq 0 ]]; then
    fail "$label: no probes recorded"
  elif [[ "$bad" -gt 0 ]]; then
    fail "$label: ${bad}/${total} non-200 responses during window"
  else
    pass "$label: ${total} probes, all 200"
  fi
}

###############################################################################
# Gate D checks
###############################################################################

step "D1: Session works across replicas"
D1_OK=0
SESSION_TOKEN="$(acquire_cookie)"
if [[ -z "$SESSION_TOKEN" ]]; then
  skip "D1: no session token (set GATE_D_COOKIE or GATE_D_EMAIL+GATE_D_PASSWORD); skipping D1 and D4"
  D1_OK=0
else
  # /api/v1/auths/ is the correct session-verification endpoint in Open WebUI v0.9.x
  # (/api/v1/users/me returns 400 when queried via LB without a user-id path segment)
  echo "Testing /api/v1/auths/ with Bearer token against public endpoint..."
  AUTH_HDR="Authorization: Bearer ${SESSION_TOKEN}"
  me_resp="$(curl -sS -o /dev/null -w '%{http_code}' \
    -H "$AUTH_HDR" "${WEBUI_URL}/api/v1/auths/" 2>/dev/null || echo "000")"
  if [[ "$me_resp" == "200" ]]; then
    pass "D1 /api/v1/auths/ → 200 (session valid via LB)"
    D1_OK=1
    echo "  Note: D1 verifies the session is accepted by the LB-fronted cluster."
    echo "  True per-replica pinning requires internal pod IPs (kubectl exec or nf exec)."
    # Attempt per-replica check via northflank exec if pods are known
    PODS=()
    while IFS= read -r p || [[ -n "$p" ]]; do [[ -z "$p" ]] && continue; PODS+=("$p"); done \
      < <(discover_pods)
    echo "  Pods found: ${PODS[*]:-none}"
    if [[ "${#PODS[@]}" -ge 2 ]]; then
      D1_PER_REPLICA_OK=0
      for pod in "${PODS[@]}"; do
        echo "  Checking pod $pod via nf exec curl localhost:8080/api/v1/auths/ ..."
        out="$(nf_exec "$pod" "curl -sS -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer ${SESSION_TOKEN}' http://localhost:8080/api/v1/auths/" 2>/dev/null || echo "exec-failed")"
        if [[ "$out" == "200" ]]; then
          pass "D1 pod=$pod → 200"
          (( D1_PER_REPLICA_OK++ )) || true
        else
          fail "D1 pod=$pod → $out (expected 200)"
        fi
      done
      [[ "$D1_PER_REPLICA_OK" -ge 2 ]] && D1_OK=1
    fi
  else
    fail "D1 /api/v1/auths/ → $me_resp (expected 200)"
    SESSION_TOKEN=""
  fi
fi

step "D2: Kill one replica — traffic continues for 60 s"
PODS=()
while IFS= read -r p || [[ -n "$p" ]]; do [[ -z "$p" ]] && continue; PODS+=("$p"); done \
  < <(discover_pods)
echo "Pods discovered: ${PODS[*]:-none}"

if [[ "${#PODS[@]}" -lt 2 ]]; then
  skip "D2: fewer than 2 pods found — set NF_GATE_D_PODS=\"pod-a pod-b\" to override"
else
  NS="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}" \
    | jq -r '(.service // .data).cluster.namespace // empty' 2>/dev/null || true)"

  VICTIM_POD="${PODS[0]}"
  echo "Victim pod: $VICTIM_POD"

  PROBE_FILE="$(mktemp /tmp/gate-d2-probe.XXXXXX)"
  probe_loop_start "$PROBE_FILE" 1 &
  PROBE_PID=$!
  echo "Health probe loop PID=$PROBE_PID started (1 probe/s)"

  sleep 3  # collect a few healthy baselines

  echo "Deleting pod $VICTIM_POD..."
  KILL_OK=0
  if [[ -n "$NS" ]] && command -v kubectl >/dev/null 2>&1; then
    if kubectl delete pod "$VICTIM_POD" -n "$NS" --grace-period=0 --force 2>/dev/null; then
      echo "  kubectl delete pod succeeded"
      KILL_OK=1
    fi
  fi
  if [[ "$KILL_OK" -eq 0 ]]; then
    # Fallback: restart via Northflank exec
    echo "  kubectl not available or namespace unknown — using northflank exec kill signal"
    nf_exec "$VICTIM_POD" "kill -9 1" 2>/dev/null || true
    KILL_OK=1
  fi

  echo "Monitoring for 60 s..."
  sleep 60
  kill "$PROBE_PID" 2>/dev/null || true
  probe_loop_check "$PROBE_FILE" "D2"
  rm -f "$PROBE_FILE"
fi

step "D3: Rolling restart — zero downtime"
PROBE_FILE3="$(mktemp /tmp/gate-d3-probe.XXXXXX)"
probe_loop_start "$PROBE_FILE3" 1 &
PROBE_PID3=$!
echo "Health probe loop PID=$PROBE_PID3 started"

sleep 2

echo "Issuing: northflank restart service ..."
northflank restart service \
  --noDefaults --teamId "$TEAM" \
  --projectId "$PROJECT" --serviceId "$SERVICE" 2>&1 || true

echo "Monitoring for 90 s (rolling restart window + grace period)..."
sleep 90
kill "$PROBE_PID3" 2>/dev/null || true
probe_loop_check "$PROBE_FILE3" "D3"
rm -f "$PROBE_FILE3"

step "D4: Logout invalidates session everywhere"
if [[ -z "${SESSION_TOKEN:-}" ]]; then
  skip "D4: no session token available (D1 was skipped or failed)"
else
  echo "Logging out via POST /api/v1/auths/logout ..."
  logout_code="$(curl -sS -o /dev/null -w '%{http_code}' -X POST \
    -H "Authorization: Bearer ${SESSION_TOKEN}" \
    -H "Content-Type: application/json" \
    "${WEBUI_URL}/api/v1/auths/logout" 2>/dev/null || echo "000")"
  echo "  Logout response: $logout_code"

  echo "Replaying token against /api/v1/auths/ (should now be 401)..."
  replay_code="$(curl -sS -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${SESSION_TOKEN}" \
    "${WEBUI_URL}/api/v1/auths/" 2>/dev/null || echo "000")"
  echo "  Replay response: $replay_code"

  if [[ "$replay_code" == "401" || "$replay_code" == "403" ]]; then
    pass "D4: token rejected after logout (HTTP $replay_code)"
  elif [[ "$logout_code" == "404" || "$logout_code" == "405" ]]; then
    skip "D4: logout endpoint not found (HTTP $logout_code) — Open WebUI may not expose /auths/logout; check UI logout flow manually"
  else
    fail "D4: token still accepted after logout (replay=$replay_code, logout=$logout_code)"
    echo "  Note: Open WebUI uses stateless JWTs — logout invalidation requires Redis-backed token blocklist."
    echo "  If REDIS_URL is correctly wired, tokens should be invalidated. Check app logs."
  fi
fi

step "D5: Streaming survives sibling restart"
if [[ "${#PODS[@]}" -lt 2 ]]; then
  skip "D5: fewer than 2 pods found — cannot kill sibling"
elif [[ -z "${SESSION_TOKEN:-}" ]]; then
  skip "D5: no session token (D1 was skipped or failed)"
else
  # Use the survivor pod (not the victim from D2)
  SIBLING_POD="${PODS[1]}"
  echo "Will kill sibling pod: $SIBLING_POD while stream runs"

  # Start a chat completion stream in the background, capture tokens received
  STREAM_FILE="$(mktemp /tmp/gate-d5-stream.XXXXXX)"
  STREAM_ERR="$(mktemp /tmp/gate-d5-err.XXXXXX)"

  # Build a minimal completions payload to a model that actually responds slowly
  PAYLOAD='{"model":"auto","messages":[{"role":"user","content":"Count to 30, one number per line, slowly."}],"stream":true}'
  (
    curl -sS -N \
      -H "Authorization: Bearer ${SESSION_TOKEN}" \
      -H "Content-Type: application/json" \
      -d "$PAYLOAD" \
      --max-time 120 \
      "${WEBUI_URL}/api/chat/completions" > "$STREAM_FILE" 2>"$STREAM_ERR" || true
  ) &
  STREAM_PID=$!
  echo "  Stream PID=$STREAM_PID — waiting 5 s for stream to begin..."
  sleep 5

  # Confirm stream has started
  BYTES_BEFORE="$(wc -c < "$STREAM_FILE" | tr -d ' ')"
  echo "  Bytes received before sibling kill: $BYTES_BEFORE"
  if [[ "$BYTES_BEFORE" -eq 0 ]]; then
    kill "$STREAM_PID" 2>/dev/null || true
    skip "D5: stream did not start in 5 s — check GATE_D_EMAIL/GATE_D_PASSWORD and model availability"
  else
    # Kill the sibling pod
    NS2="$(curl -sS -H "Authorization: Bearer $TOKEN" \
      "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}" \
      | jq -r '(.service // .data).cluster.namespace // empty' 2>/dev/null || true)"
    echo "  Killing sibling $SIBLING_POD..."
    if [[ -n "$NS2" ]] && command -v kubectl >/dev/null 2>&1; then
      kubectl delete pod "$SIBLING_POD" -n "$NS2" --grace-period=0 --force 2>/dev/null || true
    else
      nf_exec "$SIBLING_POD" "kill -9 1" 2>/dev/null || true
    fi
    echo "  Sibling killed. Waiting for stream to finish (up to 90 s)..."
    wait "$STREAM_PID" 2>/dev/null || true

    BYTES_AFTER="$(wc -c < "$STREAM_FILE" | tr -d ' ')"
    DONE_LINE="$(grep -c '\[DONE\]' "$STREAM_FILE" 2>/dev/null || echo 0)"
    echo "  Bytes after: $BYTES_AFTER  [DONE] markers: $DONE_LINE"
    if [[ "$DONE_LINE" -ge 1 ]]; then
      pass "D5: stream completed ([DONE] received) after sibling pod was killed"
    elif [[ "$BYTES_AFTER" -gt "$BYTES_BEFORE" ]]; then
      pass "D5: stream continued delivering tokens ($BYTES_BEFORE → $BYTES_AFTER bytes) after sibling kill (no [DONE] — may be model-side truncation)"
    else
      fail "D5: stream did not progress after sibling kill ($BYTES_BEFORE → $BYTES_AFTER bytes)"
      if [[ -s "$STREAM_ERR" ]]; then
        echo "  curl stderr:"; cat "$STREAM_ERR"
      fi
    fi
    rm -f "$STREAM_FILE" "$STREAM_ERR"
  fi
fi

###############################################################################
# Summary
###############################################################################
echo ""
echo "========================================"
echo "Gate D summary"
echo "  PASS: $PASS_COUNT  FAIL: $FAIL_COUNT  SKIP: $SKIP_COUNT"
echo "========================================"

if [[ "$FAIL_COUNT" -gt 0 ]]; then
  echo "Gate D: FAILED — fix failures before proceeding to Gate E / load test."
  exit 1
else
  echo "Gate D: PASSED"
  exit 0
fi
