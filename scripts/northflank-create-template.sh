#!/usr/bin/env bash
# Push a Northflank IaC template JSON to the API for create or update.
# Validates the same schema as the UI linter (payload validation errors in response).
#
# Usage:
#   ./scripts/northflank-create-template.sh northflank/cluster-template.json
#   ./scripts/northflank-create-template.sh northflank/openwebui-migrate-template.json
#   ./scripts/northflank-create-template.sh --update northflank/cluster-template.json
#
# Env:
#   NF_API_TOKEN or NORTHFLANK_API_TOKEN (required)
#   NORTHFLANK_API_BASE (optional, default https://api.northflank.com)
#
# If repo-root .env exists, it is sourced (set -a) before reading the token.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -f "$REPO_ROOT/.env" ]]; then
  set -a
  # shellcheck source=/dev/null
  source "$REPO_ROOT/.env"
  set +a
fi

TOKEN="${NF_API_TOKEN:-${NORTHFLANK_API_TOKEN:-}}"
API_BASE="${NORTHFLANK_API_BASE:-https://api.northflank.com}"

UPDATE=0
if [[ "${1:-}" == "--update" || "${1:-}" == "-u" ]]; then
  UPDATE=1
  shift
fi

TEMPLATE_JSON="${1:-"$REPO_ROOT/northflank/cluster-template.json"}"

if [[ -z "$TOKEN" ]]; then
  echo "error: set NF_API_TOKEN or NORTHFLANK_API_TOKEN (e.g. in $REPO_ROOT/.env)" >&2
  exit 1
fi

if [[ ! -f "$TEMPLATE_JSON" ]]; then
  echo "error: file not found: $TEMPLATE_JSON" >&2
  exit 1
fi

if ! command -v curl >/dev/null; then
  echo "error: curl is required" >&2
  exit 1
fi

if [[ "$UPDATE" -eq 1 ]] && ! command -v jq >/dev/null; then
  echo "error: jq is required for --update (to read template id from .name)" >&2
  exit 1
fi

TMP_BODY="$(mktemp)"
OUT="$(mktemp)"
trap 'rm -f "$TMP_BODY" "$OUT"' EXIT

# Minify when jq is available (optional for create-only without jq)
if command -v jq >/dev/null; then
  jq -c . <"$TEMPLATE_JSON" >"$TMP_BODY"
else
  cp "$TEMPLATE_JSON" "$TMP_BODY"
fi

if [[ "$UPDATE" -eq 1 ]]; then
  TID="$(jq -r '.name // empty' "$TEMPLATE_JSON")"
  if [[ -z "$TID" ]]; then
    echo "error: template JSON must include \"name\" for --update (used as template id in the API path)" >&2
    exit 1
  fi
  URL="${API_BASE}/v1/templates/${TID}"
else
  URL="${API_BASE}/v1/templates"
fi
HTTP_CODE="$(
  curl -sS -o "$OUT" -w "%{http_code}" -X POST "$URL" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d @"$TMP_BODY"
)"

echo "HTTP $HTTP_CODE  $URL" >&2
if command -v jq >/dev/null; then
  jq . <"$OUT" 2>/dev/null || cat "$OUT"
else
  cat "$OUT"
fi
echo >&2

if [[ "$HTTP_CODE" != 2* ]]; then
  exit 1
fi
