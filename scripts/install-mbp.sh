#!/bin/bash
# Installiert die gebaute Headroom.app auf dem Rechner `mbp` (Alias aus ~/.ssh/config) und startet sie.
# Nur mit ausdrücklichem Ja des Nutzers (Konzept M-N1 §9). Aufruf im Repo-Ordner: scripts/install-mbp.sh [alias]
# Voraussetzung: ./build.sh lief, `mbp` ist erreichbar. Ersetzt eine vorhandene /Applications/Headroom.app.
set -eu

alias_name="${1:-mbp}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
app="$repo/Headroom.app"
[ -d "$app" ] || { echo "Headroom.app fehlt: erst ./build.sh" >&2; exit 2; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
zip="$tmp/Headroom.zip"
ditto -c -k --keepParent "$app" "$zip"

ssh -o BatchMode=yes -o ConnectTimeout=8 "$alias_name" 'true'
scp -o BatchMode=yes -o ConnectTimeout=8 "$zip" "$alias_name:/tmp/Headroom-install.zip"
# Laufende Instanz sauber beenden, alte App ersetzen, starten.
ssh -o BatchMode=yes "$alias_name" '
  osascript -e "tell application \"Headroom\" to quit" >/dev/null 2>&1 || true
  sleep 3
  rm -rf /Applications/Headroom.app
  ditto -x -k /tmp/Headroom-install.zip /Applications
  rm -f /tmp/Headroom-install.zip
  xattr -dr com.apple.quarantine /Applications/Headroom.app 2>/dev/null || true
  open -a /Applications/Headroom.app
  sleep 4
  pgrep -x Headroom >/dev/null && echo "Headroom läuft auf mbp" || echo "Headroom läuft NICHT"
  test -x /Applications/Headroom.app/Contents/MacOS/headroom-query && echo "headroom-query vorhanden"
'
