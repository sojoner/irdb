#!/usr/bin/env bash
# grafana_screenshot.sh <name> <grafana_path> [width] [height]
# Snapshot a Grafana page via headless Chrome. Assumes port-forward on :3000.
#
#   grafana_screenshot.sh 08-grafana-cnpg "/d/cnpg/cloudnativepg?orgId=1&refresh=10s"

set -euo pipefail
. "$(dirname "$0")/lib.sh"

NAME="${1:?usage: grafana_screenshot.sh <name> <path> [w] [h]}"
PATH_="${2:-/}"
W="${3:-1600}"
H="${4:-1000}"
URL="http://admin:prom-operator@localhost:3000${PATH_}"
PNG="${ARTIFACTS}/${NAME}.png"

CHROME=$(find_chrome) || {
    warn "Chrome not found — set CHROME_BIN or install Google Chrome / Chromium"
    warn "Skipping $NAME"
    exit 0
}

# Sanity: is Grafana reachable?
if ! curl -fsS -m 3 "http://localhost:3000/api/health" >/dev/null; then
    warn "Grafana not reachable on :3000 — port-forward not running?"
    warn "Skipping $NAME"
    exit 0
fi

# Headless Chrome: --virtual-time-budget waits for JS, --hide-scrollbars cleans
# the screenshot.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

"$CHROME" \
    --headless=new --disable-gpu --no-sandbox \
    --no-first-run --no-default-browser-check \
    --hide-scrollbars --force-device-scale-factor=1 \
    --window-size="${W},${H}" \
    --virtual-time-budget=8000 \
    --user-data-dir="$TMP" \
    --screenshot="$PNG" \
    "$URL" >/dev/null 2>&1 || {
        warn "chrome failed for $URL"; exit 0;
    }

log "grafana → $PNG  ($PATH_)"
