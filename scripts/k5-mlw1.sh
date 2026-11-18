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

# Reiter der Blase von links nach rechts (metricOrder): 1 ram, 2 cpu, 3 gpu, 4 energy, 5 thermal, 6 battery.
# Gemessen: Bedienhilfe-Klicks auf die Reiter wirken unzuverlässig (erst beim nächsten Ereignis oder gar nicht),
# die Knopfnummern wechseln, und das kleine Symbol links (Breite 19) zählt mal mit, mal nicht. Darum: die Reiter
# (Breite über 30, oberste Zeile) nach x sortieren und den k-ten mit einem echten Mausklick treffen.
reiter_mitten() { # Zeilen „x y“ der Reitermitten, nach x sortiert
    osascript -e 'tell application "System Events" to tell process "Headroom"
set g to group 1 of window 1
set o to ""
repeat with i from 1 to (count of buttons of g)
set pp to position of button i of g
set ss to size of button i of g
if (item 2 of pp) < 100 and (item 1 of ss) > 30 then
set cx to ((item 1 of pp) + (item 1 of ss) / 2) as integer
set cy to ((item 2 of pp) + (item 2 of ss) / 2) as integer
set o to o & cx & " " & cy & linefeed
end if
end repeat
return o
end tell' 2>>"$LOG" | sed '/^$/d' | sort -n
}
knopf_fuer() { # metric
    local ziel="$1" k mitte versuch
    case "$ziel" in ram) k=1 ;; cpu) k=2 ;; gpu) k=3 ;; energy) k=4 ;; thermal) k=5 ;; battery) k=6 ;; *) return 1 ;; esac
    for versuch in 1 2 3; do
        mitte="$(reiter_mitten | sed -n "${k}p")"
        [ -n "$mitte" ] || return 1
        # shellcheck disable=SC2086
        osascript -l JavaScript scripts/klick-mlw1.js $mitte >/dev/null 2>>"$LOG"
        sleep 1.5
        [ "$(defaults read com.headroom.app metric)" = "$ziel" ] && return 0
    done
    return 1
}

# Echter Mausklick auf das Statusitem. Der Bedienhilfe-Klick (click menu bar item …) öffnet die Blase bei
# zwei Bildschirmen außerhalb jedes Bildschirms (Fenster bei x 8, y 1464) – nicht sichtbar, nicht messbar.
statusklick() { # Nummer des Items in „menu bar 2“
    local xy
    xy="$(osascript -e "tell application \"System Events\" to tell process \"Headroom\"
set mi to menu bar item $1 of menu bar 2
set p to position of mi
set s to size of mi
set cx to ((item 1 of p) + (item 1 of s) / 2) as integer
set cy to ((item 2 of p) + (item 2 of s) / 2) as integer
return (cx as text) & \" \" & (cy as text)
end tell" 2>>"$LOG")"
    # shellcheck disable=SC2086
    osascript -l JavaScript scripts/klick-mlw1.js $xy >/dev/null 2>>"$LOG"
}
blase_auf() { [ "$(fenster)" -gt "$BASIS" ] || { statusklick 3; sleep 2; }; [ "$(fenster)" -gt "$BASIS" ]; }
# Schließt die Blase und prüft das: das Fenster schließt verzögert, ein Klick kann auch ins Leere gehen
# (K5 vom 2026-11-18: Z1-B1/B2 liefen bei offener Blase). Bis zu 3 Klicks, je bis 8 s warten.
blase_zu() {
    local k w
    for k in 1 2 3; do
        [ "$(fenster)" -le "$BASIS" ] && return 0
        statusklick 3
        for w in 1 2 3 4; do sleep 2; [ "$(fenster)" -le "$BASIS" ] && { sleep 1; return 0; }; done
    done
    [ "$(fenster)" -le "$BASIS" ]
}

# Schaltet den Modus in den Einstellungen um und prüft das Ergebnis über die gespeicherte Einstellung.
setze_modus() { # 0|1
    local soll="$1"
    [ "$(modus)" = "$soll" ] && return 0
    blase_auf || { note "Blase lässt sich nicht öffnen"; return 1; }
    osascript >>"$LOG" 2>&1 <<'APPLESCRIPT'
tell application "System Events" to tell process "Headroom"
    set g to group 1 of window 1
    -- Zahnrad: erster der kleinen Knöpfe in der Fußzeile (unterste Zeile, ganz links).
    -- Index statt Referenz und Zwischenvariable: „item 2 of (position of b)“ scheitert mit -1700.
    set n to count of buttons of g
    set tiefstes to 0
    repeat with i from 1 to n
        set pp to position of button i of g
set ss to size of button i of g
        set py to item 2 of pp
        if py > tiefstes then set tiefstes to py
    end repeat
    set links to 100000
    set zi to 0
    repeat with i from 1 to n
        set p to position of button i of g
        if (item 2 of p) > tiefstes - 6 and (item 1 of p) < links then
            set links to item 1 of p
            set zi to i
        end if
    end repeat
    click button zi of g
    delay 2
    -- Schalter: die Seite liegt in einem Scrollbereich; das erste Kästchen nach „Lightweight mode“
    set gefunden to false
    set els to entire contents of scroll area 1 of g
    repeat with e in els
        try
            if gefunden then
                if (role of e as text) is "AXCheckBox" then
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
        Z1|Z2) blase_zu || return 1 ;;
        Z3) blase_auf && knopf_fuer ram ;;
        Z4) blase_auf && knopf_fuer cpu ;;
        Z5) blase_auf && knopf_fuer gpu ;;
        Z6) blase_auf && knopf_fuer energy ;;
        Z7) blase_auf && knopf_fuer thermal ;;
        Z8) blase_zu; statusklick 4; sleep 2 ;;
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
        zeilen="$(wc -l < "$OUT/teile.csv" 2>/dev/null || echo 0)"
        scripts/measure-mlw1.sh "$(hpid)" 10 "$OUT" "$label" "$@" 2>>"$LOG"; rc=$?
        note "$label Versuch $versuch: Exit $rc, gesperrt=$(gesperrt && echo ja || echo nein)"
        # Blase nach dem Teil noch im richtigen Zustand? Sonst Teil verwerfen (Zeile in teile.csv streichen) und wiederholen.
        # (K5 vom 2026-11-18: in Z7 schloss die Blase von selbst bzw. stand schon zu.)
        if [ "$rc" -eq 0 ]; then
            case "$z" in Z1|Z2) [ "$(fenster)" -le "$BASIS" ] && ok=1 || ok=0 ;; *) [ "$(fenster)" -gt "$BASIS" ] && ok=1 || ok=0 ;; esac
            if [ "$ok" -eq 0 ]; then
                note "$label Versuch $versuch: Fenster am Ende $(fenster) passt nicht zum Zustand $z – Teil verworfen"
                head -n "$zeilen" "$OUT/teile.csv" > "$OUT/teile.csv.neu" && mv "$OUT/teile.csv.neu" "$OUT/teile.csv"
                rc=5
            fi
        fi
        [ "$rc" -eq 0 ] && break
    done
    sample "$(hpid)" 10 -file "$OUT/sample-$label.txt" >/dev/null 2>>"$LOG"
    return "$rc"
}

art="${1:-probe}"; [ "$#" -gt 0 ] && shift
gesperrt && { note "Bildschirm ist gesperrt – bitte entsperren und neu starten."; exit 9; }
caffeinate -d -i -w $$ &
if [ "$(fenster)" -gt 0 ]; then statusklick 3; for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 2; [ "$(fenster)" -eq 0 ] && break; done; fi   # Blase von früher schließen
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
