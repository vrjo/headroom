#!/bin/bash
# M-LW1 K5/K5b: Nachher-Messung A-B-B-A je Zustand in derselben App-Instanz.
# Braucht einen ENTSPERRTEN, wachen Bildschirm (die Blase lässt sich sonst nicht öffnen) und die
# Bedienhilfen-Freigabe für das aufrufende Programm. Nichts anderes parallel laufen lassen.
#
# Aufruf: scripts/k5-mlw1.sh probe            – prüft nur Sperre, Fenster, Reiter und das Umschalten des Modus
#         scripts/k5-mlw1.sh k5  [Z1 Z3 …]    – K5 (mit Zeichenzähler), Standard: Z1 Z3 Z4 Z5 Z6 Z7 Z8 Z2
#         scripts/k5-mlw1.sh k5b [Z1 Z4]      – K5b (ohne Zähler, Labels mit -aus), Standard: Z1 Z4
set -u
cd "$(dirname "$0")/.."
OUT="docs/architektur/messung-mlw1"
LOG="$OUT/k5-ablauf.log"
mkdir -p "$OUT"

note() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
hpid() { pgrep -f "Headroom.app/Contents/MacOS/Headroom$" | head -1; }
ev() { osascript -e "tell application \"System Events\" to tell process \"Headroom\" to $1" 2>>"$LOG"; }
gesperrt() { ioreg -n Root -d1 | grep -q 'CGSSessionScreenIsLocked"=Yes'; }
modus() { defaults read com.headroom.app lightweightMode 2>/dev/null || echo 0; }
fenster() { ev 'count windows'; }

# Reiter-Knöpfe der Blase (Reihenfolge der Leiste, nicht metricOrder): Name → erwarteter metric-Wert.
knopf_fuer() { # metric → Knopfnummer, durch Ausprobieren 2…7
    local ziel="$1" n
    for n in 2 3 4 5 6 7; do
        ev "click button $n of group 1 of window 1" >/dev/null; sleep 1
        [ "$(defaults read com.headroom.app metric)" = "$ziel" ] && return 0
    done
    return 1
}

blase_auf() { [ "$(fenster)" -gt "$BASIS" ] || { ev 'click menu bar item 3 of menu bar 2' >/dev/null; sleep 2; }; [ "$(fenster)" -gt "$BASIS" ]; }
blase_zu() { [ "$(fenster)" -le "$BASIS" ] || { ev 'click menu bar item 3 of menu bar 2' >/dev/null; sleep 2; }; }

# Schaltet den Modus in den Einstellungen um und prüft das Ergebnis über die gespeicherte Einstellung.
setze_modus() { # 0|1
    local soll="$1"
    [ "$(modus)" = "$soll" ] && return 0
    blase_auf || { note "Blase lässt sich nicht öffnen"; return 1; }
    osascript >>"$LOG" 2>&1 <<'APPLESCRIPT'
tell application "System Events" to tell process "Headroom"
    set g to group 1 of window 1
    -- Zahnrad: erster der kleinen Knöpfe in der Fußzeile (unterste Zeile, ganz links)
    set fuss to {}
    set tiefstes to 0
    repeat with b in buttons of g
        set y to item 2 of (position of b)
        if y > tiefstes then set tiefstes to y
    end repeat
    set links to 100000
    set zahnrad to missing value
    repeat with b in buttons of g
        set p to position of b
        if (item 2 of p) > tiefstes - 6 and (item 1 of p) < links then
            set links to item 1 of p
            set zahnrad to b
        end if
    end repeat
    click zahnrad
    delay 1.5
    -- Schalter: das erste bedienbare Element nach dem Text „Lightweight mode“
    set gefunden to false
    set els to entire contents of window 1
    repeat with e in els
        try
            if gefunden then
                set r to role of e as text
                if r is in {"AXCheckBox", "AXButton", "AXSwitch", "AXToggle", "AXRadioButton"} then
                    click e
                    exit repeat
                end if
            else if (role of e as text) is "AXStaticText" and (value of e as text) is "Lightweight mode" then
                set gefunden to true
            end if
        end try
    end repeat
    delay 1
    -- zurück: erster Knopf der Seite („Back“)
    try
        click button 1 of group 1 of window 1
    end try
end tell
APPLESCRIPT
    sleep 1
    [ "$(modus)" = "$soll" ] || { note "Modus ließ sich nicht auf $soll stellen (ist $(modus))"; return 1; }
    note "Modus = $soll"
}

zustand() { # Z → Oberfläche herstellen
    case "$1" in
        Z1|Z2) blase_zu ;;
        Z3) blase_auf && knopf_fuer ram ;;
        Z4) blase_auf && knopf_fuer cpu ;;
        Z5) blase_auf && knopf_fuer gpu ;;
        Z6) blase_auf && knopf_fuer energy ;;
        Z7) blase_auf && knopf_fuer thermal ;;
        Z8) blase_zu; ev 'click menu bar item 4 of menu bar 2' >/dev/null; sleep 2 ;;
    esac
}

teil() { # Z Modus(0|1) Label Zusatz…
    local z="$1" m="$2" label="$3" versuch rc=1
    shift 3
    for versuch in 1 2; do
        gesperrt && { note "ABBRUCH: Bildschirm gesperrt"; return 9; }
        setze_modus "$m" || return 8
        zustand "$z" || { note "$label: Zustand $z ließ sich nicht herstellen"; return 7; }
        note "$label Versuch $versuch: Modus=$(modus) metric=$(defaults read com.headroom.app metric) Fenster=$(fenster)"
        scripts/measure-mlw1.sh "$(hpid)" 10 "$OUT" "$label" "$@" 2>>"$LOG"; rc=$?
        note "$label Versuch $versuch: Exit $rc, gesperrt=$(gesperrt && echo ja || echo nein)"
        [ "$rc" -eq 0 ] && break
    done
    sample "$(hpid)" 10 -file "$OUT/sample-$label.txt" >/dev/null 2>>"$LOG"
    return "$rc"
}

art="${1:-probe}"; [ "$#" -gt 0 ] && shift
gesperrt && { note "Bildschirm ist gesperrt – bitte entsperren und neu starten."; exit 9; }
caffeinate -d -i -w $$ &
BASIS="$(fenster)"
START_MODUS="$(modus)"
note "Start $art. PID $(hpid), Fenster in Ruhe $BASIS, Modus $START_MODUS, showTemperature=$(defaults read com.headroom.app showTemperature)"

case "$art" in
probe)
    blase_auf && note "Blase offen: ja" || { note "Blase offen: NEIN"; exit 1; }
    for m in ram cpu gpu energy thermal battery; do knopf_fuer "$m" && note "Reiter $m: ok" || note "Reiter $m: NICHT gefunden"; done
    knopf_fuer ram
    setze_modus 1 && setze_modus 0 && note "Umschalten: ok" || note "Umschalten: FEHLER"
    setze_modus "$START_MODUS"; blase_zu ;;
k5|k5b)
    zusatz=""; endung=""
    if [ "$art" = k5b ]; then zusatz="--ohne-zeichen"; endung="-aus"; [ "$#" -gt 0 ] || set -- Z1 Z4
    else [ "$#" -gt 0 ] || set -- Z1 Z3 Z4 Z5 Z6 Z7 Z8 Z2; fi
    for z in "$@"; do
        if [ "$z" = Z2 ]; then
            # Temperatur-Item an: Neustart mit geänderter Einstellung, danach zurück.
            osascript -e 'tell application id "com.headroom.app" to quit'; sleep 4
            defaults write com.headroom.app showTemperature -bool true; open Headroom.app; sleep 60
            BASIS="$(fenster)"
        fi
        for paar in "0 A1" "1 B1" "1 B2" "0 A2"; do
            set -- $paar "$@"; m="$1"; name="$2"; shift 2
            teil "$z" "$m" "$z-$name$endung" $zusatz; rc=$?
            [ "$rc" -ge 7 ] && { note "Abbruch bei $z-$name (Code $rc)"; break 2; }
        done
        blase_zu
        if [ "$z" = Z2 ]; then
            osascript -e 'tell application id "com.headroom.app" to quit'; sleep 4
            defaults write com.headroom.app showTemperature -bool false; open Headroom.app; sleep 60
            BASIS="$(fenster)"
        fi
    done
    setze_modus "$START_MODUS"; knopf_fuer ram >/dev/null 2>&1; blase_zu
    note "Ende $art. Modus $(modus), metric $(defaults read com.headroom.app metric)" ;;
*) echo "Aufruf: $0 probe | k5 [Z…] | k5b [Z…]" >&2; exit 2 ;;
esac
