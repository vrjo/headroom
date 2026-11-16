# M-A1e Messung (K5) – Leichtigkeit des neuen AI-Dashboards

Karte: `docs/architektur/ai-dashboard-ma1e-karten.md` (K5). Messhilfe: `scripts/measure-ml1.sh`.
Rohdaten: `docs/architektur/messung-ma1e/` (`reihe.csv`, `*-vmmap/heap/footprint/ps.txt`, `*-cpu.txt`, `ws-*.txt`, `gpu-ioreg.txt`, `offen-ax-kopf.txt`).
Spitzen-Fänger der neuen Instanz: `docs/architektur/messung-ml1/peaks-neu/` (die alte Auswertung unter `peaks/` blieb unberührt, dort kam nur der Ausschlag der Basis-Öffnung 13:59:12 dazu).

## Ablauf

- Basis: laufende alte App (PID 18287, K0-Stand, gestartet 13:13:40, ~45 min). Dashboard per System Events (Menüleisten-Item 4) geöffnet 13:59:14, nach 30 s gemessen, danach wieder geschlossen.
- `./build.sh` Exit 0 (Release, Version 1.3.0). Alte Instanz per `osascript quit` beendet, neue per `open Headroom.app`: **PID 17995**, Start 14:01:02. Neuer Spitzen-Fänger: PID 18005.
- Geschlossen nach 5 min: 14:06:17. Danach WindowServer und Headroom je 30 s bei geschlossenem Dashboard (`top -l 31 -s 1`, Mittel der Proben 2–31).
- Offen: Dashboard 14:07:38 geöffnet (System Events), `measure-ml1.sh` 14:08:09 (31 s nach dem Öffnen), danach Headroom- und WindowServer-`top` gleichzeitig. Danach wieder geschlossen.
- Erster offener `top`-Lauf (`offen-cpu.txt`, `ws-offen.txt`) wurde durch gleichzeitige AX-Abfragen und `ioreg` der Gegenprobe gestört; wiederholt ohne Eingriff (`offen-cpu2.txt`, `ws-offen2.txt`). Maßgeblich ist der zweite Lauf.

## Werte und Grenzwerte (R8)

| Messung | Wert | Grenze | Urteil |
|---|---|---|---|
| Basis offen (alte App): Footprint / Spitze | 43,1 / 43,7 MB | – | Basis |
| Basis offen: Headroom-CPU (Mittel 30 s) | 3,19 % | – | Basis |
| Neu offen: Footprint (31 s nach Öffnen) | 34,1 MB (Spitze 34,2; später 35,4 laut Fänger) | ≤ Basis + 3 = 46,1 MB | ok |
| Neu offen: Headroom-CPU (Mittel 30 s, sauberer Lauf) | **3,42 %** (gestörter Lauf 4,42 %) | ≤ 1 % eines Kerns | **überschritten** |
| Neu geschlossen nach 5 min: Footprint | 24,2 MB (Spitze 32,1) | ≤ 25,4 MB | ok |
| Neu geschlossen: Headroom-CPU (Mittel 30 s, nach 5 min) | 0,44 % | – (Vergleich) | – |
| WindowServer-CPU geschlossen / offen (Mittel 30 s) | 47,06 % / 42,92 % (gestört 44,00 %) | – | – |
| WindowServer-Delta offen − zu | −4,1 % (−3,1 % im gestörten Lauf) | ≤ 2 % eines Kerns | ok (Rauschen größer als Delta) |
| GPU-Gegenprobe: Last-Block Claude GPU + Other WindowServer GPU | 7 % + 63 % = 70 % (zweite Probe 8 % + 62 % = 70 %) | ± 15 Punkte zu `Device Utilization %` | ok |
| `Device Utilization %` (ioreg, drei Proben im Abstand 4 s) | 66 / 55 / 66 (Mittel 62,3) | – | Abstand 4 / 15 / 4 Punkte, Maximum genau an der Grenze |
| Pulsierende (arbeitende) Zeilen beim Messen | 2 Hauptchat-Zeilen (Running command; Working · 1 agent working) | ≥ 3 | **Vorgabe nicht erreicht** |

Beim offenen Lauf standen zusätzlich 3 Zeilen „Left running · no chat attached“ (nicht arbeitend) in der Liste. `swift test`: `Executed 233 tests, with 4 tests skipped and 0 failures`.

## Auffälligkeiten

- **Headroom-CPU offen 3,4 % statt ≤ 1 %**: Grenzwert überschritten. Die alte Basis lag mit 3,19 % kaum darunter; die neue Version ist also nicht schwerer, erreicht das Ziel von 1 % aber nicht. Nach Stoppsignal der Karte nicht nachgebessert.
- Nur 2 arbeitende Zeilen statt 3 (CPU offen kann mit mehr arbeitenden Zeilen höher liegen).
- Footprint offen deutlich unter der Basis (34 gegen 43 MB); nach dem Schließen blieb er bei 36,0 MB (Spitze 37,1 MB, Stand 14:10) – also über der 5-min-Grenze von 25,4 MB, die aber nur für „geschlossen nach 5 min ohne Öffnung“ gilt.
- WindowServer-CPU schwankt mit anderem Bildschirminhalt (47 % bei geschlossen); der Delta-Wert liegt im Rauschen.
- `ps`-CPU in `reihe.csv` ist der Lebensdurchschnitt seit Start (7,2 / 10,3 %), nicht die 30-s-Rate; maßgeblich sind die `top`-Mittel.
