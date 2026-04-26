#!/usr/bin/env bash
# Reset Open WebUI admin password to a fresh random value.
#
# Usage:
#   source scripts/reset-admin-password.sh          # sets WEBUI_PASSWORD in current shell
#   bash   scripts/reset-admin-password.sh          # prints export line; eval it yourself
#
# Required env (or set in .env):
#   WEBUI_URL        — e.g. https://openwebui.example.northflank.app
#   WEBUI_PASSWORD   — current admin password (or GATE_D_PASSWORD from .env)
#
# Optional:
#   WEBUI_EMAIL      — defaults to admin@brickeye.com
#   WEBUI_NEW_PASSWORD — supply your own new password instead of generating one

set -euo pipefail

_SCRIPT="${BASH_SOURCE[0]:-${(%):-%x}}"
REPO_ROOT="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"
[[ -f "$REPO_ROOT/.env" ]] && set -a && source "$REPO_ROOT/.env" && set +a

WEBUI_EMAIL="${WEBUI_EMAIL:-admin@brickeye.com}"
WEBUI_URL="${WEBUI_URL:-}"
CURRENT_PASSWORD="${WEBUI_PASSWORD:-${GATE_D_PASSWORD:-}}"

# ---- resolve WEBUI_URL from Northflank if not set --------------------------
if [[ -z "$WEBUI_URL" ]]; then
  token="${NF_API_TOKEN:-}"
  if [[ -n "$token" ]]; then
    dns="$(curl -sS \
      -H "Authorization: Bearer ${token}" \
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

if [[ -z "$CURRENT_PASSWORD" ]]; then
  echo "error: current admin password not found." >&2
  echo "  Set WEBUI_PASSWORD or GATE_D_PASSWORD in .env." >&2
  exit 1
fi

# ---- generate new password -------------------------------------------------
NEW_PASSWORD="${WEBUI_NEW_PASSWORD:-$(openssl rand -base64 18 | tr -d '/+=' | head -c 24)}"

echo "Signing in as ${WEBUI_EMAIL} at ${WEBUI_URL} …" >&2
signin_out="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/signin" \
  -H "Content-Type: application/json" \
  -d "{\"email\":\"${WEBUI_EMAIL}\",\"password\":$(printf '%s' "$CURRENT_PASSWORD" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')}")"

token="$(printf '%s' "$signin_out" | jq -r '.token // empty' 2>/dev/null || true)"
if [[ -z "$token" ]]; then
  echo "error: sign-in failed. Response:" >&2
  printf '%s\n' "$signin_out" >&2
  exit 1
fi
echo "Signed in OK." >&2

# ---- update password via the dedicated password-change endpoint ------------
echo "Updating password …" >&2
update_body="$(jq -n \
  --arg cur "$CURRENT_PASSWORD" \
  --arg pw  "$NEW_PASSWORD" \
  '{password: $cur, new_password: $pw}')"
update_out="$(curl -sS -X POST "${WEBUI_URL}/api/v1/auths/update/password" \
  -H "Authorization: Bearer ${token}" \
  -H "Content-Type: application/json" \
  -d "$update_body")"

if printf '%s' "$update_out" | jq -e '.message == "Password updated successfully"' > /dev/null 2>&1; then
  echo "Password updated successfully." >&2
else
  echo "error: password update failed. Response:" >&2
  printf '%s\n' "$update_out" >&2
  exit 1
fi

# ---- persist to .env -------------------------------------------------------
ENV_FILE="$REPO_ROOT/.env"
if [[ -f "$ENV_FILE" ]]; then
  if grep -q '^WEBUI_PASSWORD=' "$ENV_FILE"; then
    sed -i '' "s|^WEBUI_PASSWORD=.*|WEBUI_PASSWORD=${NEW_PASSWORD}|" "$ENV_FILE"
  else
    printf '\nWEBUI_PASSWORD=%s\n' "$NEW_PASSWORD" >> "$ENV_FILE"
  fi
  echo "WEBUI_PASSWORD written to .env" >&2
fi

# ---- export ----------------------------------------------------------------
export WEBUI_PASSWORD="$NEW_PASSWORD"
echo >&2
echo "New password: ${NEW_PASSWORD}" >&2
echo >&2
echo "export WEBUI_PASSWORD='${NEW_PASSWORD}'"
