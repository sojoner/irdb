#!/usr/bin/env bash
# Shared helpers for the e2e suite. Source from other scripts:
#   . "$(git rev-parse --show-toplevel)/.demo/e2e/scripts/lib.sh"

set -euo pipefail

export REPO_ROOT="$(git rev-parse --show-toplevel)"
export E2E_DIR="${REPO_ROOT}/.demo/e2e"
export ARTIFACTS="${E2E_DIR}/artifacts"
export SCRIPTS="${E2E_DIR}/scripts"

mkdir -p "$ARTIFACTS"

# Connection used by every psql/python call in the suite.
# If not set, derive it from the CNPG-generated secret (k8s superuser).
if [[ -z "${DATABASE_URL:-}" ]]; then
    _DB_PASS=$(kubectl get secret -n irdb irdb-postgres-cnpg-superuser \
        -o jsonpath='{.data.password}' 2>/dev/null | base64 -d || true)
    if [[ -n "$_DB_PASS" ]]; then
        export DATABASE_URL="postgres://postgres:${_DB_PASS}@localhost:5432/database"
    else
        export DATABASE_URL="postgres://postgres:custom_secure_password_123@localhost:5432/database"
    fi
fi
export EMBED_BASE_URL="${EMBED_BASE_URL:-http://localhost:1234}"
export EMBED_MODEL="${EMBED_MODEL:-text-embedding-nomic-embed-text-v1.5}"

# Locate Chrome for headless screenshots. Override with CHROME_BIN.
find_chrome() {
    if [[ -n "${CHROME_BIN:-}" ]]; then echo "$CHROME_BIN"; return; fi
    for c in \
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
        "/Applications/Chromium.app/Contents/MacOS/Chromium" \
        "$(command -v google-chrome 2>/dev/null || true)" \
        "$(command -v chromium 2>/dev/null || true)" \
        "$(command -v chromium-browser 2>/dev/null || true)"; do
        if [[ -n "$c" && -x "$c" ]]; then echo "$c"; return; fi
    done
    return 1
}

log()  { printf '\033[1;36m▸ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m! %s\033[0m\n' "$*" >&2; }
fail() { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }
