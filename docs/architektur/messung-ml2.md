# M-L2 – Messung bei geschlossenem Fenster (2026-11-16)

Rohdaten: `docs/architektur/messung-mn1/lauf3-ruhig/` (`reihe.csv`, `footprint.txt`). Das Dashboard offen steht in `messung-mu0.md`.

## Ruhelast (Fenster geschlossen, kein Host, HEAD 2ee4687)
- 10 min, alle 30 s `ps`: nach einem kurzen Klickblock (7 Klicks 22:01:14–19 laut Unified Log, Spitze 3,6 % / 85 MB RSS) fällt die CPU
  auf 0,0–0,5 %. CPU-Zeit insgesamt 7,0 s in 630 s = 1,1 % **einschließlich** des Klickblocks.
- Direkt gemessen (`ps time` vor/nach 11 s, `sample` 10 s, ohne Klick): 0,08 s = **≈ 0,7 %**. Das erfüllt das harte Kriterium ≤ 1 %.
  Das frühere Ziel < 0,3 % bleibt unerreicht und ist bei 1-s-Takt (Owner-Entscheidung, `Bands.swift`) nicht realistisch.
- Verteilung im Sample (Hauptfaden 64 ms von 8710): Zeichnen des Menüleisten-Items ≈ 27 ms, `tickPressure` (SMC-Lesen, CPU-Sampler) 13 ms.
  Die Bilder werden bereits nur bei Wertänderung neu gesetzt; dort gibt es keinen weiteren billigen Hebel.

## Speicher: Heap-Rückgabe ausprobiert und verworfen
- Nach dem Öffnen des Dashboards stehen 36–41 MB Footprint, davon `MALLOC_SMALL` 23–25 MB. Versuch: `malloc_zone_pressure_relief(nil, 0)` 3 s nach
  dem Schließen und 30 s nach dem Start (Commit 032be02, 5 Tests).
- **Ergebnis: keine Wirkung.** Nach dem Schließen (Dashboard per Klick geöffnet, 2,5 min, geschlossen): Footprint 37 → 36 → 35 MB (nach 10 s / 30 s).
  `heap`: lebende Objekte 11,6 MB (72 655 Blöcke); `vmmap`: `MALLOC_SMALL` 10,3 MB resident + 11,3 MB komprimiert/ausgelagert, `(empty)` 20,9 MB mit 64 KB
  resident. Die Seiten sind belegt (Zerstückelung durch verstreute lebende Blöcke), nicht leer; der Footprint zählt komprimierte Seiten mit.
  `pressure_relief` kann nichts verdichten. Der Start-Wert (26–27 MB) unterscheidet sich nicht von dem ohne Relief (M-L1: 24,9–31,8 MB je Zeitpunkt).
- Daher wieder entfernt (kein Code ohne Beleg). Ein echter Hebel wäre, die Spitzen-Allokationen beim Öffnen zu vermeiden (Dashboard-Ansicht,
  Transkript-Puffer), nicht das Zurückgeben danach. Kandidat für M-Ü0/M-Ü1, nur mit Allocations-Trace belegbar.
