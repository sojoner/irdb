#!/usr/bin/env bash
# capture.sh <name> <command...>
# Run the command, capture combined stdout+stderr, render to
# artifacts/<name>.png via freeze (preferred) → silicon → ImageMagick caption.
#
# Examples:
#   capture.sh 01-pods           kubectl get pods -n irdb -o wide
#   capture.sh 02-extensions     psql "$DATABASE_URL" -c '\dx'
#   capture.sh 03-from-file --from-file path/to/output.txt 03-rendered

set -euo pipefail
. "$(dirname "$0")/lib.sh"

NAME="${1:?usage: capture.sh <name> <cmd...>  | capture.sh <name> --from-file <path>}"
shift

TXT="${ARTIFACTS}/${NAME}.txt"
PNG="${ARTIFACTS}/${NAME}.png"

if [[ "${1:-}" == "--from-file" ]]; then
    cp "$2" "$TXT"
else
    # Print prompt + command then exec, capturing both streams.
    {
        printf '$ %s\n' "$*"
        eval "$*" 2>&1 || true
    } | tee "$TXT" >/dev/null
fi

# Truncate to a slide-sized window (keep first 60 lines, mark if more).
LINES=$(wc -l < "$TXT")
if (( LINES > 60 )); then
    head -n 60 "$TXT" > "${TXT}.tmp"
    printf '\n... (%d more lines truncated for slide)\n' "$((LINES - 60))" >> "${TXT}.tmp"
    mv "${TXT}.tmp" "$TXT"
fi

if command -v freeze >/dev/null; then
    freeze --output "$PNG" \
           --window \
           --theme charm \
           --background "#0d1117" \
           --font.family "Menlo,JetBrains Mono,monospace" \
           --font.size 14 \
           --padding "20,30" \
           --margin "10" \
           --shadow.blur 8 --shadow.x 0 --shadow.y 4 \
           "$TXT" >/dev/null
    log "freeze → $PNG"
elif command -v silicon >/dev/null; then
    silicon --background "#0d1117" --no-line-number \
            --font "Menlo;JetBrains Mono" --tab-width 4 \
            --output "$PNG" "$TXT"
    log "silicon → $PNG"
elif command -v convert >/dev/null; then
    convert -size 1400x900 -background "#0d1117" -fill "#e6edf3" \
            -font "Menlo" -pointsize 14 -gravity NorthWest \
            -border 24 -bordercolor "#0d1117" \
            "caption:@${TXT}" "$PNG"
    log "convert (fallback) → $PNG"
else
    warn "no PNG renderer found (install freeze: brew install charmbracelet/tap/freeze)"
    warn "raw text saved at $TXT"
    exit 0
fi
