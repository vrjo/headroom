# M-C1 Messung – Bundle, Gerätecheck, Speicher (Karte K5)

Karte: `docs/architektur/ai-dashboard-mc1-karten.md` (K5). Messhilfe: `scripts/measure-ml1.sh <pid> <ordner> <label>`.
Rohdaten: `docs/architektur/messung-mc1/` (`reihe.csv`, je Messpunkt `*-vmmap.txt`, `*-heap.txt`, `*-footprint.txt`, `*-ps.txt`).

## Aufbau

- HEAD f658f21. `build.sh` kopiert `HeadroomQuery` als `headroom-query` ins Bündel und signiert es vor `Headroom` und dem Bündel.
- `./build.sh` (Release, Version 1.3.0), Exit 0, `==> Fertig`. `codesign -v` auf `headroom-query`: ok.
- Alte Instanz (PID 17995) per `osascript quit` beendet, neue per `open "Headroom.app"`: **PID 18627**, Start 14:58:38.
  `HeadroomAgents`-Prozess und `HeadroomChargeDaemon` unberührt.
- Standard-Einstellungen des Nutzers, Dashboard in der ganzen Messung nie geöffnet.
- Gemessen wurde nur die Release-App (Bündel).

## Prüfpunkte

| Schritt | Prüfpunkt | Ergebnis | Urteil |
|---|---|---|---|
| 1 | `./build.sh` Exit 0, Neustart | Exit 0, PID 18627 | ok |
| 2 | Socketdatei `collector.sock` | `srw-------`, Besitzer eigener Nutzer | ok |
| 3 | `$Q` (ohne Option) | Exit 0; Schlüssel `v, at, host, os, system, apps, agents, history, projectHistory`; `agents` = null; `system` mit `cores, cpuPct, pressure, ramTotal, ramUsed, swapUsed, watts` | ok |
| 3 | `$Q --agents` erste Anfrage | Exit 0, `agents` = null (Takt aus, erwartet) | ok |
| 3 | `$Q --agents` nach 3 s | Exit 0, `agents` = Array mit 13 Einträgen; Schlüssel je Eintrag `chat, cpuPct, procs, project, ram, status, tool` (Inhalte nicht notiert) | ok |
| 4 | `$Q --since -1` | Exit 2 | ok |
| 4 | `$Q --since 99999999999` | Exit 1, Antwort `bad-since` | ok |
| 4 | 5000 Bytes `x` per `nc -U` | Antwort `too-large`; danach `$Q` Exit 0 | ok |
| 5 | `lsof -nP -a -p 18627 -i` | keine Zeile (rc 1) | ok |
| 5 | `grep -rnE "AF_INET\|AF_INET6\|URLSession\|NWListener\|NWConnection\|CFSocket\|getaddrinfo" Sources/` | leer (rc 1) | ok |
| 6 | Speicher (siehe unten) | im Grenzwert | ok |
| 7 | Headroom beendet: `$Q` Exit 3, Socketdatei weg | Exit 3, `collector.sock` nicht vorhanden | ok |
| 7 | Headroom wieder geöffnet | PID 27820, Start 15:10:23, Socket `srw-------`, `$Q` Exit 0 | ok |
| – | `swift test` | `Executed 313 tests, with 4 tests skipped and 0 failures` | ok |

## Messpunkte (Einheit MB = MiB)

| Label | Zeit | Footprint MB | Spitze MB | RSS MB | CPU % (`ps`) | CPU % (`top`, Samples) |
|---|---|---|---|---|---|---|
| t5min (≈5 min ohne Anfragen; zuvor Schritte 3–5 ab 14:59) | 15:04:18 | 25,9 | 31,7 | 81,0 | 0,0 | 0,0 / 0,6 / 0,9 |
| abfrage5min (5 min `--agents` alle 3 s, 101 Anfragen, alle Exit 0) | 15:09:56 | 24,8 | 31,7 | 81,2 | 0,0 | 0,0 / 0,5 / 1,1 |

Vergleich:

| Grenze | Wert | Messung | Urteil |
|---|---|---|---|
| ohne Anfragen ≤ M-L1 24,9 + 2,0 = 26,9 MB | 26,9 | 25,9 | ok |
| ohne Anfragen ≤ M-A1e 24,2 + 2,0 = 26,2 MB | 26,2 | 25,9 | ok |
| mit Abfrage alle 3 s ≤ Wert ohne Anfragen + 3 MB | 28,9 | 24,8 | ok (−1,1 MB) |

## Auffälligkeiten

- Die ersten Anfragen (Schritte 3–4) liegen vor dem 5-min-Fenster ohne Anfragen; der Fänger-Lauf `t5min` begann danach mit 5 min Ruhe.
- Der Footprint lag mit Abfrageschleife unter dem Wert ohne Anfragen (24,8 gegen 25,9 MB); der Server hält keinen Zustand über Anfragen hinaus. Der Unterschied liegt im üblichen Rauschen des Heaps nach dem Start.
- `ps`-CPU ist ein gleitender Wert und blieb bei 0,0; maßgeblich sind die `top`-Samples (≤ 1,1 %).
- Spitzen-Fänger (`peak-watch.sh`, Schritt 8 MB) meldete in dieser Zeit keinen neuen Anstieg in `peaks-neu/peaks.csv`.
