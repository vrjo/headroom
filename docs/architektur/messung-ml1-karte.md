# M-L1 Karte – Messen, wo der Speicher bleibt

Plan: `docs/architektur/ai-dashboard.md` „M-L1“. Hintergrund: `docs/CONCEPT-AI-DASHBOARD.md` §6 (Ziel ≤ 30 MB nach
1 h geschlossen, Spitze ≤ 60 MB), `docs/CONCEPT-HEADROOM-NETZ.md` §4 (Kandidaten), Entscheidung E3/E15 in ai-dashboard.md.

## Auftrag
1. Messhilfe `scripts/measure-ml1.sh <pid> <ausgabeordner> <label>`: schreibt `vmmap --summary`, `heap -s <pid>`
   (falls Rechte fehlen: vermerken, weiter), `footprint <pid>` und `ps -o rss,vsz,%cpu` mit Zeitstempel in je eine
   Datei und eine Zeile `label;zeit;phys_footprint_MB;peak_MB;rss_MB;cpu` in `<ausgabeordner>/reihe.csv`.
2. Laufende `Headroom.app` (aus dem Repo-Ordner) ist ein alter Build: beenden (`osascript -e 'quit app "Headroom"'`,
   sonst `kill <pid>`) und den aktuellen Build `open "Headroom.app"` starten. `HeadroomAgents`, `HeadroomChargeDaemon`
   nicht anfassen. Vorher `./build.sh` nur, wenn `Headroom.app` älter als HEAD ist.
3. Messen: t0 (gleich nach Start, ~30 s warten), t+5 min geschlossen. Dashboard offen: prüfen, ob es sich ohne Klick
   öffnen lässt (Debug-Schalter, URL, AppleScript im Code suchen). Geht es nicht: im Protokoll „offen: Messung am
   Gerät nötig“ und nichts bauen.
4. Ursachen: aus `vmmap`/`heap` die größten Posten (Regionen, Klassen nach Größe) als Rangliste; Kosten der doppelten
   Prozessmessung (E3): aus vorhandenen Testausgaben/Zeitmessungen (`ProcessTable.scan` warm ~1,5 ms) und
   Heap-Anteil, so weit belegbar.
5. Protokoll `docs/architektur/messung-ml1.md`: Tabelle der Messpunkte, Rangliste der Ursachen mit Belegzahl,
   Vergleich zu PROJECT-STATE (25–29 MB über 10 min), offene Punkte (1-h-Wert folgt per Hintergrundreihe).

## Fertig wenn
- `scripts/measure-ml1.sh` läuft gegen die neue Headroom-PID ohne Fehler; `reihe.csv` hat ≥ 2 Zeilen.
- `messung-ml1.md` mit Zahlen und Rangliste vorhanden; Rohdaten unter `docs/architektur/messung-ml1/`.

## Grenzen
- Nichts an `Sources/` oder `Tests/` ändern. Kein Commit. Keine Befehle > 10 min; nicht auf 1 h warten.
- Footprint geschlossen > 40 MB oder Messung unmöglich → anhalten und melden.
