#!/bin/bash
set -eu
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'label,versuch,fenster,zeit,cpu_s,cpu_kinder_s,top_laeufe,draw_dots,draw_watts,draw_temperature,draw_battery,draw_ai\n' > "$tmp/reihe.csv"
printf 'label,versuch,fenster,cpu_s_gesamt,cpu_kinder_s_gesamt,top_laeufe_gesamt\n' > "$tmp/teile.csv"
for z in 1 3 4; do
    for gruppe in A1 A2 B1 B2; do
        label="Z$z-$gruppe"
        versuch="$label-v2"
        printf '%s,%s,10,0,0,0\n' "$label" "$versuch" >> "$tmp/teile.csv"
        if [ "$label" = Z1-A1 ]; then
            printf '%s,%s,3,t,99,0,0,0,99,0,0,0\n' "$label" "$label-v1" >> "$tmp/reihe.csv"
        fi
        for fenster in {1..10}; do
            [ "$label" = Z4-B2 ] && [ "$fenster" = 10 ] && continue
            cpu=0.20
            [[ "$gruppe" = A* ]] && cpu=0.30
            if [ "$z" = 3 ]; then
                cpu=0.1
                [ $((fenster % 2)) -eq 0 ] && cpu=0.2
            fi
            watts=1
            [ "$z" = 1 ] && [[ "$gruppe" = A* ]] && watts=0.45
            printf '%s,%s,%s,t,%s,0,0,0,%s,0,0,0\n' "$label" "$versuch" "$fenster" "$cpu" "$watts" >> "$tmp/reihe.csv"
            if [ "$label" = Z1-A1 ] && [ "$fenster" = 3 ]; then
                printf '%s,%s,3,t,99,0,0,0,99,0,0,0\n' "$label" "$versuch" >> "$tmp/reihe.csv"
            fi
        done
    done
done
# Ein separater Suffix-Datensatz darf die Standardauswertung nicht beeinflussen.
for gruppe in A1 A2 B1 B2; do
    label="Z2-$gruppe-aus"; versuch="$label-v"
    printf '%s,%s,10,0,0,0\n' "$label" "$versuch" >> "$tmp/teile.csv"
    for fenster in {1..10}; do
        printf '%s,%s,%s,t,0.5,0,0,0,1,0,0,0\n' "$label" "$versuch" "$fenster" >> "$tmp/reihe.csv"
    done
done
bash scripts/auswerten-mlw1.sh "$tmp" --urteil > "$tmp/ist"
cat > "$tmp/soll" <<'EXPECTED'
z|groesse|nA|mittelA|medianA|maxA|stdA|nB|mittelB|medianB|maxB|stdB|d|s|urteil
Z1|cpu_s|20|0.300|0.300|0.300|0.000|20|0.200|0.200|0.200|0.000|0.100|0.000|wirksam
Z1|top_laeufe|20|0.000|0.000|0.000|0.000|20|0.000|0.000|0.000|0.000|0.000|0.000|unwirksam
Z1|draw_watts|20|0.450|0.450|0.450|0.000|20|1.000|1.000|1.000|0.000|-0.550|0.000|unklar
Z3|cpu_s|20|0.150|0.150|0.200|0.051|20|0.150|0.150|0.200|0.051|0.000|0.051|unwirksam
Z3|top_laeufe|20|0.000|0.000|0.000|0.000|20|0.000|0.000|0.000|0.000|0.000|0.000|unwirksam
Z3|draw_watts|20|1.000|1.000|1.000|0.000|20|1.000|1.000|1.000|0.000|0.000|0.000|unwirksam
Z4|cpu_s|20|0.300|0.300|0.300|0.000|19|0.200|0.200|0.200|0.000|0.100|0.000|unklar
Z4|top_laeufe|20|0.000|0.000|0.000|0.000|19|0.000|0.000|0.000|0.000|0.000|0.000|unklar
Z4|draw_watts|20|1.000|1.000|1.000|0.000|19|1.000|1.000|1.000|0.000|0.000|0.000|unklar
EXPECTED
cmp "$tmp/soll" "$tmp/ist"
bash scripts/auswerten-mlw1.sh "$tmp" --urteil --endung -aus > "$tmp/ist"
cat > "$tmp/soll" <<'EXPECTED'
z|groesse|nA|mittelA|medianA|maxA|stdA|nB|mittelB|medianB|maxB|stdB|d|s|urteil
Z2|cpu_s|20|0.500|0.500|0.500|0.000|20|0.500|0.500|0.500|0.000|0.000|0.000|unwirksam
Z2|top_laeufe|20|0.000|0.000|0.000|0.000|20|0.000|0.000|0.000|0.000|0.000|0.000|unwirksam
Z2|draw_watts|20|1.000|1.000|1.000|0.000|20|1.000|1.000|1.000|0.000|0.000|0.000|unwirksam
EXPECTED
cmp "$tmp/soll" "$tmp/ist"
git show HEAD:scripts/auswerten-mlw1.sh > "$tmp/vorher.sh"
bash "$tmp/vorher.sh" docs/architektur/messung-mlw1 > "$tmp/vorher"
bash scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1 > "$tmp/nachher"
cmp "$tmp/vorher" "$tmp/nachher"
