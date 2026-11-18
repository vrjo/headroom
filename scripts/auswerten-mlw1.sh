#!/bin/bash
# M-LW1: wertet reihe.csv/teile.csv eines Messordners aus (nur vollständige Versuche).
# Aufruf: scripts/auswerten-mlw1.sh <ordner>
set -eu
export LC_ALL=C
ordner="${1:?Aufruf: $0 <ordner>}"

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
