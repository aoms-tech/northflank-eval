#!/usr/bin/env bash
# Create N load-test users in Open WebUI and write loadtest/users.csv.
#
# Usage:
#   bash loadtest/scripts/create-test-users.sh [N]   # default N=20
#
# Requires:
#   WEBUI_URL        — resolved from Northflank if not set
#   WEBUI_PASSWORD   — current admin password (set in .env or exported)
#   WEBUI_EMAIL      — admin email, defaults to admin@brickeye.com
#
# Output:
#   loadtest/users.csv  — email,password rows for each created user
#
# Users are named loadtest-001@brickeye.com … loadtest-NNN@brickeye.com.
# Re-running is safe: existing users are skipped (409 is treated as success).

set -euo pipefail

_SCRIPT="${BASH_SOURCE[0]:-${(%):-%x}}"
REPO_ROOT="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"
LOADTEST_DIR="$REPO_ROOT/loadtest"
[[ -f "$REPO_ROOT/.env" ]] && set -a && source "$REPO_ROOT/.env" && set +a

N="${1:-20}"
WEBUI_EMAIL="${WEBUI_EMAIL:-admin@brickeye.com}"
WEBUI_URL="${WEBUI_URL:-}"
USERS_CSV="$LOADTEST_DIR/users.csv"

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
  echo "error: WEBUI_URL not set and could not be resolved from Northflank." >&2
  exit 1
fi

if [[ -z "${WEBUI_PASSWORD:-}" ]]; then
  echo "error: WEBUI_PASSWORD not set. Run loadtest/scripts/reset-admin-password.sh first." >&2
  exit 1
fi

# ---- sign in as admin ------------------------------------------------------
echo "Signing in as ${WEBUI_EMAIL} …" >&2
signin_out="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
  -H "Content-Type: application/json" \
  -d "$(jq -n --arg e "$WEBUI_EMAIL" --arg p "$WEBUI_PASSWORD" '{email:$e,password:$p}')")"
ADMIN_TOKEN="$(printf '%s' "$signin_out" | jq -r '.token // empty' 2>/dev/null || true)"
if [[ -z "$ADMIN_TOKEN" ]]; then
  echo "error: admin sign-in failed. Response:" >&2
  printf '%s\n' "$signin_out" >&2
  exit 1
fi
echo "Signed in OK." >&2

# ---- create users and write CSV --------------------------------------------
echo "email,password" > "$USERS_CSV"
created=0
skipped=0

for i in $(seq -f "%03g" 1 "$N"); do
  email="loadtest-${i}@brickeye.com"
  password="$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)"
  name="Load Test ${i}"

  body="$(jq -n \
    --arg name  "$name" \
    --arg email "$email" \
    --arg pw    "$password" \
    '{name:$name, email:$email, password:$pw, role:"user"}')"

  http_code="$(curl -sS -o /tmp/owui-create-user.json -w "%{http_code}" \
    -X POST "${WEBUI_URL}/api/v1/auths/add" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$body")"

  if [[ "$http_code" == "200" ]]; then
    printf '%s,%s\n' "$email" "$password" >> "$USERS_CSV"
    (( created++ )) || true
    echo "  created: ${email}" >&2
  elif [[ "$http_code" == "409" ]]; then
    # user already exists — update password so CSV stays valid
    update_token_out="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
      -H "Content-Type: application/json" \
      -d "$(jq -n --arg e "$email" --arg p "$password" '{email:$e,password:$p}')" 2>/dev/null || true)"
    # can't easily reset another user's password without knowing old one;
    # just record with a placeholder so operator knows to re-run create fresh
    printf '%s,%s\n' "$email" "EXISTING-RESET-REQUIRED" >> "$USERS_CSV"
    (( skipped++ )) || true
    echo "  skipped (exists): ${email}" >&2
  else
    echo "  warning: unexpected HTTP ${http_code} for ${email} — skipping" >&2
    cat /tmp/owui-create-user.json >&2
  fi
done

echo >&2
echo "Done. ${created} created, ${skipped} already existed." >&2
echo "CSV written to: ${USERS_CSV}" >&2
