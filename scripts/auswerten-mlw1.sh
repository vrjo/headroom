#!/bin/bash
# M-LW1: wertet reihe.csv/teile.csv eines Messordners aus (nur vollständige Versuche).
# Aufruf: scripts/auswerten-mlw1.sh <ordner>
set -eu
export LC_ALL=C
ordner="${1:?Aufruf: $0 <ordner>}"

if [ "${2:-}" = "--urteil" ]; then
    endung=""
    if [ "$#" -gt 2 ]; then
        [ "$#" -eq 4 ] && [ "$3" = "--endung" ] || { echo "Aufruf: $0 <ordner> --urteil [--endung <suffix>]" >&2; exit 1; }
        endung="$4"
    fi
    awk -F, -v suffix="$endung" '
        FNR == NR { if (FNR > 1) komplett[$2] = 1; next }
        FNR == 1 { next }
        {
            label = $1
            if (length(label) != 5 + length(suffix) || substr(label, 6) != suffix ||
                substr(label, 1, 2) !~ /^Z[1-8]$/ || substr(label, 3, 1) != "-" ||
                substr(label, 4, 1) !~ /^[AB]$/ || substr(label, 5, 1) !~ /^[12]$/) next
            if (!($2 in komplett)) next
            if (!(label in erster)) erster[label] = $2
            if ($2 != erster[label] || $3 !~ /^[0-9]+$/ || $3 + 0 < 1 || $3 + 0 > 10) next
            key = label SUBSEP ($3 + 0)
            if (gesehen[key]++) next
            z = substr(label, 1, 2); gruppe = substr(label, 4, 1); zustand[z] = 1
            for (g = 1; g <= 3; g++) {
                wert = g == 1 ? $5 + 0 : g == 2 ? $7 + 0 : $9 + 0
                k = z SUBSEP g SUBSEP gruppe
                n[k]++; x[k, n[k]] = wert; sum[k] += wert
            }
        }
        function statistik(k,    i,j,h,mittel,var) {
            if (!n[k]) { avg[k] = med[k] = maximum[k] = std[k] = 0; return }
            for (i = 1; i <= n[k]; i++) for (j = i + 1; j <= n[k]; j++)
                if (x[k,j] < x[k,i]) { h = x[k,i]; x[k,i] = x[k,j]; x[k,j] = h }
            avg[k] = sum[k] / n[k]
            med[k] = n[k] % 2 ? x[k,(n[k]+1)/2] : (x[k,n[k]/2] + x[k,n[k]/2+1]) / 2
            maximum[k] = x[k,n[k]]; var = 0
            for (i = 1; i <= n[k]; i++) var += (x[k,i] - avg[k]) ^ 2
            std[k] = n[k] < 2 ? 0 : sqrt(var / (n[k]-1))
        }
        END {
            print "z|groesse|nA|mittelA|medianA|maxA|stdA|nB|mittelB|medianB|maxB|stdB|d|s|urteil"
            namen[1] = "cpu_s"; namen[2] = "top_laeufe"; namen[3] = "draw_watts"
            for (zi = 1; zi <= 8; zi++) {
                z = "Z" zi; if (!(z in zustand)) continue
                for (g = 1; g <= 3; g++) {
                    a = z SUBSEP g SUBSEP "A"; b = z SUBSEP g SUBSEP "B"
                    statistik(a); statistik(b)
                    d = avg[a] - avg[b]; s = sqrt((std[a]^2 + std[b]^2)/2)
                    urteil = n[a] < 20 || n[b] < 20 || (g == 3 && sum[a] < 10) ? "unklar" : d > 2*s ? "wirksam" : "unwirksam"
                    printf "%s|%s|%d|%.3f|%.3f|%.3f|%.3f|%d|%.3f|%.3f|%.3f|%.3f|%.3f|%.3f|%s\n", z, namen[g], n[a], avg[a], med[a], maximum[a], std[a], n[b], avg[b], med[b], maximum[b], std[b], d, s, urteil
                }
            }
        }' "$ordner/teile.csv" "$ordner/reihe.csv"
    exit
fi

printf 'label|versuch|n|cpu_mittel|cpu_median|cpu_max|cpu_std|prozent|dots|watts|temp|battery|ai|top\n'
awk -F, 'NR > 1 { print $2 }' "$ordner/teile.csv" | while read -r versuch; do
    awk -F, -v v="$versuch" '
        $2 == v { n++; x[n] = $5; s += $5; q += $5 * $5; if ($5 > max) max = $5
                  d += $8; w += $9; t += $10; b += $11; a += $12; top += $7; label = $1 }
        END {
            if (n == 0) exit
            for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (x[j] < x[i]) { h = x[i]; x[i] = x[j]; x[j] = h }
            median = n % 2 ? x[(n + 1) / 2] : (x[n / 2] + x[n / 2 + 1]) / 2
            mittel = s / n; var = q / n - mittel * mittel; if (var < 0) var = 0
            printf "%s|%s|%d|%.3f|%.3f|%.2f|%.3f|%.2f|%d|%d|%d|%d|%d|%d\n", label, v, n, mittel, median, max,
                sqrt(var), mittel / 30 * 100, d, w, t, b, a, top
        }' "$ordner/reihe.csv"
done

printf '\nfootprint (phys_footprint je Stichprobe, MB; peak = Prozess-Höchstwert)\n'
for datei in "$ordner"/footprint-*.txt; do
    awk -v name="$(basename "$datei" .txt)" '
        function mb(wert, einheit) { return einheit ~ /^G/ ? wert * 1024 : einheit ~ /^K/ ? wert / 1024 : wert }
        /phys_footprint:/ { n++; v = mb($2, $3); s += v; if (v > max) max = v }
        /phys_footprint_peak:/ { p = mb($2, $3); if (p > peak) peak = p }
        END { if (n) printf "%s|n=%d|mittel=%.1f|max=%.1f|peak=%.1f\n", name, n, s / n, max, peak }' "$datei"
done
