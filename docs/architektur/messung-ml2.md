# M-L2 – Messung und erste Änderung (2026-11-16)

Rohdaten: `docs/architektur/messung-mn1/lauf3-ruhig/` (`reihe.csv`, `footprint.txt`). `sample`-Ausgabe lag im Scratchpad.

## Ruhelast (Fenster geschlossen, kein Host, HEAD 2ee4687)
- 10 min, alle 30 s `ps`: nach einem kurzen Klickblock (7 Klicks 22:01:14–19 laut Unified Log, Spitze 3,6 % / 85 MB RSS) fällt die CPU
  auf 0,0–0,5 %. CPU-Zeit insgesamt 7,0 s in 630 s = 1,1 % **einschließlich** des Klickblocks.
- Direkt gemessen (`ps time` vor/nach 11 s, `sample` 10 s, ohne Klick): 0,08 s = **≈ 0,7 %**. Das erfüllt das harte Kriterium ≤ 1 %.
  Das frühere Ziel < 0,3 % bleibt unerreicht und ist bei 1-s-Takt (Owner-Entscheidung, `Bands.swift`) nicht realistisch.
- Verteilung im Sample (Hauptfaden 64 ms von 8710): Zeichnen des Menüleisten-Items (`NSStatusBarButtonCell`, `TwoLineImage.make`) ≈ 27 ms,
  `tickPressure` (SMC-Lesen in `PowerSampler`, CPU-Sampler) 13 ms. Der Rest ist Leerlauf. Die Bilder werden bereits nur bei Wertänderung
  neu gesetzt (`if current != next`), es gibt dort keinen weiteren billigen Hebel.
- Verworfen als Kandidaten (kein Beleg bei geschlossenem Fenster): Takt 3 s → 5 s bei offenem Dashboard, Scan nur bei Änderung,
  SwiftUI-Neuzeichnen. Sie betreffen nur das offene Fenster und bleiben ungemessen.

## Speicher
- Footprint nach Klickblock am Ende der Reihe: **41 MB** (Start 30 MB). `MALLOC_SMALL` 25 MB dirty, `CG image` 5,6 MB. Wie in M-L1: Zerstückelung
  nach dem Öffnen, Heap wird nicht zurückgegeben.
- **Änderung:** `MemoryRelief` (`Sources/Headroom/MemoryRelief.swift`) ruft `malloc_zone_pressure_relief(nil, 0)` 3 s nach dem Schließen
  der letzten Oberfläche (Entprellen, bei erneutem Öffnen zurückgenommen) und einmal 30 s nach dem Start. Tests: `MemoryReliefTests` (5), `swift test` 423 Tests, 0 Fehler.
- Messung nach Start (Release, neu gebaut): Footprint **26 MB** nach ~65 s (vorher 31,8 MB bei +40 s, M-L1).
- **Offen:** Wirkung nach dem Schließen des Fensters (Klick nötig, Nutzer): Fenster öffnen, schließen, nach 10 s
  `footprint $(pgrep -x Headroom)`; Erwartung deutlich unter 41 MB. Reicht das nicht, bleibt `CG image` (Bildcaches) als nächster Kandidat.
