#!/usr/bin/env bash
# Run a Northflank template, passing arguments read from the repo .env file.
# The API call is:  POST /v1/templates/{templateId}/runs
#
# Usage:
#   ./scripts/northflank-run-template.sh openwebui-byoc-cluster    # 1. provision BYOC cluster (once)
#   ./scripts/northflank-run-template.sh openwebui-byoc-project    # 2. create project on cluster (once)
#   ./scripts/northflank-run-template.sh openwebui-byoc-resources  # 3. deploy/update resources (re-run freely)
#
# Env (read from .env, then real env):
#   NF_API_TOKEN or NORTHFLANK_API_TOKEN   required
#   AWS_INTEGRATION_ID                     cluster template only
#   BYOC_CLUSTER_ID                        project template
#   TS_CLIENT_ID / TS_CLIENT_SECRET / TS_TAG   project template
#   GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET / GOOGLE_WORKSPACE_DOMAIN
#   WEBUI_SECRET_KEY
#   OPENAI_API_BASE_URL / OPENAI_API_KEY
#
#   openwebui-byoc-resources only (after a successful template run):
#   openwebui-byoc-migrate — WEBUI_SECRET_KEY required; DATABASE_URL optional if unset (resolved from
#                             Northflank `openwebui` service runtime-environment-details as plain postgres URI)
#   NF_TEAM_ID                passed to `northflank restart service --teamId` (required if your org has more than
#                             one team; if exactly one team exists, the script uses it without prompting).
#   NF_SKIP_SERVICE_RESTART   set to 1 to skip wait + restart (default: restart the openwebui service).
#   NF_OPENWEBUI_PROJECT_ID / NF_OPENWEBUI_SERVICE_ID  override defaults (both default: openwebui).
#   NF_RESTART_POLL_INTERVAL  seconds between GET template-run polls (default: 5).
#   NF_RESTART_POLL_MAX       max poll attempts (default: 120, ~10 min at interval 5).
#
# Requirements: curl, jq, and the northflank CLI (for the implicit `northflank restart service` on resources)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# ---- load .env (gitignored; real secrets live here) --------------------------
if [[ -f "$REPO_ROOT/.env" ]]; then
  set -a
  # shellcheck source=/dev/null
  source "$REPO_ROOT/.env"
  set +a
fi

# ---- helpers -----------------------------------------------------------------
need() {
  local var="$1"
  if [[ -z "${!var:-}" ]]; then
    echo "error: ${var} is not set. Add it to .env or export it." >&2
    exit 1
  fi
}

jq_str() {
  # Safely produce a JSON string from a shell variable (handles special chars).
  printf '%s' "${1:-}" | jq -Rs .
}

# Poll GET /v1/templates/{id}/runs/{runId} until the run concludes successfully.
wait_for_template_run_success() {
  local tid="$1" rid="$2"
  local interval="${NF_RESTART_POLL_INTERVAL:-5}"
  local maxtries="${NF_RESTART_POLL_MAX:-120}"
  local url="${API_BASE}/v1/templates/${tid}/runs/${rid}"
  local try=0
  while (( try < maxtries )); do
    local RUN_JSON
    RUN_JSON="$(curl -sS "$url" -H "Authorization: Bearer ${TOKEN}")"
    local concluded status spec_status
    concluded="$(printf '%s' "$RUN_JSON" | jq -r '.data.concluded // false')"
    status="$(printf '%s' "$RUN_JSON" | jq -r '.data.status // empty')"
    spec_status="$(printf '%s' "$RUN_JSON" | jq -r '.data.spec.response.status // empty')"
    if [[ "$concluded" == "true" ]]; then
      if [[ "$status" == "success" || "$spec_status" == "success" ]]; then
        return 0
      fi
      echo "error: template run ${rid} finished without success (data.status=${status} data.spec.response.status=${spec_status})" >&2
      printf '%s' "$RUN_JSON" | jq . >&2 2>/dev/null || printf '%s\n' "$RUN_JSON" >&2
      return 1
    fi
    if [[ "$status" == "failure" || "$status" == "aborted" ]]; then
      echo "error: template run ${rid} ended with data.status=${status}" >&2
      printf '%s' "$RUN_JSON" | jq . >&2 2>/dev/null || printf '%s\n' "$RUN_JSON" >&2
      return 1
    fi
    (( try++ )) || true
    sleep "$interval"
  done
  echo "error: template run ${rid} did not conclude within $((maxtries * interval))s (poll GET ${url})" >&2
  return 1
}

# Value for `northflank --teamId`: explicit NF_TEAM_ID, else the only team in the org (non-interactive).
nf_cli_team_id() {
  if [[ -n "${NF_TEAM_ID:-}" ]]; then
    echo "$NF_TEAM_ID"
    return
  fi
  local out
  out="$(northflank list teams -o json 2>/dev/null)" || {
    echo ""
    return
  }
  local n
  n="$(printf '%s' "$out" | jq '(.teams // []) | length')"
  if [[ "$n" -eq 1 ]]; then
    printf '%s' "$out" | jq -r '.teams[0].id'
    return
  fi
  echo ""
}

# Plain postgres URI for openwebui-byoc-migrate. Northflank runtime-environment-details may return
# DATABASE_URL as an object { "value": "postgresql://...", ... }; template arguments must be the URI only.
nf_resolve_database_url_for_migrate() {
  local d="${DATABASE_URL:-}"
  if [[ "$d" == postgresql://* || "$d" == postgres://* ]]; then
    return 0
  fi
  if [[ -n "$d" ]]; then
    local extracted
    extracted="$(printf '%s' "$d" | jq -r 'try (fromjson | .value) catch empty' 2>/dev/null)"
    if [[ "$extracted" == postgresql://* || "$extracted" == postgres://* ]]; then
      DATABASE_URL="$extracted"
      return 0
    fi
  fi
  if ! command -v northflank >/dev/null 2>&1; then
    return 0
  fi
  echo "notice: DATABASE_URL missing or not a URI — fetching from Northflank service runtime-environment-details…" >&2
  local team proj svc json
  team="$(nf_cli_team_id)"
  proj="${NF_OPENWEBUI_PROJECT_ID:-openwebui}"
  svc="${NF_OPENWEBUI_SERVICE_ID:-openwebui}"
  local -a nfargs=(get service runtime-environment-details --noDefaults --project "$proj" --service "$svc" -o json)
  if [[ -n "$team" ]]; then
    nfargs+=(--teamId "$team")
  fi
  json="$(northflank "${nfargs[@]}" 2>/dev/null)" || return 1
  DATABASE_URL="$(printf '%s' "$json" | jq -r '.runtimeEnvironment.DATABASE_URL | if type == "object" then .value elif type == "string" then . else empty end')"
  if [[ "$DATABASE_URL" != postgresql://* && "$DATABASE_URL" != postgres://* ]]; then
    echo "error: could not resolve a postgres DATABASE_URL (set DATABASE_URL in .env to the addon POSTGRES_URI)." >&2
    return 1
  fi
  return 0
}

# Fail before restart if the org has multiple teams and NF_TEAM_ID is unset (avoids the CLI "Choose team" prompt).
nf_require_team_or_unique() {
  if [[ -n "${NF_TEAM_ID:-}" ]]; then
    return 0
  fi
  local out n
  out="$(northflank list teams -o json 2>/dev/null)" || return 0
  n="$(printf '%s' "$out" | jq '(.teams // []) | length')"
  if [[ "$n" -gt 1 ]]; then
    echo "error: set NF_TEAM_ID in .env — this org has ${n} teams, so the Northflank CLI would prompt interactively." >&2
    echo "  Run: northflank list teams -o json" >&2
    return 1
  fi
  return 0
}

# Run `northflank restart service` so pods reload SecretGroup env.
restart_openwebui_service() {
  if ! command -v northflank >/dev/null 2>&1; then
    echo "error: northflank CLI not found in PATH (install it to use implicit restart, or set NF_SKIP_SERVICE_RESTART=1)" >&2
    return 1
  fi
  if ! nf_require_team_or_unique; then
    return 1
  fi
  local project="${NF_OPENWEBUI_PROJECT_ID:-openwebui}"
  local service="${NF_OPENWEBUI_SERVICE_ID:-openwebui}"
  local team
  team="$(nf_cli_team_id)"
  local -a cmd=(
    northflank restart service
    --noDefaults
    --projectId "$project"
    --serviceId "$service"
    -o json
  )
  if [[ -n "$team" ]]; then
    cmd+=(--teamId "$team")
  fi
  if "${cmd[@]}"; then
    echo "service restart OK: ${project}/${service} (northflank CLI)" >&2
    return 0
  fi
  echo "error: northflank restart service failed" >&2
  echo "hint: set NF_TEAM_ID if your API token is org-scoped; run: northflank list teams -o json" >&2
  return 1
}

# ---- resolve token -----------------------------------------------------------
TOKEN="${NF_API_TOKEN:-${NORTHFLANK_API_TOKEN:-}}"
if [[ -z "$TOKEN" ]]; then
  echo "error: set NF_API_TOKEN in .env (or export it)" >&2
  exit 1
fi

API_BASE="${NORTHFLANK_API_BASE:-https://api.northflank.com}"

# ---- push local template spec to Northflank before running -------------------
# Finds the matching JSON file under northflank/ and PATCHes the stored template.
push_template_spec() {
  local tid="$1"
  # Map template IDs to local file names
  local file
  case "$tid" in
    openwebui-byoc-cluster)   file="cluster-template.json" ;;
    openwebui-byoc-project)   file="openwebui-project-template.json" ;;
    openwebui-byoc-resources) file="openwebui-resources-template.json" ;;
    openwebui-byoc-migrate)   file="openwebui-migrate-template.json" ;;
    *) return 0 ;;  # no local file for this template
  esac
  local path="$REPO_ROOT/northflank/$file"
  if [[ ! -f "$path" ]]; then
    echo "warning: local template file not found: $path (skipping spec push)" >&2
    return 0
  fi
  echo "Pushing local template spec to Northflank: $path → $tid …" >&2
  local http_code out team_id
  team_id="$(nf_cli_team_id)"
  out="$(mktemp)"
  # Northflank stores templates under the team; POST to team-scoped URL updates the spec.
  local upload_url="${API_BASE}/v1/templates/${tid}"
  if [[ -n "$team_id" ]]; then
    upload_url="${API_BASE}/v1/teams/${team_id}/templates/${tid}"
  fi
  http_code="$(curl -sS -o "$out" -w "%{http_code}" -X POST \
    "$upload_url" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "@${path}")"
  if [[ "$http_code" == 2* ]]; then
    local updated_at
    updated_at="$(jq -r '.data.template.updatedAt // .data.updatedAt // empty' "$out" 2>/dev/null)"
    echo "Template spec pushed OK (updatedAt: ${updated_at})" >&2
    rm -f "$out"
    return 0
  else
    echo "error: failed to push template spec (HTTP ${http_code}):" >&2
    cat "$out" >&2
    rm -f "$out"
    return 1
  fi
}

# ---- which template? ---------------------------------------------------------
TEMPLATE_ID="${1:-openwebui-byoc-cluster}"

# ---- build arguments JSON based on template ----------------------------------
case "$TEMPLATE_ID" in

  openwebui-byoc-cluster)
    need AWS_INTEGRATION_ID
    ARGS_JSON=$(jq -n \
      --arg v "$AWS_INTEGRATION_ID" \
      '{"AWS_INTEGRATION_ID": $v}')
    ;;

  openwebui-byoc-project)
    need BYOC_CLUSTER_ID
    need TS_CLIENT_ID
    need TS_CLIENT_SECRET
    ARGS_JSON=$(jq -n \
      --arg byoc      "$BYOC_CLUSTER_ID" \
      --arg ts_id     "$TS_CLIENT_ID" \
      --arg ts_secret "$TS_CLIENT_SECRET" \
      --arg ts_tag    "${TS_TAG:-tag:northflank}" \
      '{
        BYOC_CLUSTER_ID: $byoc,
        TS_CLIENT_ID:    $ts_id,
        TS_CLIENT_SECRET: $ts_secret,
        TS_TAG:          $ts_tag
      }')
    ;;

  openwebui-byoc-resources)
    need WEBUI_SECRET_KEY
    need OPENAI_API_BASE_URL
    need OPENAI_API_KEY
    need PGVECTOR_DB_PASSWORD

    G_ID="${GOOGLE_CLIENT_ID:-}"
    G_SECRET="${GOOGLE_CLIENT_SECRET:-}"
    if [[ -z "$G_ID" || -z "$G_SECRET" ]]; then
      echo "notice: GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET not set." >&2
      echo "        Deploying in bootstrap mode: password auth ON, Google OAuth OFF." >&2
      echo "        Fill in .env and re-run once you have the app URL." >&2
      ENABLE_PW="${ENABLE_PASSWORD_AUTH:-true}"
      ENABLE_OAUTH="${ENABLE_OAUTH_SIGNUP:-false}"
    else
      ENABLE_PW="${ENABLE_PASSWORD_AUTH:-false}"
      ENABLE_OAUTH="${ENABLE_OAUTH_SIGNUP:-true}"
    fi

    ARGS_JSON=$(jq -n \
      --arg g_id         "$G_ID" \
      --arg g_secret     "$G_SECRET" \
      --arg g_domain     "${GOOGLE_WORKSPACE_DOMAIN:-}" \
      --arg wk           "$WEBUI_SECRET_KEY" \
      --arg oai_url      "$OPENAI_API_BASE_URL" \
      --arg oai_key      "$OPENAI_API_KEY" \
      --arg enable_pw    "$ENABLE_PW" \
      --arg enable_oauth "$ENABLE_OAUTH" \
      --arg rag_model    "${RAG_EMBEDDING_MODEL:-titan-embed-text-v1}" \
      --arg pgv_pw       "$PGVECTOR_DB_PASSWORD" \
      '{
        GOOGLE_CLIENT_ID:        $g_id,
        GOOGLE_CLIENT_SECRET:    $g_secret,
        GOOGLE_WORKSPACE_DOMAIN: $g_domain,
        WEBUI_SECRET_KEY:        $wk,
        OPENAI_API_BASE_URL:     $oai_url,
        OPENAI_API_KEY:          $oai_key,
        ENABLE_PASSWORD_AUTH:    $enable_pw,
        ENABLE_OAUTH_SIGNUP:     $enable_oauth,
        RAG_EMBEDDING_MODEL:     $rag_model,
        PGVECTOR_DB_PASSWORD:    $pgv_pw
      }')
    ;;

  openwebui-byoc-migrate)
    need WEBUI_SECRET_KEY
    if ! nf_resolve_database_url_for_migrate; then
      exit 1
    fi
    need DATABASE_URL
    ARGS_JSON=$(jq -n \
      --arg wk "$WEBUI_SECRET_KEY" \
      --arg db "$DATABASE_URL" \
      '{
        WEBUI_SECRET_KEY: $wk,
        DATABASE_URL:    $db
      }')
    ;;

  *)
    echo "error: unknown template id '${TEMPLATE_ID}'" >&2
    echo "       known: openwebui-byoc-cluster  openwebui-byoc-project  openwebui-byoc-resources  openwebui-byoc-migrate" >&2
    exit 1
    ;;
esac

BODY=$(jq -n --argjson args "$ARGS_JSON" '{"arguments": $args}')

# ---- push local template spec first -----------------------------------------
push_template_spec "$TEMPLATE_ID"

# ---- fire --------------------------------------------------------------------
URL="${API_BASE}/v1/templates/${TEMPLATE_ID}/runs"
echo "POST ${URL}" >&2
echo "arguments:" >&2
# Mask secrets in terminal output
echo "$BODY" | jq '
  .arguments |= with_entries(
    if (.key | test("SECRET|KEY|TOKEN|PASSWORD|DATABASE_URL"; "i"))
    then .value = "***"
    else .
    end
  )' >&2
echo >&2

OUT="$(mktemp)"
trap 'rm -f "$OUT"' EXIT
HTTP_CODE="$(
  curl -sS -o "$OUT" -w "%{http_code}" -X POST "$URL" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$BODY"
)"

echo "HTTP ${HTTP_CODE}" >&2
jq '
  if .data.arguments then
    .data.arguments |= with_entries(
      if (.key | test("SECRET|KEY|TOKEN|PASSWORD|DATABASE_URL"; "i"))
      then .value = "***"
      else .
      end
    )
  else .
  end' <"$OUT" 2>/dev/null || cat "$OUT"
echo >&2

if [[ "$HTTP_CODE" != 2* ]]; then
  exit 1
fi

# ---- after template run: wait for success (resources + migrate), then restart ---
RUN_ID="$(jq -r '.data.id // empty' "$OUT" 2>/dev/null)"
if [[ "$TEMPLATE_ID" == "openwebui-byoc-resources" && -n "$RUN_ID" && "${NF_SKIP_SERVICE_RESTART:-}" != "1" ]]; then
  echo >&2
  echo "Waiting for template run to finish (so secrets apply before pod restart)…" >&2
  if ! wait_for_template_run_success "$TEMPLATE_ID" "$RUN_ID"; then
    exit 1
  fi
  echo "Restarting Open WebUI service so the deployment picks up updated secrets…" >&2
  if ! restart_openwebui_service; then
    exit 1
  fi
elif [[ "$TEMPLATE_ID" == "openwebui-byoc-migrate" && -n "$RUN_ID" ]]; then
  echo >&2
  echo "Waiting for migrate template run to finish…" >&2
  if ! wait_for_template_run_success "$TEMPLATE_ID" "$RUN_ID"; then
    exit 1
  fi
  if [[ "${NF_SKIP_SERVICE_RESTART:-}" != "1" ]]; then
    echo >&2
    echo "Restarting Open WebUI so pods reload after schema upgrade…" >&2
    if ! restart_openwebui_service; then
      exit 1
    fi
  fi
fi

# ---- helpful next steps ------------------------------------------------------
if [[ -n "$RUN_ID" ]]; then
  echo >&2
  echo "Run started: ${RUN_ID}" >&2
  echo "Monitor this run (pure JSON — use curl so jq never sees CLI prompts or tables):" >&2
  echo "  curl -sS -H \"Authorization: Bearer \${NF_API_TOKEN}\" \\" >&2
  echo "    \"${API_BASE}/v1/templates/${TEMPLATE_ID}/runs/${RUN_ID}\" \\" >&2
  echo "    | jq '{run: .data.status, workflow: .data.spec.response.status}'" >&2
  echo "  # CLI (add --teamId \"\$NF_TEAM_ID\" when your org has multiple teams; otherwise the CLI may print a prompt, not JSON):" >&2
  echo "  northflank get template-run --output json --templateId ${TEMPLATE_ID} --templateRunId ${RUN_ID} | jq ." >&2
  if [[ "$TEMPLATE_ID" == "openwebui-byoc-cluster" ]]; then
    echo >&2
    echo "Once the run is complete, capture the cluster id:" >&2
    echo "  curl -sS -H 'Authorization: Bearer \$NF_API_TOKEN' \\" >&2
    echo "    ${API_BASE}/v1/templates/${TEMPLATE_ID}/runs/${RUN_ID} \\" >&2
    echo "    | jq '.data.spec.spec.steps[] | select(.ref==\"cluster\") | .response.data.id'" >&2
    echo >&2
    echo "Then set BYOC_CLUSTER_ID=<that id> in .env and run:" >&2
    echo "  ./scripts/northflank-run-template.sh openwebui-byoc-project" >&2
  fi
  if [[ "$TEMPLATE_ID" == "openwebui-byoc-project" ]]; then
    echo >&2
    echo "Once the project exists, deploy resources (re-run any time config changes):" >&2
    echo "  ./scripts/northflank-run-template.sh openwebui-byoc-resources" >&2
  fi
  if [[ "$TEMPLATE_ID" == "openwebui-byoc-resources" ]]; then
    echo >&2
    echo "To check the run result and get the app URL:" >&2
    echo "  curl -sS -H 'Authorization: Bearer \$NF_API_TOKEN' \\" >&2
    echo "    ${API_BASE}/v1/templates/${TEMPLATE_ID}/runs/${RUN_ID} \\" >&2
    echo "    | jq '.data.spec.spec.steps[] | select(.ref==\"openwebui\") | .response.data.ports[0].dns'" >&2
  fi
  if [[ "$TEMPLATE_ID" == "openwebui-byoc-migrate" ]]; then
    echo >&2
    echo "Migrate-only run finished (service restart already attempted unless NF_SKIP_SERVICE_RESTART=1)." >&2
  fi
fi
