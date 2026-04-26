#!/usr/bin/env bash
# Link repo-root .env to a single canonical file so all worktrees share secrets.
# Default canonical path: ~/.config/northflank-eval/.env
# Override: NORTHFLANK_ENV_FILE=/path/to/.env
set -euo pipefail

# Resolve to absolute (Python works on macOS and Linux; handles symlinks and ~)
_realpath() {
  python3 -c 'import os, sys; print(os.path.realpath(os.path.expanduser(sys.argv[1])))' "$1"
}

REPO_ROOT=$(git rev-parse --show-toplevel) || {
  echo "error: not inside a git repository" >&2
  exit 1
}
cd "$REPO_ROOT"

: "${NORTHFLANK_ENV_FILE:=$HOME/.config/northflank-eval/.env}"
# Expand leading ~ when the var was set literally with ~
CANON="${NORTHFLANK_ENV_FILE/#\~/$HOME}"

if [[ ! -f "$CANON" ]]; then
  echo "error: canonical env file not found: $CANON" >&2
  echo "  Create it (e.g. copy from .env.example), or set NORTHFLANK_ENV_FILE to an existing file." >&2
  exit 1
fi

CANON_R=$(_realpath "$CANON")
ENV_LINK="${REPO_ROOT}/.env"

if [[ -L "$ENV_LINK" ]]; then
  if [[ "$(_realpath "$ENV_LINK")" == "$CANON_R" ]]; then
    echo "ok: $ENV_LINK already points to $CANON_R"
    exit 0
  fi
  echo "error: $ENV_LINK is a symlink to a different file:" >&2
  echo "  got $(_realpath "$ENV_LINK")" >&2
  echo "  want $CANON_R" >&2
  echo "  Remove the symlink and re-run, or set NORTHFLANK_ENV_FILE to match." >&2
  exit 1
fi

if [[ -e "$ENV_LINK" ]]; then
  if [[ -f "$ENV_LINK" ]]; then
    echo "error: $ENV_LINK is a regular file, not a symlink. Move it to the canonical path, then re-run, e.g.:" >&2
    echo "  mv \"$ENV_LINK\" \"$CANON_R\"" >&2
    echo "  $0" >&2
    exit 1
  fi
  echo "error: $ENV_LINK exists and is not an expected .env (unexpected type)" >&2
  exit 1
fi

ln -s "$CANON_R" "$ENV_LINK"
echo "ok: created symlink $ENV_LINK -> $CANON_R"
