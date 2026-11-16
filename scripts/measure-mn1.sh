#!/bin/bash
# M-N1: Messreihe für einen laufenden Headroom-Prozess. Aufruf: scripts/measure-mn1.sh <pid> <minuten> <ordner>
# Hängt alle 30 s eine Zeile an <ordner>/reihe.csv (zeit,cpu,rss_kb,ssh_master) und schreibt am Ende
# `footprint <pid>` nach <ordner>/footprint.txt. Erste Zeile sofort, letzte nach <minuten> Minuten
# (also 2 * <minuten> + 1 Zeilen). ssh_master = Anzahl der Master-Prozesse der Fernabfrage (Muster hr-).
# Das Skript startet selbst nie einen Fernzugriff und schreibt nur in <ordner>.
set -eu

if [ $# -ne 3 ]; then
    echo "Aufruf: $0 <pid> <minuten> <ordner>" >&2
    exit 2
fi
PID="$1"; MINUTEN="$2"; OUT="$3"

case "$PID" in ''|*[!0-9]*) echo "pid muss eine Zahl sein: $PID" >&2; exit 2 ;; esac
case "$MINUTEN" in ''|*[!0-9]*) echo "minuten muss eine ganze Zahl sein: $MINUTEN" >&2; exit 2 ;; esac

if ! kill -0 "$PID" 2>/dev/null; then
    echo "Prozess $PID läuft nicht." >&2
    exit 1
fi

mkdir -p "$OUT"
CSV="$OUT/reihe.csv"
[ -f "$CSV" ] || echo "zeit,cpu,rss_kb,ssh_master" > "$CSV"

SCHRITTE=$((MINUTEN * 2))
I=0
while [ "$I" -le "$SCHRITTE" ]; do
    ZEIT="$(date +%Y-%m-%dT%H:%M:%S)"
    if ! WERTE="$(ps -o %cpu=,rss= -p "$PID")" || [ -z "$WERTE" ]; then
        echo "Prozess $PID ist während der Messung beendet worden." >&2
        exit 1
    fi
    CPU="$(echo "$WERTE" | awk '{print $1}')"
    RSS="$(echo "$WERTE" | awk '{print $2}')"
    MASTER="$(pgrep -f "ssh .*hr-" | wc -l | tr -d ' ' || true)"
    echo "$ZEIT,$CPU,$RSS,${MASTER:-0}" >> "$CSV"
    I=$((I + 1))
    if [ "$I" -le "$SCHRITTE" ]; then
        sleep 30
    fi
done

footprint "$PID" > "$OUT/footprint.txt" 2>&1 \
    || echo "(footprint schlug fehl)" >> "$OUT/footprint.txt"
tail -3 "$CSV"
