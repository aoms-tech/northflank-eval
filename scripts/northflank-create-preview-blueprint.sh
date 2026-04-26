#!/usr/bin/env bash
# Push a Northflank Preview Blueprint JSON to the API for create or update.
# A preview blueprint defines an ephemeral environment deployed once per PR,
# with args like ${args.name} (PR slug), ${args.branch}, ${args.pullRequestId}, ${args.sha}.
#
# Usage:
#   ./scripts/northflank-create-preview-blueprint.sh northflank/preview-blueprint.json
#   ./scripts/northflank-create-preview-blueprint.sh --update northflank/preview-blueprint.json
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

BLUEPRINT_JSON="${1:-"$REPO_ROOT/northflank/preview-blueprint.json"}"

if [[ -z "$TOKEN" ]]; then
  echo "error: set NF_API_TOKEN or NORTHFLANK_API_TOKEN (e.g. in $REPO_ROOT/.env)" >&2
  exit 1
fi

if [[ ! -f "$BLUEPRINT_JSON" ]]; then
  echo "error: file not found: $BLUEPRINT_JSON" >&2
  exit 1
fi

if ! command -v curl >/dev/null; then
  echo "error: curl is required" >&2
  exit 1
fi

if [[ "$UPDATE" -eq 1 ]] && ! command -v jq >/dev/null; then
  echo "error: jq is required for --update (to read blueprint id from .name)" >&2
  exit 1
fi

TMP_BODY="$(mktemp)"
OUT="$(mktemp)"
trap 'rm -f "$TMP_BODY" "$OUT"' EXIT

# Minify when jq is available (optional for create-only without jq)
if command -v jq >/dev/null; then
  jq -c . <"$BLUEPRINT_JSON" >"$TMP_BODY"
else
  cp "$BLUEPRINT_JSON" "$TMP_BODY"
fi

if [[ "$UPDATE" -eq 1 ]]; then
  BID="$(jq -r '.name // empty' "$BLUEPRINT_JSON")"
  if [[ -z "$BID" ]]; then
    echo "error: blueprint JSON must include \"name\" for --update (used as blueprint id in the API path)" >&2
    exit 1
  fi
  # Northflank's preview-blueprints endpoint does not support PUT or PATCH (returns 405).
  # The supported update path is DELETE the existing blueprint, then POST the new one.
  DELETE_URL="${API_BASE}/v1/projects/openwebui/preview-blueprints/${BID}"
  DEL_CODE="$(curl -sS -o /dev/null -w "%{http_code}" -X DELETE "$DELETE_URL" \
    -H "Authorization: Bearer ${TOKEN}")"
  echo "DELETE $DEL_CODE  $DELETE_URL" >&2
  # 200 = deleted; 404 = no existing blueprint, fine to proceed with POST.
  if [[ "$DEL_CODE" != "200" && "$DEL_CODE" != "404" ]]; then
    echo "error: DELETE returned $DEL_CODE; aborting before POST" >&2
    exit 1
  fi
fi
URL="${API_BASE}/v1/projects/openwebui/preview-blueprints"
METHOD="POST"
HTTP_CODE="$(
  curl -sS -o "$OUT" -w "%{http_code}" -X "$METHOD" "$URL" \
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
