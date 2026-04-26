#!/usr/bin/env bash
# Acceptance gate B — connectivity from each Open WebUI replica (scale-openwebui-40-50-users.plan.md).
# Compatible with bash 3.2 (macOS); uses curl + jq for pod discovery via Northflank logs API.
#
# The plan uses psql/redis-cli/aws inside the container; the shipped Open WebUI image does not include
# those CLIs. This script uploads scripts/acceptance-gate-b-remote.py and runs it with the app venv Python
# (psycopg2, redis, boto3, requests).
#
# Pod discovery (in order): NF_GATE_B_INSTANCES; union of kubectl (if configured) and Northflank
# GET .../services/<id>/logs (containerId = pod name); last resort: hostname via exec.
#
# Prerequisites: northflank CLI, jq, .env with NF_API_TOKEN; NF_TEAM_ID if the org has multiple teams.
#
# Exit codes: 0 all instances passed; 1 a check failed; 2 only one instance was tested (strict mode below).

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
REMOTE_REL="scripts/acceptance-gate-b-remote.py"
REMOTE_LOCAL="$ROOT/$REMOTE_REL"
STRICT_TWO_REPLICAS="${GATE_B_REQUIRE_TWO_REPLICAS:-1}"

if [[ ! -f "$REMOTE_LOCAL" ]]; then
  echo "error: missing $REMOTE_REL" >&2
  exit 1
fi

if [[ -f .env ]]; then
  set -a
  # shellcheck source=/dev/null
  source .env
  set +a
fi

if [[ -z "${NF_API_TOKEN:-${NORTHFLANK_API_TOKEN:-}}" ]]; then
  echo "error: set NF_API_TOKEN in .env" >&2
  exit 1
fi

nf_team_id() {
  if [[ -n "${NF_TEAM_ID:-}" ]]; then
    echo "$NF_TEAM_ID"
    return
  fi
  local out n
  out="$(northflank list teams -o json 2>/dev/null)" || return 1
  n="$(printf '%s' "$out" | jq '(.teams // []) | length')"
  if [[ "$n" -eq 1 ]]; then
    printf '%s' "$out" | jq -r '.teams[0].id'
    return
  fi
  echo "error: set NF_TEAM_ID (org has ${n} teams)" >&2
  return 1
}

TEAM="$(nf_team_id)" || exit 1
PROJECT="${NF_OPENWEBUI_PROJECT_ID:-openwebui}"
SERVICE="${NF_OPENWEBUI_SERVICE_ID:-openwebui}"

svc_json="$(northflank get service --noDefaults --teamId "$TEAM" --projectId "$PROJECT" --serviceId "$SERVICE" -o json)"
NS="$(printf '%s' "$svc_json" | jq -r '.cluster.namespace // empty')"

discover_instances() {
  if [[ -n "${NF_GATE_B_INSTANCES:-}" ]]; then
    for w in $NF_GATE_B_INSTANCES; do
      echo "$w"
    done
    return
  fi
  local k="" l="" found="" n
  if [[ -n "$NS" ]] && command -v kubectl >/dev/null 2>&1; then
    k="$(kubectl get pods -n "$NS" -o name 2>/dev/null | sed 's|^pod/||' | grep -E '^openwebui-[a-z0-9]+-[a-z0-9]+$' | sort -u || true)"
  fi
  local TOKEN="${NF_API_TOKEN:-${NORTHFLANK_API_TOKEN:-}}"
  local API_BASE="${NORTHFLANK_API_BASE:-https://api.northflank.com}"
  l="$(curl -sS -H "Authorization: Bearer $TOKEN" \
    "${API_BASE}/v1/teams/${TEAM}/projects/${PROJECT}/services/${SERVICE}/logs?limit=500" 2>/dev/null \
    | jq -r '(.data // [])[] | .containerId // empty' 2>/dev/null \
    | grep -E '^openwebui-[a-z0-9]+-[a-z0-9]+$' | sort -u || true)"
  found="$(printf '%s\n' "$k" "$l" | sed '/^$/d' | sort -u)"
  n="$(printf '%s\n' "$found" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [[ "$n" -ge 1 ]]; then
    printf '%s\n' "$found" | sed '/^$/d'
    return
  fi
  # Fallback: one pod from exec output (hostname line)
  local out line
  out="$(northflank exec service --noDefaults --teamId "$TEAM" --projectId "$PROJECT" --serviceId "$SERVICE" --cmd 'hostname' 2>&1 | tr -d '\r')"
  line="$(printf '%s\n' "$out" | grep -E '^openwebui-[a-z0-9]+-[a-z0-9]+$' | head -1)"
  if [[ -n "$line" ]]; then
    echo "$line"
  fi
}

run_one_instance() {
  local pod="$1"
  echo ""
  echo "========== Gate B instance: $pod =========="
  northflank upload service file --noDefaults --teamId "$TEAM" --projectId "$PROJECT" --serviceId "$SERVICE" \
    --instanceName "$pod" --localPath "$REMOTE_LOCAL" --remotePath /tmp/acceptance-gate-b-remote.py
  northflank exec service --noDefaults --teamId "$TEAM" --projectId "$PROJECT" --serviceId "$SERVICE" \
    --instanceName "$pod" --shell-cmd 'bash -c' --cmd '/usr/local/bin/python3 /tmp/acceptance-gate-b-remote.py' 2>&1 | tr -d '\r'
}

main() {
  echo "Gate B: connectivity (plan scale-openwebui-40-50-users)"
  echo "Project=$PROJECT service=$SERVICE namespace=${NS:-unknown}"

  INSTANCES=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    INSTANCES+=("$line")
  done < <(discover_instances)

  if [[ "${#INSTANCES[@]}" -eq 0 ]]; then
    echo "error: could not resolve any openwebui pod name" >&2
    exit 1
  fi

  echo "Instances to test (${#INSTANCES[@]}): ${INSTANCES[*]}"

  if [[ "${#INSTANCES[@]}" -lt 2 && "$STRICT_TWO_REPLICAS" == "1" ]]; then
    echo "" >&2
    echo "warning: fewer than 2 pod names — increase log volume or set NF_GATE_B_INSTANCES." >&2
    echo "  export NF_GATE_B_INSTANCES=\"pod-a pod-b\"" >&2
    echo "  Or: GATE_B_REQUIRE_TWO_REPLICAS=0 $0  # single-replica check only" >&2
    echo "" >&2
  fi

  local ec=0
  for pod in "${INSTANCES[@]}"; do
    if ! run_one_instance "$pod"; then
      ec=1
    fi
  done

  if [[ "$ec" -eq 0 && "${#INSTANCES[@]}" -lt 2 && "$STRICT_TWO_REPLICAS" == "1" ]]; then
    exit 2
  fi
  exit "$ec"
}

main "$@"
