#!/bin/bash
# K0: Spitzen-Fänger. Aufruf: scripts/peak-watch.sh <pid> <ausgabeordner>
# Fragt alle 1 s phys_footprint und Peak des Prozesses ab. Steigt der Peak über den letzten Wert, läuft sofort
# `sample <pid> 2 -file <ordner>/peak-<zeit>.txt`, und eine Zeile kommt in <ordner>/peaks.csv:
#   zeit;footprint_MB;peak_MB;desktops
# Läuft, bis die PID endet.
set -uo pipefail

if [ $# -ne 2 ]; then
    echo "Aufruf: $0 <pid> <ausgabeordner>" >&2
    exit 2
fi
PID="$1"; OUT="$2"

if ! kill -0 "$PID" 2>/dev/null; then
    echo "Prozess $PID läuft nicht." >&2
    exit 1
fi

mkdir -p "$OUT"
CSV="$OUT/peaks.csv"
[ -f "$CSV" ] || echo "zeit;footprint_MB;peak_MB;desktops" > "$CSV"

mb() { awk -v b="${1:-0}" 'BEGIN { printf "%.1f", b / 1048576 }'; }
LAST_PEAK=0
# Erst ein Anstieg des Peaks um mindestens PEAK_STEP_MB (Standard 8) löst `sample` aus; sonst hunderte Kleinstufen.
STEP=$(( ${PEAK_STEP_MB:-8} * 1048576 ))

while kill -0 "$PID" 2>/dev/null; do
    FOOT="$(footprint -f bytes -p "$PID" 2>/dev/null)" || { sleep 1; continue; }
    FP="$(awk '/phys_footprint:/ {print $2; exit}' <<< "$FOOT")"
    PEAK="$(awk '/phys_footprint_peak:/ {print $2; exit}' <<< "$FOOT")"
    if [ -n "$PEAK" ] && [ "$LAST_PEAK" -gt 0 ] && [ "$PEAK" -ge $((LAST_PEAK + STEP)) ]; then
        STAMP="$(date +%Y%m%d-%H%M%S)"
        sample "$PID" 2 -file "$OUT/peak-$STAMP.txt" > /dev/null 2>&1
        DESKTOPS="$(osascript -e 'tell application "System Events" to count desktops' 2>/dev/null || echo "?")"
        echo "$(date +%Y-%m-%dT%H:%M:%S);$(mb "$FP");$(mb "$PEAK");$DESKTOPS" >> "$CSV"
    fi
    [ -n "$PEAK" ] && LAST_PEAK="$PEAK"
    sleep 1
done
