#!/bin/bash
# Jeder Durchlauf hat sein eigenes Home. Ohne diese Trennung findet der
# Bildtest die Verlaufsdatei der Modelltests und überspringt seine Beispieldaten.
set -euo pipefail
cd "$(dirname "$0")"

if (( $# > 1 )) || [[ $# == 1 && "$1" != "--disable-sandbox" ]]; then
    echo "Usage: ./test.sh [--disable-sandbox]" >&2
    exit 2
fi
root="$(mktemp -d "${TMPDIR:-/tmp}/headroom-test.XXXXXXXX")"
trap 'rm -rf "$root"' EXIT
mkdir "$root/unit" "$root/render"
unset HEADROOM_SNAPSHOTS HEADROOM_REAL_SCRUB

HOME="$root/unit" CFFIXED_USER_HOME="$root/unit" \
    swift test "$@" --skip SnapshotTests 2>&1 | tee "$root/unit.log"

if grep -E "Test Case '-\[HeadroomTests\.(MonitorLifecycleTests|HistoryPipelineTests|LightweightTests|MetricPreferencesTests|ProcessEnergyTests|PanelNavigationTests|ChartEmptyStateTests).*skipped" "$root/unit.log"; then
    echo "Fehler: Erforderliche Tests wurden übersprungen." >&2
    exit 1
fi

HOME="$root/render" CFFIXED_USER_HOME="$root/render" HEADROOM_SNAPSHOTS="$root/shots" \
    swift test "$@" --skip-build --filter SnapshotTests

# Auch ein per XCTSkip beendeter Swift-Test liefert den Status 0.
for view in ram-held ram-held-collapsed cpu-held-floating gpu-held-floating \
            energy-held-floating thermal-held-floating fans-held-floating; do
    if [[ ! -s "$root/shots/$view.png" ]]; then
        echo "Fehler: Die historische Ansicht $view wurde nicht gerendert." >&2
        exit 1
    fi
done
