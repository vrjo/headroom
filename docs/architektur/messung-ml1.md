# M-L1 Messung – Wo der Speicher bleibt

Karte: `docs/architektur/messung-ml1-karte.md`. Messhilfe: `scripts/measure-ml1.sh <pid> <ordner> <label>`.
Rohdaten: `docs/architektur/messung-ml1/` (`reihe.csv`, je Messpunkt `*-vmmap.txt`, `*-heap.txt`, `*-footprint.txt`, `*-ps.txt`).

## Aufbau

- `Headroom.app` war älter als HEAD a8f0219 (K4b ändert `Sources/`): `./build.sh` (Release, Version 1.3.0, Build 87), Exit 0.
- Alte Instanz (PID 10653, gestartet 2026-11-15 23:12) per `osascript quit` beendet, neue Instanz per `open "Headroom.app"`:
  **PID 76714**, Start 11:49:27. `HeadroomAgents` (PID 65293) und `HeadroomChargeDaemon` unberührt.
- Standard-Einstellungen des Nutzers (AI-Item an, Dashboard geschlossen, kein Dashboard je geöffnet).
- Gemessen wurde nur die Release-App; Dashboard war nie offen.

## Messpunkte

| Label | Zeit | Footprint MB | Spitze MB | RSS MB | CPU % |
|---|---|---|---|---|---|
| t0 (Start + ~40 s) | 11:50:07 | 31,8 | 31,9 | 69,8 | 1,2 |
| t+5 min (geschlossen) | 11:55:05 | 24,9 | 32,0 | 69,0 | 0,7 |
| Dashboard offen | – | – | – | – | – |
| t+1 h geschlossen (Dashboard war zwischendurch offen, ~35 Chats) | 12:49:57 | **54,4** | **162,2** | 38,9 | 0,0 |

**1-h-Wert verfehlt das Ziel (≤ 30 MB, Spitze ≤ 60 MB).** Zwischen t5min und t1h hat der Nutzer das Dashboard mit
~35 Chats geöffnet. Danach: `MALLOC_SMALL` 38,4 MB dirty bei nur ~14 MB lebendem Heap (Zerstückelung nach der
Spitze), `non-object` 2,3 → 5,3 MB, `Swift Metadata` 0,57 → 1,65 MB, `CG image` 2,3 → 6,1 MB. Die Spitze 162 MB
entsteht beim offenen Dashboard; Ursache offen → Diagnose vor M-A1e (siehe `ai-dashboard.md` M-A1e K0).

MB = MiB; Footprint = `phys_footprint` aus `footprint -f bytes` (Spitze: `phys_footprint_peak`). Die Spitze 32,0 ist der Start-Spitzenwert, kein späterer Ausschlag.

**Dashboard offen: Messung am Gerät nötig.** Im Code gibt es keinen Weg ohne Klick: kein Debug-Schalter, kein
URL-Schema (`CFBundleURLTypes` fehlt), kein AppleScript-Wörterbuch, kein Startargument, keine Umgebungsvariable,
kein globaler Kurzbefehl (Suche in `Sources/` nach `CommandLine`, `ProcessInfo...arguments`, `NSAppleEventManager`,
`onOpenURL`, `hotkey`, `scheme`). Geöffnet wird nur über Klick auf das Menüleisten-Item (`MenuBarController`
`sendAction(on:)`). Nichts gebaut.

## Ergebnis auf einen Blick

- Geschlossen: **24,9 MB nach 5 min**, 31,8 MB direkt nach dem Start. Ziel (≤ 30 MB nach 1 h, Spitze ≤ 60 MB) ist
  nach 5 min erreicht, die Spitze 32 MB liegt weit unter 60 MB. Der 1-h-Wert fehlt noch.
- Vergleich zu den Vorwerten: 57,8 MB / Spitze 165,6 MB (`CONCEPT-AI-DASHBOARD.md` §6, NETZ §1; Stand mit Zeitreise)
  und 25–29 MB über 10 min (`PROJECT-STATE.md` §4). Der heutige Wert (24,9 MB) liegt am unteren Rand von PROJECT-STATE;
  der Abstand 57,8 → 24,9 MB entspricht dem Wegfall der Zeitreise (M-T1) und weiterer Änderungen seit NETZ §1.
- Auffällig: der Start-Überhang. t0 hat 6,9 MB mehr als t+5 min, fast ganz `MALLOC_SMALL` (24,5 → 16,3 MB dirty).

## Ursachen, nach Größe

Grundlage: `footprint` (dirty, t+5 min, Summe 26,1 MB = 24,9 MiB), `vmmap --summary`, `heap -s`.

| Rang | Posten | Beleg t+5 min (t0) | Anteil | Bemerkung |
|---|---|---|---|---|
| 1 | `MALLOC_SMALL` (Heap-Seiten, Zone `DefaultMallocZone`) | 16,3 MB dirty (24,5) | 62 % | Lebende Objekte nur 7,9 MB (8,1 MB in `heap`). Rest ist Zerstückelung: `FRAG` 51 % (68 % bei t0), 8,5 MB (16,4) nicht zurückgegebene/ungenutzte Seiten, davon 9,8 MB (17,5) komprimiert/ausgelagert. Das ist der Start-Überhang und der größte Hebel (`malloc_zone_pressure_relief`, NETZ §4 Nr. 5). |
| 2 | Lebende Heap-Objekte `non-object` | 2,3 MB, 11 278 Blöcke (2,4) | 9 % | Rohpuffer, ohne Typnamen (kein MallocStackLogging); Quelle nur mit Allocations-Trace bestimmbar. |
| 3 | `CFString` | 0,98 MB, 13 057 Stück (0,95 MB, 12 467) | 4 % | Dazu `NSMutableDictionary` (Storage) 0,58 MB, 2 365 Stück (0,52 MB, 1 653); `NSMutableArray` 2 189 (1 567). Zähler wächst in 5 min um ~700 Wörterbücher und ~600 Strings – Wachstum beobachten (1-h-Reihe). |
| 4 | `CG image` | 2,3 MB dirty, 97 Regionen (1,3 MB, 69) | 9 % | wächst um 1,0 MB in 5 min: Bilder (Menüleiste, Icons). Hängt am Plan „Icons auf 40 Stück“ (NETZ §4 Nr. 4). |
| 5 | `__DATA_DIRTY` + `__DATA` + `MALLOC metadata` | 2,1 + 1,2 + 1,0 MB | 17 % | Framework-Grundlast (SwiftUI, AppKit), 865 + 959 Regionen; nicht veränderbar. |
| – | `Swift Metadata` | 0,57 MB, 37 Blöcke | 2 % | Typmetadaten der Frameworks, nicht veränderbar. |

Eigene Strukturen im Heap (Zahlen aus `heap -s`, t+5 min), alle klein:

| Struktur | Bytes | Anmerkung |
|---|---|---|
| `Headroom.LeakRadar.Point`-Arrays | 129 KB (117 Arrays) | |
| `SwiftUI.PlatformItemList.Item`-Arrays | 166 KB (40) | Oberfläche des Popovers/Menüs |
| `[MemorySample]` | 82 KB (1 Array) | |
| `[ProcessEntry]` | 50 KB (272 Arrays, Wert bei t0) | |
| `Dictionary<Headroom.ProcessIdentity, String>` | 98 KB (2) | |
| `ProcessCore.ProcessTable` Statik-Dictionary | 66 KB | |
| CPU-Stempel-Dictionaries (`Headroom` und `ProcessCore`) | je 49 KB | |

Keine eigene Struktur über 0,2 MB. Die in NETZ §4 vermuteten Verdächtigen (`timeline.json`, `top`-Ausgabe als Ganzes,
266 Icons) tauchen im geschlossenen Zustand nicht als Posten auf: keine große `Data`/`String`-Klasse in der Rangliste.

### Doppelte Prozessmessung (E3)

- Zeit: `ProcessTable.scan` warm **1,2 ms** für 454 eigene Prozesse (`swift test --filter testScanTimeStaysSmall`,
  Debug-Build, heute gemessen; Karte nennt ~1,5 ms). Der AgentSampler tickt geschlossen alle 15 s (mit 5 s Toleranz):
  ca. 0,008 % CPU. `ProcessScanner` (Headroom) läuft zusätzlich alle 3 s offen / 30 s im Hintergrund und startet
  dafür `top -l 2 -s 1` als eigenen Prozess; dessen Kosten wurden hier nicht getrennt gemessen.
- Speicher: die doppelt gehaltenen Tabellen (`ProcessIdentity`-Dictionaries beider Seiten, CPU-Stempel zweimal)
  sind zusammen **ca. 0,26 MB** im Heap (98 + 66 + 2 × 49 KB), also ~1 % des Footprints.
- Ergebnis: Die doppelte Messung ist **kein** Speicherposten. Eine Umstellung (E3) würde höchstens ~0,2 MB sparen.
  Nicht belegt: Kosten der `top`-Läufe (CPU-Zeit je Lauf) – dafür bräuchte es eine Zeitmessung an `fetchTopStats`.

## Rangliste der Ursachen (kurz)

1. Zerstückelter Heap (`MALLOC_SMALL`): 16,3 MB dirty bei nur 7,9 MB lebenden Objekten; nach Start 24,5 MB.
2. Rohpuffer ohne Typ (`non-object`): 2,3 MB.
3. `CG image`: 2,3 MB, wächst (+1,0 MB in 5 min).
4. `CFString`/`NSMutableDictionary`/`NSMutableArray` (Foundation): ca. 1,6 MB, Zähler wachsen.
5. Framework-Grundlast (`__DATA*`, `MALLOC metadata`): ca. 4,3 MB, nicht beeinflussbar.

## Offene Punkte

- 1-h-Wert (geschlossen) steht aus: Hintergrundreihe `scripts/measure-ml1.sh 76714 docs/architektur/messung-ml1 t1h`
  (PID wechselt bei jedem Neustart; Prozess zuvor mit `pgrep` prüfen). Wachstum von `CG image` und der Foundation-Zähler
  dabei beobachten.
- Dashboard offen: Messung am Gerät nötig (Item anklicken, ~30 s warten, `scripts/measure-ml1.sh <pid> <ordner> offen`; dann schließen und nach 1 min ein `zu`).
- Spitze beim Öffnen und nach dem Schließen (E15: Cache und Hosting-View werden freigegeben) ist ungemessen.
- Typen der `non-object`-Blöcke: nur mit `MallocStackLogging` oder Instruments bestimmbar.
- Kosten der `top`-Läufe des `ProcessScanner` (CPU-Zeit je Lauf) fehlen.
- Ableitung für M-L2: erst nach 1-h-Wert und Dashboard-offen-Wert entscheiden, ob `malloc_zone_pressure_relief`
  nach dem Start und nach dem Schließen nötig ist; heute reicht die Grundlast bereits unter dem Ziel.
