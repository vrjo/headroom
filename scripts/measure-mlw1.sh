#!/bin/bash
# M-LW1: CPU-Zeit, top-Läufe, Inhaltswechsel und Footprint einer Headroom-Instanz messen.
set -eu
export LC_ALL=C

aufruf() {
    printf 'Aufruf: %s <pid> <fenster> <ordner> <label> [--ohne-zeichen]\n' "$0" >&2
    printf '        %s --sekunden <cputime>\n' "$0" >&2
    exit 2
}

sekunden() {
    awk -v zeit="$1" 'BEGIN {
        sub(/^[[:space:]]+/, "", zeit)
        sub(/[[:space:]]+$/, "", zeit)
        if (zeit !~ /^([0-9]+:)?[0-9]+:[0-9][0-9]\.[0-9][0-9]$/) exit 2
        n = split(zeit, teile, ":")
        stunden = n == 3 ? teile[1] : 0
        printf "%.2f\n", stunden * 3600 + teile[n - 1] * 60 + teile[n]
    }'
}

if [ "${1:-}" = --sekunden ]; then
    [ "$#" -eq 2 ] && sekunden "$2" || aufruf
    exit 0
fi

[ "$#" -eq 4 ] || { [ "$#" -eq 5 ] && [ "$5" = --ohne-zeichen ]; } || aufruf
pid="$1"
fenster="$2"
ordner="$3"
label="$4"
zeichen="${5:-}"
versuch="$label-$(date +%Y%m%d%H%M%S)-$$"

case "$pid" in ''|*[!0-9]*) aufruf ;; esac
case "$fenster" in ''|*[!0-9]*) aufruf ;; esac
case "$label" in ''|*/*|*$'\n'*|*$'\r'*) aufruf ;; esac
[ "$pid" -gt 0 ] 2>/dev/null && [ "$fenster" -gt 0 ] 2>/dev/null && [ -n "$ordner" ] || aufruf

pruefe_prozess() {
    if ! kill -0 "$pid" 2>/dev/null; then
        printf 'Prozess %s läuft nicht.\n' "$pid" >&2
        exit 1
    fi
}

pruefe_prozess
mkdir -p -- "$ordner"
draw_log="$ordner/draw-$versuch.log"
pid_datei="$ordner/top-$versuch.pids"
footprint_datei="$ordner/footprint-$versuch.txt"
reihe="$ordner/reihe.csv"
teile="$ordner/teile.csv"
stream_pid=
timer_pid=
footprint_pid=
last_pids=()

beende_last() {
    local kind
    if [ "${#last_pids[@]}" -gt 0 ]; then
        for kind in "${last_pids[@]}"; do kill "$kind" 2>/dev/null || true; done
        for kind in "${last_pids[@]}"; do wait "$kind" 2>/dev/null || true; done
        last_pids=()
    fi
}

aufraeumen() {
    local kind
    beende_last
    for kind in "$stream_pid" "$timer_pid" "$footprint_pid"; do
        [ -n "$kind" ] || continue
        kill "$kind" 2>/dev/null || true
        wait "$kind" 2>/dev/null || true
    done
    rm -f -- "$pid_datei"
}
trap aufraeumen EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
: > "$pid_datei"

if [ -z "$zeichen" ]; then
    log stream --level debug --style compact \
        --predicate "processIdentifier == $pid AND subsystem == \"com.headroom.app\" AND category == \"menubar-draw\"" \
        > "$draw_log" &
    stream_pid=$!
    sleep 2
    pruefe_prozess
    kerne="$(sysctl -n hw.ncpu)"
    for ((i = 0; i < kerne; i++)); do
        yes >/dev/null &
        last_pids+=("$!")
    done
    sleep 3
    beende_last

    frist=$((SECONDS + 20))
    until grep -Eq '[[:space:]]draw dots[[:space:]]*$' "$draw_log"; do
        pruefe_prozess
        if [ "$SECONDS" -ge "$frist" ]; then
            printf 'Stream empfängt nichts\n' >&2
            exit 4
        fi
        sleep 0.5
    done

    sleep 30 &
    timer_pid=$!
    wait "$timer_pid"
    timer_pid=
fi

top_kinder() {
    local status=0
    pgrep -P "$pid" -x top || status=$?
    [ "$status" -le 1 ] || return "$status"
}

top_gesamt=0
zaehle_top() {
    local kind
    for kind in $1; do
        if ! grep -Fqx -- "$kind" "$pid_datei"; then
            printf '%s\n' "$kind" >> "$pid_datei"
            top_gesamt=$((top_gesamt + 1))
        fi
    done
}

ruhe_ohne_kind() {
    local frist=$((SECONDS + 60))
    local kinder
    while :; do
        pruefe_prozess
        kinder="$(top_kinder)"
        [ -n "$kinder" ] || return 0
        if [ "${1:-}" = zaehlen ]; then
            zaehle_top "$kinder"
        fi
        if [ "$SECONDS" -ge "$frist" ]; then
            printf 'Nach 60 s läuft noch ein top-Kind von Prozess %s.\n' "$pid" >&2
            exit 5
        fi
        sleep 0.5
    done
}

cpu_zeit() {
    local wert
    if ! wert="$(ps "$@" -o cputime= -p "$pid")" || [ -z "$wert" ]; then
        pruefe_prozess
        printf 'CPU-Zeit von Prozess %s konnte nicht gelesen werden.\n' "$pid" >&2
        exit 1
    fi
    sekunden "$wert"
}

differenz() {
    awk -v ende="$1" -v anfang="$2" 'BEGIN { printf "%.2f", ende - anfang }'
}

zeitstempel() {
    date +%Y-%m-%dT%H:%M:%S
}

footprint_erfassen() {
    printf '# minute %s %s\n' "$1" "$(zeitstempel)" >> "$footprint_datei"
    footprint "$pid" >> "$footprint_datei" 2>&1 &
    footprint_pid=$!
}

footprint_abwarten() {
    [ -n "$footprint_pid" ] || return 0
    wait "$footprint_pid" || pruefe_prozess
    footprint_pid=
}

# Nur vollständige Logzeilen lesen, damit ein gleichzeitiger Schreibvorgang
# nicht eine Meldung über die Fenstergrenze hinweg verschluckt.
log_zeilen=0
lies_draws() {
    awk -v anfang="$log_zeilen" -v ende="$1" '
        NR > ende { exit }
        NR > anfang && NF >= 2 && $(NF - 1) == "draw" { ++anzahl[$NF] }
        END {
            printf "%d,%d,%d,%d,%d\n", anzahl["dots"], anzahl["watts"],
                anzahl["temperature"], anzahl["battery"], anzahl["ai"]
        }
    ' "$draw_log"
}

# Kommas und Anführungszeichen im Label für beide CSV-Felder maskieren.
csv_feld() {
    case "$1" in
        *[\"\,]*) printf '"%s"' "${1//\"/\"\"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

csv_kennung="$(csv_feld "$label"),$(csv_feld "$versuch")"
footprint_erfassen 0
footprint_abwarten
ruhe_ohne_kind
cpu_anfang="$(cpu_zeit)"
kinder_anfang="$(cpu_zeit -S)"
cpu_vorher="$cpu_anfang"
kinder_vorher="$kinder_anfang"
if [ -z "$zeichen" ]; then
    log_zeilen="$(wc -l < "$draw_log")"
fi

nummer=1
while [ "$nummer" -le "$fenster" ]; do
    top_vorher="$top_gesamt"
    sleep 30 &
    timer_pid=$!
    while kill -0 "$timer_pid" 2>/dev/null; do
        pruefe_prozess
        kinder="$(top_kinder)"
        zaehle_top "$kinder"
        sleep 0.5
    done
    wait "$timer_pid"
    timer_pid=

    pruefe_prozess
    cpu_jetzt="$(cpu_zeit)"
    kinder_jetzt="$(cpu_zeit -S)"
    zeit="$(zeitstempel)"
    draws='-,-,-,-,-'
    if [ -z "$zeichen" ]; then
        log_ende="$(wc -l < "$draw_log")"
        draws="$(lies_draws "$log_ende")"
        log_zeilen="$log_ende"
    fi

    if [ -z "$zeichen" ] && ! kill -0 "$stream_pid" 2>/dev/null; then
        printf 'Log-Stream wurde während der Messung beendet.\n' >&2
        exit 3
    fi
    [ -f "$reihe" ] || printf '%s\n' 'label,versuch,fenster,zeit,cpu_s,cpu_kinder_s,top_laeufe,draw_dots,draw_watts,draw_temperature,draw_battery,draw_ai' >> "$reihe"
    printf '%s,%s,%s,%s,%s,%s,%s\n' "$csv_kennung" "$nummer" "$zeit" \
        "$(differenz "$cpu_jetzt" "$cpu_vorher")" "$(differenz "$kinder_jetzt" "$kinder_vorher")" \
        "$((top_gesamt - top_vorher))" "$draws" >> "$reihe"
    cpu_vorher="$cpu_jetzt"
    kinder_vorher="$kinder_jetzt"
    if [ "$((nummer % 2))" -eq 0 ]; then
        footprint_abwarten
        footprint_erfassen "$((nummer / 2))"
    fi
    nummer=$((nummer + 1))
done

ruhe_ohne_kind zaehlen
cpu_ende="$(cpu_zeit)"
kinder_ende="$(cpu_zeit -S)"
footprint_abwarten
pruefe_prozess
[ -f "$teile" ] || printf '%s\n' 'label,versuch,fenster,cpu_s_gesamt,cpu_kinder_s_gesamt,top_laeufe_gesamt' >> "$teile"
printf '%s,%s,%s,%s,%s\n' "$csv_kennung" "$fenster" \
    "$(differenz "$cpu_ende" "$cpu_anfang")" "$(differenz "$kinder_ende" "$kinder_anfang")" \
    "$top_gesamt" >> "$teile"
