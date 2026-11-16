#!/bin/bash
# M-L1: Speichermesspunkt für einen Prozess. Aufruf: scripts/measure-ml1.sh <pid> <ausgabeordner> <label>
# Schreibt vmmap/heap/footprint/ps je in eine Datei und hängt eine Zeile an <ausgabeordner>/reihe.csv:
#   label;zeit;phys_footprint_MB;peak_MB;rss_MB;cpu
set -uo pipefail

if [ $# -ne 3 ]; then
    echo "Aufruf: $0 <pid> <ausgabeordner> <label>" >&2
    exit 2
fi
PID="$1"; OUT="$2"; LABEL="$3"

if ! kill -0 "$PID" 2>/dev/null; then
    echo "Prozess $PID läuft nicht." >&2
    exit 1
fi

mkdir -p "$OUT"
STAMP="$(date +%Y%m%d-%H%M%S)"
ZEIT="$(date +%Y-%m-%dT%H:%M:%S)"
BASE="$OUT/$LABEL-$STAMP"

vmmap --summary "$PID" > "$BASE-vmmap.txt" 2>&1 \
    || echo "(vmmap --summary schlug fehl, siehe Ausgabe oben)" >> "$BASE-vmmap.txt"

if ! heap -s "$PID" > "$BASE-heap.txt" 2>&1; then
    echo "(heap -s schlug fehl, vermutlich fehlende Rechte; weiter ohne Heap)" >> "$BASE-heap.txt"
    echo "Hinweis: heap -s für $PID nicht möglich (siehe $BASE-heap.txt)" >&2
fi

footprint -f bytes "$PID" > "$BASE-footprint.txt" 2>&1 \
    || echo "(footprint schlug fehl)" >> "$BASE-footprint.txt"

{ echo "$ZEIT"; ps -o pid,rss,vsz,%cpu,etime,command -p "$PID"; } > "$BASE-ps.txt" 2>&1

FP="$(awk '/phys_footprint:/ {print $2}' "$BASE-footprint.txt")"
PEAK="$(awk '/phys_footprint_peak:/ {print $2}' "$BASE-footprint.txt")"
read -r RSS CPU < <(ps -o rss=,%cpu= -p "$PID")

mb() { awk -v b="${1:-0}" 'BEGIN { printf "%.1f", b / 1048576 }'; }
rssmb() { awk -v k="${1:-0}" 'BEGIN { printf "%.1f", k / 1024 }'; }

CSV="$OUT/reihe.csv"
[ -f "$CSV" ] || echo "label;zeit;phys_footprint_MB;peak_MB;rss_MB;cpu" > "$CSV"
echo "$LABEL;$ZEIT;$(mb "$FP");$(mb "$PEAK");$(rssmb "${RSS:-0}");${CPU:-0}" >> "$CSV"
tail -1 "$CSV"
