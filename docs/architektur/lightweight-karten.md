# M-LW1 – Karten: Lightweight-Modus

Quelle: `docs/architektur/lightweight-konzept.md` (§2 Maßnahmen, §3 Verhalten, §4 Messplan, §5 Schnitt, **§7 Entscheidungen**). Stand des Codes:
HEAD `16eb17a`, `swift test` 907 Tests, 17 übersprungen, 0 Fehler. Anker unten an diesem Stand geprüft. Überarbeitet nach Review S1
(Sol 18 Befunde, `zweitblick` 6 Befunde) und nach Review Astra (Teil 1, Befunde 1–19); Folgen am Ende unter „Review-Folgen S1“ und
„Review-Folgen Astra“. Kartennamen ab K2 sind seit Astra neu vergeben (K2a geteilt, K3a geteilt, K6 geteilt); die S1-Tabelle nennt die alten Namen.

**Gilt aus §7:** L1 + L2 (GPU-/Power-Verlauf aus), L2b (Leistung ruht, wenn Watt-Item aus und Akku-Item aus bzw. kein Akku und weder POWER noch
BATTERY sichtbar ist), L3 (`top` seltener), L4/L5/L6 (Temperatur-Lockerungen und Blase im 2-s-Takt, nur im Modus), L7 (Agenten-Takt). **Entfällt:**
L1b (GPU wird weiter gemessen), L8 und Konzept-K4 (Chat-Verlauf bleibt vollständig), L9. **Bedingt:** L3 (Tor K0b), L10 (Karte K3d, nur nach Tor
K0b). Modus voreingestellt **aus**; GPU- und POWER-Reiter bleiben mit Live-Zahlen und Hinweis statt Kurve.

**Bekannte Einschränkung (Fern-Mac, bewusst ohne Remote-Änderung):** `QueryState.system` meldet `sample.watts` an einen beobachtenden Mac
(`QueryState.swift` `system(sample:…)`, Anzeige `RemoteMenuBar.swift`). Ruht die Leistung (L2b), sieht der andere Mac für diesen keine Watt.
Einen Indikator „Fern-Mac hat kürzlich `system` abgefragt“ gibt es nicht: `QueryState.lastDemand` wird nur bei `request.agents` gesetzt, und
`RemoteMonitor` fragt `agents` nur bei `wantsAgents`. Ein neuer Indikator wäre eine Änderung am Abfrageweg – Konzept-Tabelle §1 „Fernabfrage: nicht
Teil von Lightweight“. Darum: Hint (K1) und Hilfe (K6b) nennen es – nur solange L2b ausgeliefert wird.

**Ausgewiesene Ausnahme (TEMP-Reiter, Hauptchat-Entscheidung):** Die TEMP-Spur hat ihren eigenen Takt (`tickThermal`, im Modus 1 s). Solange
TEMP offen ist, aktualisieren Spur und Temperatur-Item darum jede Sekunde, nicht im 2-s-Blasentakt und nicht alle 5 s. Keine Umtaktung; Hint
(K1), Hilfe (K6b), Gerätetest und Urteil (K5) nennen die Ausnahme.

Keine Karte berührt einen Pfad der Risiko-Liste: keine Risiko-Karte. Der Satz hat 14 Karten → **S1: `zweitblick` + Sol `pruefen`** (erledigt,
Folgen eingearbeitet), danach Review Astra (eingearbeitet). Über ~12 Karten: Die zweite Hälfte (K5, K6a, K5b, K6b) prüft der Chat vor ihrem Start
gegen den Stand nach K3d (Anker, Testzahl, ausgelieferte Maßnahmen); ändert sich dort etwas, plant ein neuer `kartenplaner`-Lauf sie neu.

## Schnitt und Ausführer

| Karte | Inhalt | Ausführer | Form |
|---|---|---|---|
| K0a | Zeichenzähler (`Logger`, debug, nur bei geändertem Inhalt) in der Menüleiste, robustes Messskript mit Versuchs-ID | Sol medium (Codex) | Kurzvorlage |
| K0b | **Messkarte für den Hauptchat:** Grundlinie Z1–Z8, CPU je `top`-Lauf, Bildwechsel je Item, Tor L3/L10 | Hauptchat | Messkarte |
| K1 | Schalter `lightweightMode`, `Tuning.Light`, `Lightweight`, Gruppe PERFORMANCE | Sol medium (Codex) | Kurzvorlage |
| K2a | Ehrliche GPU-Lesung: nicht gemessene Auslastung ist `nil` (`gpuPercent` optional, Live-Kopf „—“) | Sol medium (Codex) | Kurzvorlage |
| K2b | Verlauf ohne GPU/Watt im Modus (L1, L2), L2b mit Aufrufzähler, sichtbarer Energiereiter, Test-Tick | Sol medium (Codex) | Kurzvorlage |
| K2c | Platzhalter GPU/POWER, Skala und Mittelwert aus, Höhen-Snapshot sechs Reiter × zwei Modi | Sol medium (Codex) | Kurzvorlage |
| K3a | Takte im Modus: L3, L5 (mit Frischesignal für den Verlauf), L7 | Sol medium (Codex) | Kurzvorlage |
| K3b | L4: TEMP-Spur 1 s, Punkte bleiben beim Umschalten, Lage und Hover über `ThermalPoint.time` | Sol medium (Codex) | Kurzvorlage |
| K3c | L6: Blase veröffentlicht im Modus jeden 2. Tick (auch Verlauf, Temperatur, Akku), Menüleiste jeden | Sol medium (Codex) | Kurzvorlage |
| K3d | L10 Watt-Totzone 2 W im Modus – **nur wenn Tor K0b „L10: ja“** | Sol medium (Codex) | Kurzvorlage |
| K5 | **Messkarte für den Hauptchat:** Nachher A-B-B-A (instrumentiert), Gerätetest, Urteil einzeln/Paket | Hauptchat | Messkarte |
| K6a | Zeichenzähler aus K0a entfernen | Sol medium (Codex) | Kurzvorlage |
| K5b | **Messkarte für den Hauptchat:** ausgelieferter Stand ohne Zähler, Z1 und Z4 A-B-B-A → Doku-Zahlen | Hauptchat | Messkarte |
| K6b | Hilfetext, PROJECT-STATE §3/§4, `ueberblick.md` | Sol medium (Codex) | Kurzvorlage |

## Reihenfolge (alles nacheinander, nichts parallel)

```
K0a ─► Commit ─► K0b (Chat, Messung) ─► Tor ─► K1 ─► K2a ─► K2b ─► K2c ─► K3a ─► K3b ─► K3c ─► [K3d] ─► Commit ─► K5 (Chat, Messung)
    ─► [Rückbau-Lauf ─► Commit] ─► K6a ─► Commit ─► K5b (Chat, Messung) ─► K6b
```
- **Warum nichts parallel:** K1, K2a, K2b, K3a, K3b, K3c, K3d ändern alle `MonitorModel.swift`; K2a, K2c, K3b ändern `NebulaView.swift`; K1–K3d
  ergänzen dieselbe neue Datei `Lightweight.swift` und `LightweightTests.swift`. Alle bauen im selben `.build`; nie zwei `swift build`/`swift test`
  gleichzeitig. K0b, K5 und K5b messen CPU-Zeit: währenddessen läuft **kein** Bau und keine andere Karte (Last verfälscht die Fenster).
- **Tor vor K1:** Das Tor aus K0b (`L3`, `L10`) steht fest, bevor K1 startet. Der Chat passt danach die Aufträge an (Regeln „Vorher (Chat)“ in K1,
  K3a, K6b); K3d entfällt bei `L10: nein`.
- **Zwischenstände:** nach jeder Codex-Karte `swift test` ganz grün. Nach K1 gibt es den Schalter, er bewirkt noch nichts außer dem Speichern
  (die Hint-Zeile nennt schon alle Maßnahmen; Nutzer sieht vor K3c nichts davon – kein Release dazwischen). Nach K2a zeigt eine fehlende
  GPU-Lesung „—“ statt 0 (auch ohne Modus). Nach K2b zeichnen GPU/POWER im Modus Lücken (noch ohne Platzhalter), nach K2c den Platzhalter.
- **Testzahlen** (`Executed … tests, with … tests skipped and 0 failures`; jede neue Snapshot-Methode zählt ohne `HEADROOM_SNAPSHOTS` als
  übersprungen). Basis 907/17 am HEAD `16eb17a`. **Weicht die Zahl vor K0a ab** (z. B. weil die Arbeit „Keep chats expanded“ vorher committet
  wird), verschiebt der Chat alle Zahlen der Tabelle und der Aufträge um dieselbe Differenz.

  | nach | `L3: bauen` | `L3: entfällt` | übersprungen | neu |
  |---|---|---|---|---|
  | K0a | 907 | 907 | 17 | – |
  | K1 | 912 | 912 | 18 | 4 Unit + 1 Snapshot |
  | K2a | 917 | 917 | 18 | 5 |
  | K2b | 922 | 922 | 18 | 5 |
  | K2c | 925 | 925 | 19 | 2 Unit + 1 Snapshot |
  | K3a | 931 | 930 | 19 | 6 (5 ohne L3) |
  | K3b | 937 | 936 | 19 | 6 |
  | K3c | 943 | 942 | 19 | 6 |
  | K3d | 946 | 945 | 19 | 3 |
  | K6a, K6b | wie letzte Code-Karte (nach Rückbau: Zahl der Rückbau-Karte) | | 19 | – |
- **Snapshots (Chat, nach K1 und nach K2c):**
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mlw1 swift test --filter SnapshotTests`
  (Ausgabe nie ins Repo). Nach K2c prüft der Lauf auch die gleiche Höhe aller sechs Reiter in beiden Modi (Test schlägt sonst fehl).
- **Prüfer** (Skill `codex-review`, 14 Karten): K1, K2a, K2b, K3a, K3b, K3c → `zweitblick` auf den Diff; K2c, K6b → Sol `pruefen`; K3d (falls
  gebaut) → `zweitblick`; K6a → Diff-Stichprobe des Chats. Meilenstein-Review nach K5.
- **Rückbau-Lauf:** Nur bei einem **Einzelurteil** `unwirksam` aus K5 (Regeln dort; nie L1/L2, nie aus einem Paketurteil) plant ein neuer
  `kartenplaner`-Lauf die Rückbau-Karte(n) (Code, `Tuning.Light`-Wert, Hint-Satzteil, zugehörige Tests). Paket-Maßnahmen werden nur nach
  ausdrücklicher Nutzerentscheidung zurückgebaut (K5 „Danach“). Danach K6a, K5b, K6b; K6b nennt nur, was ausgeliefert wird.

## Regeln für alle Codex-Karten (aus `docs/PROJECT-STATE.md` §3 und Konzept §3.5; wörtlich in jeden Auftrag übernehmen)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Swift 5.9, macOS 14. Keine neue Abhängigkeit, kein Netzwerk-Code, kein
  `TimelineView`, keine Animation, keine neue Prozessabfrage, kein zusätzlicher Timer (bestehende Timer dürfen mit anderem Intervall neu angelegt werden).
- Menüleisten-Takt bleibt 1 s (`Tuning.tickInterval`, Begründung an `pressureInterval` in `MonitorModel.swift`): nie verlängern.
- Compute-Punkt = max(CPU, GPU) bleibt; die GPU wird auch im Modus jede Sekunde gemessen. `top -l 2` bleibt (nur das Höchstalter ändert sich).
- „Nur Gemessenes aufzeichnen“: nicht Gemessenes ist `nil`, nie 0; ein alter Messwert wird nicht mit neuem Zeitstempel aufgezeichnet. Kurven
  werden bei `nil` unterbrochen, nicht überbrückt.
- Kein Springen: gleiche Fensterhöhe beim Reiterwechsel und beim Umschalten des Modus; Platzhalter haben exakt die Höhe der Kurve (116 pt). Alle sechs
  Reiter bleiben, gleiche Reihenfolge. Kein Hover-Wachsen. Keine neue Farbe: nur `Nebula.mute`/`Nebula.body`/`Nebula.ink` und Bestehendes.
- Nicht committen (macht der Chat). Nur die in der Karte genannten Dateien ändern. Bestehende Tests nicht löschen und nicht ändern, außer wo die Karte es sagt.
- Tests zuerst: die neuen Tests schreiben, rot sehen, dann umsetzen.
- Tests (auch Snapshot-Tests), die `MonitorModel.shared` benutzen, sind `@MainActor`, sichern **alle** verstellten Werte vorher und stellen sie per
  `defer` zurück, das direkt nach dem Sichern bzw. direkt nach `popoverOpened()` steht; dasselbe `defer` ruft `popoverClosed()` (Vorbild für den
  Zugriff: `withView` in `Tests/HeadroomTests/AgentsFeedTests.swift`). So bleibt der Zustand auch bei einem Wurf sauber.
- Testbefehle laufen mit `set -o pipefail`, damit ein Fehler von `swift test` nicht hinter `grep | tail` verschwindet.

## Vertrag (gilt für K1, K2a, K2b, K2c, K3a, K3b, K3c, K3d, K6b; Namen genau so)

**`Sources/Headroom/Bands.swift`, am Ende von `enum Tuning` (nach `forceArmWindow`), neu in K1 – vollständig, auch die Werte späterer Karten:**
```swift
/// M-LW1: Alle Abweichungen des Lightweight-Modus an einer Stelle.
enum Light {
    static let systemStatsMaxAgeOpen: TimeInterval = 60     // L3, sonst 10   – nur bei Tor „L3: bauen“
    static let systemStatsMaxAgeClosed: TimeInterval = 900  // L3, sonst 300  – nur bei Tor „L3: bauen“
    static let temperatureEveryNTicks = 5                   // L5, sonst 1
    static let thermalTraceInterval: TimeInterval = 1       // L4, sonst 0.5
    static let bubbleEveryNTicks = 2                        // L6
    static let agentBackground: TimeInterval = 30           // L7, sonst 15
    static let agentPinned: TimeInterval = 15               // L7, sonst 10
    static let agentForeground: TimeInterval = 5            // L7, sonst 3
    static let wattsDeadband = 2.0                          // L10, sonst 0.75 – nur bei Tor „L10: ja“ (gelesen von K3d)
}
```
K1 legt alle Zeilen an, deren Tor-Bedingung erfüllt ist; K3d ändert `Bands.swift` nicht.

**`Sources/Headroom/Lightweight.swift`, neue Datei, `enum Lightweight` (nur statisch, ohne `@MainActor`); Spalte rechts = Karte, die es anlegt:**
```swift
static let defaultsKey = "lightweightMode"                                         // K1
static func setting(defaults: UserDefaults) -> Bool                                // K1, fehlt der Schlüssel: false
static func save(_ value: Bool, defaults: UserDefaults)                             // K1
static let title = "Lightweight mode"                                               // K1
static let note: String                                                             // K1, Text unten
static let hint: String                                                             // K1, Text unten (K3d ergänzt)
static func timeSpanNote(lightweight: Bool) -> String                               // K1
static func recorded(_ sample: MemorySample, lightweight: Bool) -> MemorySample     // K2b
static func measuresPower(lightweight: Bool, showWatts: Bool, showBattery: Bool,
                          batteryPresent: Bool, showingEnergy: Bool) -> Bool        // K2b
static func showsHistoryChart(metric: Metric, lightweight: Bool) -> Bool            // K2c
static let gpuHistoryOff = "Graphics history is off in Lightweight mode."           // K2c
static let powerHistoryOff = "Power history is off in Lightweight mode."            // K2c
static func systemStatsMaxAge(popoverOpen: Bool, lightweight: Bool) -> TimeInterval // K3a, nur bei „L3: bauen“
static func temperatureEveryNTicks(lightweight: Bool) -> Int                        // K3a
static func recordsTemperature(measuredNow: Bool, traceRunning: Bool) -> Bool       // K3a, = measuredNow || traceRunning
static func thermalTraceInterval(lightweight: Bool) -> TimeInterval                 // K3b
static func thermalCaption(lightweight: Bool) -> String                             // K3b
static func publishesBubble(tick: Int, lightweight: Bool, popoverOpen: Bool) -> Bool // K3c
static func appendsHistory(sinceLast: TimeInterval?, pointInterval: TimeInterval,
                           publish: Bool, lightweightOpen: Bool) -> Bool            // K3c
static func wattsDeadband(lightweight: Bool) -> Double                              // K3d
```
**`Sources/Headroom/SystemSamplers.swift`, `GPUSampler`, neu in K2a:** in `struct Reading` `var utilizationMeasured = false`;
`static func utilization(from statistics: [String: Any]) -> Double?` (Wert unter `"Device Utilization %"` als `Double` oder `Int`, endlich → Wert;
Schlüssel fehlt, anderer Typ, NaN oder unendlich → `nil`). `available` behält seine heutige Bedeutung.

**`Sources/Headroom/AgentSampler.swift`, `enum AgentCadence`, neu in K3a:** `func interval(lightweight: Bool) -> TimeInterval?`
(`off` nil; Modus: `Tuning.Light.agentBackground/agentPinned/agentForeground`; ohne Modus wie heute). Das bestehende `var interval` bleibt und
liefert `interval(lightweight: false)`. `tolerance` bleibt unverändert.

**`Sources/Headroom/NebulaView.swift`, neu in K3b, direkt vor `private struct ThermalTrace`:** `enum ThermalTraceLayout` (intern, statisch):
`static func x(time: Date, first: Date, last: Date, width: CGFloat, window: TimeInterval) -> CGFloat` und
`static func nearestIndex(times: [Date], locationX: CGFloat, width: CGFloat, window: TimeInterval) -> Int?` (Formeln in K3b).

**`MonitorModel`:** neu in K1 `@Published var lightweightMode: Bool` (didSet: `Lightweight.save`, dann `applyLightweight()`), `private func applyLightweight()`.
Test-Hilfen im Block am Dateiende (bei `testSetHeadSources`, je Kommentar `// nur für Tests`): K2b `func testTick() { tickPressure() }` und
`func testPowerSampleCount() -> Int` (liest den privaten Zähler `powerSampleCount`); K3a `func testAgentTimerInterval() -> TimeInterval?`
(`agentTimer?.timeInterval`); K3b `func testThermalTimerInterval() -> TimeInterval?` (`thermalTimer?.timeInterval`); K3c
`func testTick(power: PowerSampler.Reading)` (setzt den privaten `testPowerOverride`, ruft `tickPressure()`, setzt ihn wieder auf `nil`).

**Texte (genau so):**
- `note`: „Stops recording graphics and power over time and measures less often. What is already recorded is kept until it ages out of your time span.“
- `hint`: „Paused: graphics and power history. Slower: system processes in the CPU list (every minute), agent count (every 30 s), menu bar temperature (every 5 s), figures in this window (every 2 s). The temperature view records once a second; while it is open, it and the menu bar temperature update once a second. Power is not measured while the power readout is off and the battery percentage is off or this Mac has no battery, unless the POWER or BATTERY view is open; a Mac that monitors this one then shows no watts for it.“
  Bei Tor `L3: entfällt` ohne den Satzteil „system processes in the CPU list (every minute), “. K3d hängt an: „ The power readout changes only when the reading moves by more than 2 W.“
- `timeSpanNote(lightweight: false)`: „Everything older is deleted, not just hidden. Four hours is a hard limit that no setting can exceed.“ (der heutige Text);
  `true`: derselbe Text + „ Applies to memory, processor and battery.“
- `thermalCaption(false)`: „Recorded twice a second since you opened this view“; `true`: „Recorded once a second since you opened this view“.

**Neue Testdatei** `Tests/HeadroomTests/LightweightTests.swift` (`final class LightweightTests: XCTestCase`, `@testable import Headroom`), angelegt
in K1, ergänzt von K2a–K3d. Vorbild für Tabellentests: `Tests/HeadroomTests/ProcessScanCadenceTests.swift`; für Tests am geteilten Modell:
`withView` in `Tests/HeadroomTests/AgentsFeedTests.swift`.

---

## K0a – Zeichenzähler und Messskript (Sol medium)

- **Ziel:** K0b, K5 und K5b sollen zählen können, wie oft jedes Menüleisten-Item seinen **dargestellten Inhalt** wechselt, und die CPU der
  `top`-Kindprozesse sauber je Messteil erfassen – so, dass ein ausgefallener oder stummer Logstream, eine fremde Instanz, ein abgebrochener
  Versuch oder ein Lauf über eine Grenze das Tor nicht verfälscht. Warum: L3 und L10 hängen am Tor.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl selbst laufen lassen; Diff-Stichprobe: genau fünf `countDraw("`-Aufrufe, `privacy: .public` im Logtext, im
  Punkt-Item nur im Zweig mit Bildwechsel; Skript lesen (Prädikat mit `processIdentifier`, Stream-Probe mit Exit 4, Ruhe ohne `top`-Kind an Anfang
  und Ende mit Exit 5, `versuch`-Spalte, `teile.csv` nur bei vollständigem Teil, `--ohne-zeichen`, `trap`, keine Ausgabe von `args`/`command`).
- **Fertig wenn:** Testbefehl gibt `3723.50`, `7.25` und `Executed 907 tests, with 17 tests skipped and 0 failures` aus, Exitcode 0.

**Auftrag (Kurzvorlage):**

Ziel: Zwei Messhilfen für Meilenstein M-LW1 (Konzept `docs/architektur/lightweight-konzept.md` §4) bauen. (1) In `Sources/Headroom/MenuBarController.swift`: `import os` ergänzen; in der Klasse `private static let drawLog = Logger(subsystem: "com.headroom.app", category: "menubar-draw")` (Vorbild: `logger` in `Sources/Headroom/AgentsFeed.swift`), `private var drawKeys: [String: String] = [:]` und `private func countDraw(_ name: String, _ key: String)`: ist `drawKeys[name] == key`, nichts tun; sonst `drawKeys[name] = key` und `Self.drawLog.debug("draw \(name, privacy: .public)")` (ohne `.public` schwärzt das Log den Namen). Gezählt wird nur ein Wechsel des **dargestellten Inhalts**: in `redraw(steps:)` wird aus `if button.image !== image { button.image = image }` ein Block mit `button.image = image` und `countDraw("dots", "\(ObjectIdentifier(image))")` (das Bild kommt aus einem Cache: gleiche Zellen = gleiches Objekt); direkt nach der Zuweisung von `button.image` in `redrawWatts(_:)` `countDraw("watts", "\(watts)")`, in `redrawTemperature(_:)` `countDraw("temperature", "\(temperature)")`, in `redrawBattery(_:)` `countDraw("battery", "\(battery)")`, in `redrawAI(_:)` `countDraw("ai", AIItemImage.text(working))`. Kommentar Deutsch: „M-LW1-Messung (K0b/K5): zählt Inhaltswechsel je Item; wird in K6a wieder entfernt.“ Sonst nichts an der Datei ändern. (2) Neues Skript `scripts/measure-mlw1.sh <pid> <fenster> <ordner> <label> [--ohne-zeichen]` (Bash, Vorbild `scripts/measure-mn1.sh`: `set -eu`, Argumentprüfung mit Exit 2, Prozessprüfung mit Exit 1, schreibt nur in `<ordner>`). Sonderaufruf `scripts/measure-mlw1.sh --sekunden <cputime>`: gibt die Sekunden mit zwei Nachkommastellen aus und endet mit 0 (Umrechnung `M:SS.ss`, auch Minuten über 59, und `H:MM:SS.ss` in einer eigenen Funktion, die auch die Messung benutzt). Versuch: zu Beginn `versuch="<label>-$(date +%Y%m%d%H%M%S)-$$"`. Ablauf: (a) ohne `--ohne-zeichen`: im Hintergrund `log stream --level debug --style compact --predicate 'processIdentifier == <pid> AND subsystem == "com.headroom.app" AND category == "menubar-draw"'` nach `<ordner>/draw-<versuch>.log` starten, 2 s warten; **Stream-Probe**: so viele `yes >/dev/null` wie `sysctl -n hw.ncpu` für 3 s starten und beenden (die Last ändert den CPU-Punkt der Zielinstanz), dann bis 20 s auf eine Zeile mit `draw dots` in der Logdatei warten; keine → Meldung „Stream empfängt nichts“ auf stderr, Exit 4; danach 30 s Ruhe. (b) **Ruhe ohne Kind:** warten (alle 0,5 s `pgrep -P <pid> -x top`), bis kein `top`-Kind läuft, höchstens 60 s, sonst Exit 5; dann Anfangswerte `ps -o cputime= -p <pid>` und `ps -S -o cputime= -p <pid>`. (c) `<fenster>` Fenster zu je 30 s; je Fenster eine Zeile an `<ordner>/reihe.csv` (Kopf, falls neu: `label,versuch,fenster,zeit,cpu_s,cpu_kinder_s,top_laeufe,draw_dots,draw_watts,draw_temperature,draw_battery,draw_ai`). `cpu_s` = Differenz von `ps -o cputime=` über das Fenster in Sekunden, `cpu_kinder_s` = dasselbe mit `ps -S -o cputime=` (enthält beendete Kinder). `top_laeufe` = Zahl der PIDs aus `pgrep -P <pid> -x top` (alle 0,5 s abgefragt), die **im ganzen Versuch** zum ersten Mal auftauchen (gesehene PIDs in einer Datei unter `<ordner>`; ein `top` über eine Fenstergrenze zählt nur im Fenster seines ersten Auftretens). `draw_*`: je Fenster die neu hinzugekommenen Zeilen je Name; mit `--ohne-zeichen` steht in allen fünf Spalten `-`. Am Ende jedes Fensters prüfen, dass der Stream-Prozess lebt (`kill -0`, nur ohne `--ohne-zeichen`); sonst Meldung auf stderr und Exit 3, ohne die Zeile dieses Fensters zu schreiben (nie null statt Ausfall). Verschwindet `<pid>`: Meldung, Exit 1. (d) Nach dem letzten Fenster wieder „Ruhe ohne Kind“ wie (b) (Exit 5 bei Zeitüberschreitung), dann Endwerte lesen und **erst jetzt** eine Zeile an `<ordner>/teile.csv` (Kopf, falls neu: `label,versuch,fenster,cpu_s_gesamt,cpu_kinder_s_gesamt,top_laeufe_gesamt`): Differenzen Ende − Anfang aus (b)/(d) und Zahl aller im Versuch gesehenen `top`-PIDs. Eine Zeile in `teile.csv` ist das Zeichen „Versuch vollständig“. Footprint: vor dem ersten Fenster und nach jeder vollen Minute (nach jedem 2. Fenster) `footprint <pid>` mit Kopfzeile `# minute <n> <zeit>` roh an `<ordner>/footprint-<versuch>.txt` anhängen (keine Auswertung). `trap` auf `EXIT INT TERM`: Stream-Prozess und `yes`-Prozesse beenden, PID-Datei löschen.
Testbefehl: set -o pipefail; bash -n scripts/measure-mlw1.sh && (scripts/measure-mlw1.sh; test $? -eq 2) && scripts/measure-mlw1.sh --sekunden 1:02:03.50 && scripts/measure-mlw1.sh --sekunden 0:07.25 && swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle: Ausgabe nacheinander `3723.50`, `7.25`, `Executed 907 tests, with 17 tests skipped and 0 failures`; Exitcode 0. `grep -c 'countDraw("' Sources/Headroom/MenuBarController.swift` ergibt 5; `grep -c "privacy: .public" Sources/Headroom/MenuBarController.swift` ist mindestens 1.
Umfang: geändert `Sources/Headroom/MenuBarController.swift` (nur `import os`, `drawLog`, `drawKeys`, `countDraw`, fünf Aufrufe, der Block in `redraw(steps:)`); neu `scripts/measure-mlw1.sh` (ausführbar, `chmod +x`).
Verboten: andere Dateien ändern; `args`/`command` von Prozessen ausgeben; das Skript gegen einen echten Prozess laufen lassen; in `~/Library` schreiben; Netzwerk; commit. Bei Unklarheit nicht raten, melden.
Material: docs/architektur/lightweight-konzept.md (§4), scripts/measure-mn1.sh, Sources/Headroom/MenuBarController.swift (Bereich `private func redraw(steps:)` bis `private func redrawAI`, etwa Z. 410–665), Sources/Headroom/MenuBarImages.swift (Z. 278–300, `AIItemImage.text`), Sources/Headroom/AgentsFeed.swift (Z. 40–60)

---

## K0b – Grundlinie (Messkarte für den Hauptchat)

- **Ziel:** Vorher-Werte nach Konzept §4 an HEAD + K0a, CPU je `top`-Lauf (beantwortet den offenen Punkt aus `messung-ml1.md`), Inhaltswechsel
  je Menüleisten-Item über 10 min; daraus das Tor für L3 und L10.
- **Ausführer:** Hauptchat (Bash am Gerät; Codex-Sandkasten kann die App nicht bedienen). Kein Bau parallel. Dauer ≈ 100 min.
- **Vorgehen:** Release-Bau `./build.sh` aus dem Commit mit K0a, App frisch starten, 60 s warten. Standard-Einstellungen des Nutzers notieren (Watt-,
  Akku-, AI-Item an, Temperatur-Item aus, `showEverything` aus). Blase nur per `osascript … click menu bar item <n> of menu bar 2` öffnen/schließen
  (`messung-mu0.md`), nie per Hand; Unified Log auf Klicks prüfen. Je Zustand `scripts/measure-mlw1.sh <pid> 20 docs/architektur/messung-mlw1 <Z>`
  (20 Fenster = 10 min), dazu `sample <pid> 10` (Anteile wie `messung-mu0.md`). Zustände: Z1–Z8 aus Konzept §4 (Z8 ohne L8-Bezug, nur
  Grundlinie; Z2 mit Temperatur-Item an; Z4 ist der `top`-Fall). Kein Z1b (L2b wird gerechnet, K5). Endet das Skript mit Exit 1, 3, 4 oder 5:
  Zustand einmal wiederholen; scheitert er wieder, ist er eine Messlücke.
- **Auswertung (Pflicht):** nur Versuche mit Zeile in `teile.csv`; je Zustand müssen in `reihe.csv` für diesen Versuch genau die Fenster 1…20 je
  einmal stehen, sonst gilt der Versuch als unvollständig. Zeilen abgebrochener Versuche bleiben in der Datei, werden aber nicht ausgewertet.
- **Ergebnis:** `docs/architektur/messung-mlw1.md`, Teil `## Vorher` (Tabelle je Z: Mittel, Median, Max, Std.-Abw. von `cpu_s`, `cpu_kinder_s` und
  `cpu_kinder_s − cpu_s` je 30 s; Footprint: Mittel und Maximum der aktuellen `phys_footprint`-Stichproben des Zustands, dazu getrennt gekennzeichnet
  der Prozess-Höchstwert `phys_footprint_peak` – „seit App-Start, keinem Zustand zuordenbar“; Inhaltswechsel je Item je 10 min), Rohdaten in
  `docs/architektur/messung-mlw1/`. **CPU je `top`-Lauf** = (`cpu_kinder_s_gesamt` − `cpu_s_gesamt`) / `top_laeufe_gesamt` aus der `teile.csv`-Zeile
  von Z4 (Anfang und Ende ohne laufendes Kind, also nur vollständige Start-/Endpaare). Ist `top_laeufe_gesamt` = 0 oder Z4 auch nach Wiederholung
  unvollständig: `nicht messbar`.
- **Tor (Abschnitt `## Tor` mit genau diesen Zeilen):**
  - `top je Lauf: <x> s CPU` (oder `top je Lauf: nicht messbar`). Ist x < 0,1 s oder nicht messbar: `L3: entfällt`, sonst `L3: bauen`.
  - `L10: ja`, wenn in Z1 das Watt-Item ≥ 50 % aller Inhaltswechsel trägt, sonst `L10: nein` (dann entfällt K3d). Sind in Z1 alle Inhaltswechsel 0
    oder Z1 unvollständig: Z1 einmal wiederholen; wieder so → `L10: nein` und im Bericht als Messlücke nennen. (Zielgröße ist die Zahl sichtbarer
    Inhaltswechsel, keine Zeichenzeit.)
- **Abnahme:** der Chat selbst; die Zahlen gehen in den Bericht an den Nutzer.

---

## K1 – Schalter, Einstellung, Gruppe PERFORMANCE (Sol medium)

- **Ziel:** Ein gespeicherter Schalter „Lightweight mode“ (voreingestellt aus) mit Note und Hint ganz oben in den Einstellungen, dazu die gebündelten
  Werte `Tuning.Light` und der Ort `Lightweight` für alle Regeln. Warum: Alle folgenden Karten hängen an `model.lightweightMode`.
- **Vorher (Chat):** Tor K0b lesen. Bei `L3: entfällt` im Auftrag die beiden `systemStatsMaxAge…`-Zeilen aus `enum Light` streichen und den Hint ohne
  „system processes in the CPU list (every minute), “ vorgeben. Bei `L10: nein` die Zeile `wattsDeadband` aus `enum Light` streichen.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `SettingsView` (Gruppe PERFORMANCE vor HISTORY), `private init()` (Zeile `lightweightMode = …`) und
  `testRenderLightweightSettings` (Sichern + `defer` direkt nach `popoverOpened()`); Snapshot-Lauf, Bilder `settings-lightweight-off.png` und
  `settings-lightweight-on.png` ansehen (an: Hint darunter, Note von „Time span“ ergänzt; aus: wie heute plus Gruppe). Danach `zweitblick`.
- **Fertig wenn:** `Executed 912 tests, with 18 tests skipped and 0 failures` (907 + 4 Unit-Tests + 1 Snapshot-Test); die vier Unit-Tests waren vor
  der Umsetzung rot (Datei/Symbole fehlten).

**Auftrag (Kurzvorlage):**

Ziel: Schalter für den Lightweight-Modus nach Konzept `docs/architektur/lightweight-konzept.md` §3.1, §3.3 und Abschnitt „Vertrag“ der Kartendatei `docs/architektur/lightweight-karten.md` bauen (Namen und Texte genau von dort). Erst Tests, dann Umsetzung. (1) `Bands.swift`: `enum Light` mit den Werten aus dem Vertrag am Ende von `enum Tuning` (gestrichene Zeilen: siehe Auftragsende). (2) Neue Datei `Sources/Headroom/Lightweight.swift` mit `enum Lightweight` und den K1-Teilen des Vertrags: `defaultsKey`, `setting(defaults:)` (Vorbild `MonitorModel.promptOnHoverSetting`; fehlt der Schlüssel: `false`), `save(_:defaults:)`, `title`, `note`, `hint`, `timeSpanNote(lightweight:)`. (3) `MonitorModel.swift`: direkt nach der Eigenschaft `showAIItem` `@Published var lightweightMode: Bool { didSet { Lightweight.save(lightweightMode, defaults: defaults); applyLightweight() } }` mit deutschem Doc-Kommentar (Konzept §3.1, Modus voreingestellt aus, Menüleiste bleibt 1 s); in `private init()` direkt nach der Zeile `showTemperature = …`: `lightweightMode = Lightweight.setting(defaults: defaults)`; im Abschnitt `// MARK: Takt` direkt vor `static func wantsFastProcessScan` `private func applyLightweight()`, die heute nur `updateThermalTrace()` und `updateAgentCadence()` aufruft (Kommentar: K3a/K3b machen beide modusabhängig; `top`-Höchstalter und Verlauf prüfen das Flag beim nächsten Scan/Tick). (4) `SettingsView.swift` im `body`: neue Gruppe direkt vor `group("HISTORY")`: `group("PERFORMANCE") { SettingRow(title: Lightweight.title, note: Lightweight.note) { Switch(isOn: $model.lightweightMode, accent: accent) }; if model.lightweightMode { Hint(Lightweight.hint).padding(.top, 14) } }`; in `group("HISTORY")` die Note von „Time span“ durch `Lightweight.timeSpanNote(lightweight: model.lightweightMode)` ersetzen. (5) `SnapshotTests.swift`: neue Methode `testRenderLightweightSettings` (gleicher Schutz wie `testRenderSurfaces`: dessen `guard`-Zeilen bis `createDirectory` in eine neue `private func snapshotOutput() throws -> String` kopieren und in der neuen Methode nutzen; `testRenderSurfaces` unverändert): `NSApplication.shared`; `let savedMode = model.lightweightMode`, `let savedPage = model.page`; `model.popoverOpened()` und **unmittelbar danach** `defer { model.lightweightMode = savedMode; model.page = savedPage; model.popoverClosed() }`; dann `model.page = .settings`, `model.lightweightMode = false`, `settle(1)`, `render(…, name: "settings-lightweight-off", …)`, `model.lightweightMode = true`, `settle(1)`, `render(PopoverView(model: model), name: "settings-lightweight-on", into: output)`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle: in `Tests/HeadroomTests/LightweightTests.swift` (neu): `testSettingDefaultsToOff` (frische `UserDefaults(suiteName: "LightweightTests-\(UUID().uuidString)")`, `Lightweight.setting` = false; `removePersistentDomain` per `defer`), `testSettingSurvivesRestart` (`save(true)` → `setting` = true; `save(false)` → false; Schlüssel `"lightweightMode"`), `testTimeSpanNote` (false = heutiger Text genau; true = heutiger Text + " Applies to memory, processor and battery."), `testModelStoresSetting` (`@MainActor`, `MonitorModel.shared`: Wert sichern und per `defer` zurückstellen; `lightweightMode = true` → `Lightweight.setting(defaults: .standard)` true; `= false` → false). Ausgabe des Testbefehls: `Executed 912 tests, with 18 tests skipped and 0 failures`.
Umfang: neu `Sources/Headroom/Lightweight.swift`, `Tests/HeadroomTests/LightweightTests.swift`; geändert `Sources/Headroom/Bands.swift` (nur `enum Light`), `Sources/Headroom/MonitorModel.swift` (nur die drei genannten Stellen), `Sources/Headroom/SettingsView.swift` (nur `body`: Gruppe PERFORMANCE, Note von „Time span“), `Tests/HeadroomTests/SnapshotTests.swift` (nur neue Methode und Hilfsfunktion).
Verboten: Takte, Messung oder Aufzeichnung schon modusabhängig machen (K2a–K3d); andere Dateien ändern; bestehende Tests ändern; `Tuning`-Werte außerhalb von `Light` ändern; Animation; commit. Regeln: siehe Abschnitt „Regeln für alle Codex-Karten“ der Kartendatei. Bei Unklarheit nicht raten, melden. [Chat setzt hier ggf. ein: „Gestrichen nach Tor K0b: …“]
Material: docs/architektur/lightweight-karten.md (Abschnitte „Regeln“, „Vertrag“, K1), docs/architektur/lightweight-konzept.md (§3), Sources/Headroom/Bands.swift (Z. 1–50), Sources/Headroom/MonitorModel.swift (Z. 380–420, 505–530, 606–690, 718–750), Sources/Headroom/SettingsView.swift (Z. 1–60, 470–559), Tests/HeadroomTests/SnapshotTests.swift (Z. 1–57, 236–281), Tests/HeadroomTests/ProcessScanCadenceTests.swift, Tests/HeadroomTests/AgentsFeedTests.swift (Z. 85–130)

---

## K2a – Ehrliche GPU-Lesung (Sol medium)

- **Ziel:** Eine GPU-Auslastung, die nicht gemessen wurde (Schlüssel fehlt, Wert ungültig, kein Beschleuniger), wird auch ohne Modus `nil` statt 0 –
  im Verlauf und im Live-Kopf. Warum: „nicht gemessen“ darf nie als 0 erscheinen; Voraussetzung für L1, alte `pressure.json` muss weiter laden.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `GPUSampler.sample()` (nur die Auslastungszeile, `available` unverändert) und `tickPressure`
  (nur `fresh.gpuPercent = …`). Danach `zweitblick`.
- **Fertig wenn:** `Executed 917 tests, with 18 tests skipped and 0 failures`; die fünf neuen Tests waren vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: Ehrliche GPU-Lesung nach Konzept `docs/architektur/lightweight-konzept.md` §3.2 und Vertrag in `docs/architektur/lightweight-karten.md` (Abschnitt `GPUSampler`). Erst Tests, dann Umsetzung. (1) `SystemSamplers.swift`, `GPUSampler`: in `struct Reading` `var utilizationMeasured = false` (Doc Deutsch: true nur, wenn mindestens ein Beschleuniger einen gültigen Wert für die Auslastung lieferte; `available` sagt weiter nur, dass `PerformanceStatistics` lesbar war); neue `static func utilization(from statistics: [String: Any]) -> Double?` (Wert unter `"Device Utilization %"` als `Double` oder `Int`, endlich → Wert; fehlt, anderer Typ, NaN oder unendlich → `nil`); in `sample()` wird die Zeile `reading.utilization = max(reading.utilization, number("Device Utilization %"))` zu `if let value = Self.utilization(from: statistics) { reading.utilization = max(reading.utilization, value); reading.utilizationMeasured = true }`. Alles andere in `sample()` bleibt. (2) `MemorySampler.swift`, `struct MemorySample`: `var gpuPercent: Double?` (ohne `= 0`), im `init(from:)` `gpuPercent = try c.decodeIfPresent(Double.self, forKey: .gpuPercent)` ohne `?? 0`; Kommentar Deutsch: fehlt der Wert, wurde nicht gemessen (Lightweight, keine GPU-Lesung oder alte Datei) – die Kurve bricht dort ab. (3) `MonitorModel.swift`, `tickPressure()`: `fresh.gpuPercent = gpuReading.utilizationMeasured ? gpuReading.utilization : nil`; sonst nichts (`gpu = gpuReading`, `updateSmoothedReadings`, Menüleiste unverändert). (4) `NebulaView.swift`, nur `private struct Header`: `private var liveGPU: Double?` = `index == nil ? (model.gpu.utilizationMeasured ? model.displayGPU : nil) : shown.gpuPercent`; im Zweig `case .gpu, .agents:` die erste Kopfzahl als `value(liveGPU.map { "\(Int($0.rounded()))" } ?? "—", liveGPU == nil ? "" : "%", "GPU", accent)`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`, Proben mit `MemorySample(time:total:appMemory:wired:compressed:cachedFiles:free:fileBacked:swapTotal:swapUsed:swapRate:level:)`, erfundene Werte): `testDecodesSampleWithoutGPU` (Probe mit `gpuPercent = 42` kodieren, per `JSONSerialization` den Schlüssel `gpuPercent` entfernen, dekodieren → `nil`; ohne Entfernen → 42), `testEncodesMissingGPUWithoutKey` (`gpuPercent = nil` kodiert → JSON ohne Schlüssel `gpuPercent`, dekodiert wieder `nil`), `testGPUUtilizationMissingKeyIsNil` (`[:]` und `["Renderer Utilization %": 5.0]` → `nil`), `testGPUUtilizationInvalidIsNil` (`Double.nan`, `Double.infinity`, `"12"` als String → je `nil`), `testGPUUtilizationZeroIsMeasured` (`0.0` → 0, `Int` 0 → 0, `37` als `Int` → 37). Ausgabe: `Executed 917 tests, with 18 tests skipped and 0 failures`.
Umfang: geändert `Sources/Headroom/SystemSamplers.swift` (nur `GPUSampler.Reading`, neue Funktion, die eine Zeile in `sample()`), `Sources/Headroom/MemorySampler.swift` (nur `gpuPercent` und dessen Dekodierung), `Sources/Headroom/MonitorModel.swift` (nur die Zeile `fresh.gpuPercent`), `Sources/Headroom/NebulaView.swift` (nur `liveGPU` und die eine Kopfzahl in `Header`), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: `available` umdeuten; Menüleiste, `Load.gpu`, `DotTooltip` ändern; die GPU-Messung abschalten (L1b entfällt); `chartTop`, `Trace` ändern (sie behandeln `nil` schon); andere Dateien; bestehende Tests ändern; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Bei einem weiteren Übersetzungsfehler durch das optionale `gpuPercent` außerhalb der genannten Stellen (z. B. `NebulaView.swift` `mainValue = { $0.gpuPercent }`): nicht raten, melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K2a), docs/architektur/lightweight-konzept.md (§3.2), Sources/Headroom/SystemSamplers.swift (Z. 120–215), Sources/Headroom/MemorySampler.swift (Z. 20–115), Sources/Headroom/MonitorModel.swift (Z. 751–800), Sources/Headroom/NebulaView.swift (Z. 362–560, 685–700), Tests/HeadroomTests/LightweightTests.swift

---

## K2b – Verlauf ohne GPU und Watt, Leistung ruht (L1, L2, L2b) (Sol medium)

- **Ziel:** Im Modus tragen neue Verlaufspunkte für GPU, Watt und DC In `nil`; die Leistung wird nicht gemessen, wenn niemand sie braucht – und
  „braucht“ heißt sichtbarer Energiereiter, nicht bloß ausgewählter. Warum: Kern des Nutzerwunsches; ein Zähler belegt, dass der SMC-Aufruf wirklich
  unterbleibt (Grundlage des L2b-Urteils in K5).
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe in `tickPressure` (`showingEnergy` mit `page == .main`; Zähler direkt vor `powerSampler.sample`;
  `history.append(Lightweight.recorded(…))`; `sample = fresh` trägt weiter die GPU). Danach `zweitblick`.
- **Fertig wenn:** `Executed 922 tests, with 18 tests skipped and 0 failures`; die fünf neuen Tests waren vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: L1, L2 und L2b nach Konzept `docs/architektur/lightweight-konzept.md` §2.2 und §3.2 sowie Vertrag in `docs/architektur/lightweight-karten.md` bauen. Erst Tests, dann Umsetzung. (1) `Lightweight.swift`: `recorded(_:lightweight:)` – bei `true` eine Kopie mit `gpuPercent`, `watts`, `dcInWatts` = nil, alle anderen Felder unverändert; bei `false` unverändert. `measuresPower(lightweight:showWatts:showBattery:batteryPresent:showingEnergy:)` = `!lightweight || showingEnergy || showWatts || (showBattery && batteryPresent)`; Doc-Kommentar Deutsch: ein beobachtender Fern-Mac ist kein Abnehmer (bekannte Einschränkung, steht im Hint). (2) `MonitorModel.swift`, `tickPressure()`: `let showingEnergy = isPopoverOpen && page == .main && (metric == .energy || metric == .battery)` (Kommentar Deutsch: nur der **sichtbare** Energiereiter zählt; Einstellungen und Hilfe zeigen ihn nicht – gilt auch ohne Modus für die Detailwerte). Neue private Variable `private var powerSampleCount = 0`. Die Zeile `power = powerSampler.sample(detailed: showingEnergy)` wird zu: wenn `Lightweight.measuresPower(lightweight: lightweightMode, showWatts: showWatts, showBattery: showBattery, batteryPresent: battery.available, showingEnergy: showingEnergy)`, dann `powerSampleCount += 1` und `power = powerSampler.sample(detailed: showingEnergy)`, sonst `power = PowerSampler.Reading()` (Kommentar: L2b, kein SMC-Zugriff ohne Abnehmer). `history.append(fresh)` wird `history.append(Lightweight.recorded(fresh, lightweight: lightweightMode))`. `sample = fresh` bleibt (Live-Werte). Im Block der Test-Hilfen am Dateiende (bei `testSetHeadSources`), je mit `// nur für Tests`: `func testTick() { tickPressure() }` und `func testPowerSampleCount() -> Int { powerSampleCount }`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`): `testRecordedDropsGPUAndPowerInLightweight` (`cpuPercent 30, gpuPercent 40, watts 12, dcInWatts 20, batteryPercent 80, cpuTemperature 50` → bei `true` GPU/Watt/DC In nil, CPU 30, Akku 80, Temperatur 50 unverändert), `testRecordedKeepsAllWithoutLightweight` (bei `false` alle sechs Werte unverändert), `testMeasuresPowerTable` (ohne Modus immer true; Modus + alles aus + nicht sichtbar → false; je einzeln true bei `showWatts`, bei `showBattery && batteryPresent`, bei `showingEnergy`; `showBattery` ohne Akku → false), `testPowerSamplerCallsUnderRest` (`@MainActor`, `MonitorModel.shared`; `showWatts`, `showBattery`, `lightweightMode`, `metric`, `page` sichern, `defer` zurück samt `popoverClosed()` falls geöffnet; Blase zu, `showWatts = false`, `showBattery = false`, `metric = .ram`, `lightweightMode = true`; `let before = model.testPowerSampleCount()`, dreimal `model.testTick()` → Zähler unverändert und `model.power.systemTotal == nil`; dann `popoverOpened()`, `page = .main`, `metric = .energy`, einmal `testTick()` → Zähler genau `+1`), `testPowerRestsOnSettingsPage` (gleiche Sicherung; Modus an, beide Items aus, `popoverOpened()`, `metric = .energy`, `page = .settings`, einmal `testTick()` → Zähler unverändert; `page = .main`, einmal `testTick()` → `+1`). Ausgabe: `Executed 922 tests, with 18 tests skipped and 0 failures`.
Umfang: geändert `Sources/Headroom/Lightweight.swift`, `Sources/Headroom/MonitorModel.swift` (nur `tickPressure()`, `powerSampleCount`, die zwei Test-Hilfen), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: Platzhalter, Skala oder `EnergyPanel` ändern (K2c); `PowerSampler` ändern; die GPU-Messung im Modus abschalten; `QueryState`, `RemoteMonitor` ändern; andere Dateien; bestehende Tests ändern; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Ändert sich durch `page == .main` ein bestehender Test: nicht anpassen, melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K2b), docs/architektur/lightweight-konzept.md (§2.2, §3.2), Sources/Headroom/Lightweight.swift, Sources/Headroom/MonitorModel.swift (Z. 195–230, 751–842, 1970–2028), Sources/Headroom/PowerSampler.swift (Z. 15–60), Sources/Headroom/PopoverView.swift (Z. 1–30), Tests/HeadroomTests/AgentsFeedTests.swift (Z. 85–130), Tests/HeadroomTests/LightweightTests.swift

---

## K2c – Platzhalter in GPU und POWER (Sol medium)

- **Ziel:** Im Modus zeigen GPU- und POWER-Reiter statt der Kurve einen ruhigen Platzhalter gleicher Höhe; POWER ohne Skalenmarke und ohne
  „Average system total“. Warum: Konzept §3.4, kein Springen – belegt für alle sechs Reiter in beiden Modi.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; danach Snapshot-Lauf (Befehl oben) muss grün sein (Höhenvergleich), Bilder `lightweight-on-gpu.png`,
  `lightweight-on-energy.png` gegen `-off-` ansehen; Diff-Stichprobe Sichern + `defer` in `testRenderLightweightCharts`. Danach Sol `pruefen`.
- **Fertig wenn:** `Executed 925 tests, with 19 tests skipped and 0 failures` (922 + 2 Unit-Tests + 1 Snapshot-Test); `testShowsHistoryChartTable` war vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: Anzeige im Lightweight-Modus nach Konzept `docs/architektur/lightweight-konzept.md` §3.4 (GPU, POWER) und Vertrag in `docs/architektur/lightweight-karten.md`. Erst Tests, dann Umsetzung. Aussehen, fest: (1) Neue `private struct ChartPlaceholder: View { let text: String }` in `NebulaView.swift` direkt vor `private struct ThermalTrace`: `ZStack` aus einem `Canvas(opaque: false)` mit genau den drei Gitterlinien wie am Anfang von `Trace` (y-Anteile 0, 0,5, 1; Weiß mit Deckkraft 0,05 bzw. 0,10 bei 1; Linienbreite 0,5) und mittig `Text(text).font(.system(size: 11)).foregroundStyle(Nebula.mute)`; keine Geste, kein Hover, keine Markierung. (2) In `Header.body` in der `Group` vor dem `Trace`-Zweig: wenn `!Lightweight.showsHistoryChart(metric: model.metric, lightweight: model.lightweightMode)`, dann `ChartPlaceholder(text: model.metric == .gpu ? Lightweight.gpuHistoryOff : Lightweight.powerHistoryOff)`; die `Group` behält `.frame(height: 116)`. Im `.overlay` die Skalenmarke „… W“ nur, wenn `!model.lightweightMode`. (3) `EnergyPanel.body`: die Zeile `watts("Average system total", averageWatts)` nur, wenn `!model.lightweightMode`. Steht die Region darunter nicht in einem Rahmen fester Höhe (Snapshot-Höhen ungleich): nicht selbst umbauen, melden. (4) `Lightweight.swift`: `showsHistoryChart(metric:lightweight:)` = false genau für `.gpu` und `.energy` bei `lightweight == true`, sonst true; `gpuHistoryOff`, `powerHistoryOff`. (5) `SnapshotTests.swift`: `render(…)` bekommt `@discardableResult` und gibt `host.bounds.size` zurück (`throws -> CGSize`); neue Methode `testRenderLightweightCharts` (Schutz über `snapshotOutput()` aus K1): `let savedMode = model.lightweightMode`, `let savedMetric = model.metric`, `let savedExpanded = model.programsExpanded`; `model.popoverOpened()` und **unmittelbar danach** `defer { model.lightweightMode = savedMode; model.metric = savedMetric; model.programsExpanded = savedExpanded; model.popoverClosed() }`; dann `model.programsExpanded = true`, `settle(4)`; `var heights: [String: CGFloat] = [:]`; für `lightweight` in `[false, true]` und darin für `metric` in `[Metric.ram, .cpu, .gpu, .energy, .battery, .thermal]` (Typ ausgeschrieben, sonst übersetzt es nicht): `model.lightweightMode = lightweight`, `model.metric = metric`, `settle(metric == .thermal ? 6 : 2)`, `let size = try render(PopoverView(model: model), name: "lightweight-\(lightweight ? "on" : "off")-\(metric.rawValue)", into: output)`, `heights["\(lightweight)-\(metric.rawValue)"] = size.height`; danach `XCTAssertEqual(Set(heights.values).count, 1, "\(heights)")`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle: `LightweightTests.testShowsHistoryChartTable` (für alle `Metric.allCases`: ohne Modus true; mit Modus false genau bei `.gpu`, `.energy`), `LightweightTests.testPlaceholderTexts` (beide Texte genau wie im Vertrag). Ausgabe: `Executed 925 tests, with 19 tests skipped and 0 failures`.
Umfang: geändert `Sources/Headroom/NebulaView.swift` (nur `Header.body`, neue `ChartPlaceholder`, `EnergyPanel.body`), `Sources/Headroom/Lightweight.swift`, `Tests/HeadroomTests/LightweightTests.swift`, `Tests/HeadroomTests/SnapshotTests.swift` (nur `render`-Rückgabe und neue Methode).
Verboten: Reiter ausblenden oder umsortieren; `Trace`, `ThermalTrace`, `GPUPanel` ändern; Höhen, Schriftgrößen oder Farben außer den genannten; Animation; andere Dateien; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Weichen die Höhen schon ohne Modus zwischen Reitern ab (bestehender Fehler, nicht K2c): nicht umbauen, melden. Bei Unklarheit nicht raten, melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K2c), docs/architektur/lightweight-konzept.md (§3.4), Sources/Headroom/NebulaView.swift (Z. 362–480, 625–660, 834–860, 1674–1740), Sources/Headroom/Lightweight.swift, Tests/HeadroomTests/SnapshotTests.swift (Z. 1–57, 236–281 und die Methode aus K1), Tests/HeadroomTests/LightweightTests.swift

---

## K3a – Takte im Modus: L3, L5, L7 (Sol medium)

- **Ziel:** Im Modus `top` seltener (60 s / 900 s), Temperatur-Item alle 5 Ticks, Agenten-Takt 30/15/5 s; Umschalten wirkt sofort. Der Verlauf
  nimmt eine Temperatur nur auf, wenn sie in diesem Tick gemessen wurde oder die TEMP-Spur läuft. Warum: CPU-Hebel (Konzept §2.1); kein alter
  Messwert mit neuem Zeitstempel.
- **Vorher (Chat):** Tor K0b lesen. Bei `L3: entfällt` im Auftrag streichen: `systemStatsMaxAge` in (1), die `refreshProcesses`-Änderung in (3),
  Testfall `testSystemStatsMaxAgeTable`; erwartete Testzahl 930 statt 931, „sechs neue Tests“ → „fünf“. (Hint und `Tuning.Light` sind dann schon in K1 ohne L3.)
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `refreshProcesses` (Höchstalter aus `Lightweight`, gilt auch für den geschlossenen Fall mit
  `showEverything`), `tickPressure` (`temperatureMeasuredNow`, `recordsTemperature`) und `updateAgentCadence` (Neuanlage auch bei gleichem Modus,
  wenn sich das Flag ändert). Danach `zweitblick`.
- **Fertig wenn:** `Executed 931 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 930); die neuen Tests waren vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: Takte im Lightweight-Modus nach Konzept `docs/architektur/lightweight-konzept.md` §2.2 (L3, L5, L7) und §3.1 sowie Vertrag in `docs/architektur/lightweight-karten.md`. Erst Tests, dann Umsetzung. (1) `Lightweight.swift`: `systemStatsMaxAge(popoverOpen:lightweight:)` (offen/zu × Modus → `Tuning.Light.systemStatsMaxAgeOpen/Closed` bzw. `Tuning.systemStatsMaxAgeOpen/Closed`), `temperatureEveryNTicks(lightweight:)`, `recordsTemperature(measuredNow:traceRunning:)` = `measuredNow || traceRunning` (Doc Deutsch: der Verlauf übernimmt nur eine in diesem Tick gemessene Temperatur; läuft die TEMP-Spur, ist ihr Wert höchstens ein Spurintervall alt). (2) `AgentSampler.swift`, `enum AgentCadence`: `func interval(lightweight: Bool) -> TimeInterval?` wie im Vertrag; `var interval` gibt `interval(lightweight: false)` zurück. (3) `MonitorModel.swift`: in `refreshProcesses()` `systemStatsMaxAge: Lightweight.systemStatsMaxAge(popoverOpen: isPopoverOpen, lightweight: lightweightMode)`. In `tickPressure()`: die Zeile `let measuresTemperature = …` entfällt; davor `var temperatureMeasuredNow = false`; die Bedingung der knappen Messung nimmt `Lightweight.temperatureEveryNTicks(lightweight: lightweightMode)` statt `Tuning.temperatureEveryNTicks`, im Zweig zusätzlich `temperatureMeasuredNow = true`; danach `let recordTemperature = Lightweight.recordsTemperature(measuredNow: temperatureMeasuredNow, traceRunning: thermalTimer != nil)` und `fresh.cpuTemperature = recordTemperature ? thermalReading.cpuMax : nil`, ebenso `gpuTemperature` (ohne Modus misst jeder Tick bei eingeschaltetem Item: Verhalten wie heute). In `updateAgentCadence()`: neue `private var agentCadenceLightweight = false`; die Wache `guard mode != agentCadence` wird `guard mode != agentCadence || lightweightMode != agentCadenceLightweight`, danach `agentCadenceLightweight = lightweightMode`; Intervall aus `mode.interval(lightweight: lightweightMode)`. Bei reinem Flagwechsel kein Sofortlauf (`if previous == .off { tickAgents() }` bleibt). Test-Hilfe im Block am Dateiende: `// nur für Tests` `func testAgentTimerInterval() -> TimeInterval? { agentTimer?.timeInterval }`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`): `testSystemStatsMaxAgeTable` ((offen, aus) 10, (zu, aus) 300, (offen, an) 60, (zu, an) 900), `testTemperatureTicks` (aus 1, an 5), `testAgentCadenceLightweight` (an: background 30, pinned 15, foreground 5, off nil; aus: 15, 10, 3, nil; `AgentCadence.background.interval == 15`), `testAgentTimerFollowsLightweight` (`@MainActor`, `MonitorModel.shared`; `showAIItem`, `lightweightMode` sichern, `defer` zurück; Blase zu, `showAIItem = true`, `lightweightMode = false` → `testAgentTimerInterval() == 15`; `lightweightMode = true` → `30`), `testRecordsTemperatureTable` ((false, false) false, (true, false) true, (false, true) true, (true, true) true), `testHistoryTemperatureOnlyOnMeasuringTick` (`@MainActor`; `showTemperature`, `lightweightMode`, `metric` sichern, `defer` zurück; Blase zu, `showTemperature = true`, `lightweightMode = true`; ein `testTick()` zum Einschwingen; dann fünfmal `testTick()` und je `model.sample.cpuTemperature != nil` sammeln → höchstens 1 × true; ist `model.thermalReading.available`, genau 1 × true – die Zwischen-Ticks tragen `nil`). Bestehende `BoardCadenceTests` bleiben unverändert grün. Ausgabe: `Executed 931 tests, with 19 tests skipped and 0 failures`.
Umfang: geändert `Sources/Headroom/Lightweight.swift`, `Sources/Headroom/AgentSampler.swift` (nur `AgentCadence`), `Sources/Headroom/MonitorModel.swift` (nur `refreshProcesses`, `tickPressure` Temperaturteil, `updateAgentCadence`, eine neue private Variable, eine Test-Hilfe), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: `Tuning.tickInterval`, Prozess-Scan-Takt (`foregroundScanInterval`, `backgroundScanInterval`), `RemoteMonitor`, `tolerance` ändern; `top`-Aufruf selbst ändern; TEMP-Spur und `NebulaView.swift` ändern (K3b); neue Timer; andere Dateien; bestehende Tests ändern; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Ist `agentTimer` im Testprozess `nil`, obwohl `showAIItem` an ist: nicht raten, melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K3a), docs/architektur/lightweight-konzept.md (§2.2, §3.1), Sources/Headroom/Lightweight.swift, Sources/Headroom/AgentSampler.swift (Z. 1–75), Sources/Headroom/MonitorModel.swift (Z. 535–545, 751–800, 1020–1035, 1276–1312, 1970–2028), Tests/HeadroomTests/BoardCadenceTests.swift (Z. 1–30), Tests/HeadroomTests/AgentsFeedTests.swift (Z. 85–130), Tests/HeadroomTests/LightweightTests.swift

---

## K3b – TEMP-Spur im Modus 1 s, Punkte bleiben (L4) (Sol medium)

- **Ziel:** Im Modus zeichnet die TEMP-Spur jede Sekunde statt jede halbe. Beim Umschalten wird nur der Timer mit dem neuen Intervall neu angelegt;
  die Punkte bleiben (Konzept §3.1). Lage und Hover richten sich nach `ThermalPoint.time`, damit gemischte Abstände richtig stehen. Warum: L4 und
  Konzepttreue; die frühere Vorgabe „Spur beginnt beim Umschalten leer“ ist aufgehoben.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `updateThermalTrace` (Umschalten: kein `removeAll`, kein `frequencySampler.reset()`, kein
  Sofort-`tickThermal()`) und `ThermalTrace` (alle Lagen über `ThermalTraceLayout.x`, Hover über `nearestIndex`, keine `capacity`/`step` mehr).
  Danach `zweitblick`.
- **Fertig wenn:** `Executed 937 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 936); die sechs neuen Tests waren vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: L4 nach Konzept `docs/architektur/lightweight-konzept.md` §2.2 und §3.1 („Timer mit neuem Intervall neu anlegen, Punkte bleiben“) sowie Vertrag in `docs/architektur/lightweight-karten.md`. Erst Tests, dann Umsetzung. (1) `Lightweight.swift`: `thermalTraceInterval(lightweight:)` (`Tuning.Light.thermalTraceInterval` bzw. `Tuning.thermalTraceInterval`), `thermalCaption(lightweight:)` (Texte aus dem Vertrag). (2) `MonitorModel.swift`, `updateThermalTrace()`: neue `private var thermalTimerInterval: TimeInterval = 0`. Beim normalen Start (Spur gewollt, kein Timer) wie heute (`thermalTrace.removeAll()`, `frequencySampler.reset()`, Timer, `tickThermal()`), aber mit dem Intervall `Lightweight.thermalTraceInterval(lightweight: lightweightMode)`, das in `thermalTimerInterval` gemerkt wird. Neu: ist die Spur gewollt, läuft der Timer und weicht das gewünschte Intervall von `thermalTimerInterval` ab, dann nur den Timer invalidieren und mit dem neuen Intervall im `.common`-Modus neu anlegen, `thermalTimerInterval` setzen – Punkte, Frequenz-Sampler und Zeitpunkt des nächsten Punkts bleiben (kein Sofort-`tickThermal()`). Kommentar Deutsch: Konzept §3.1, die Punkte tragen ihre Zeit; die Zeichnung legt sie nach `ThermalPoint.time`. Die Wache am Anfang muss den Intervallwechsel durchlassen. Test-Hilfe im Block am Dateiende: `// nur für Tests` `func testThermalTimerInterval() -> TimeInterval? { thermalTimer?.timeInterval }`. (3) `NebulaView.swift`: neues `enum ThermalTraceLayout` direkt vor `private struct ThermalTrace`: `x(time:first:last:width:window:)` = mit `shown = min(last − first, window)`: ist `shown <= 0`, dann `width`; sonst `width − CGFloat(last − time) / CGFloat(shown) × width`. `nearestIndex(times:locationX:width:window:)`: leer → nil; sonst `shown` wie oben, Zielzeit = `last − (width − locationX) / width × shown` (bei `shown <= 0` = `last`), Rückgabe der Index mit der kleinsten Zeitdifferenz (bei Gleichstand der größere Index). Kommentar Deutsch: solange die Spur sich füllt, reicht sie über die ganze Breite (wie bisher); bei gleichmäßigem Abstand ergibt das dieselben Lagen wie die alte Indexrechnung. In `ThermalTrace.body`: `capacity` und `step` entfallen; die lokale `func x(_ index: Int)` liefert `ThermalTraceLayout.x(time: points[index].time, first: points.first!.time, last: points.last!.time, width: size.width, window: Tuning.thermalTraceWindow)` (nur nach der Wache `points.count >= 2`); im `onContinuousHover` `hoverIndex = ThermalTraceLayout.nearestIndex(times: points.map(\.time), locationX: location.x, width: geometry.size.width, window: Tuning.thermalTraceWindow)`. In `ProgramList`, Eigenschaft `hint`, Fall `.thermal`: `Lightweight.thermalCaption(lightweight: model.lightweightMode)`.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`): `testThermalTraceInterval` (aus 0.5, an 1), `testThermalCaption` (beide Texte genau wie im Vertrag), `testThermalTraceLayoutUniformSpacing` (Zeiten t0, t0+0.5, t0+1.0, Breite 100, Fenster 180 → x 0, 50, 100), `testThermalTraceLayoutMixedSpacing` (Zeiten t0, +0.5, +1.0, +2.0, +3.0, Breite 300 → x 0, 50, 100, 200, 300; mit `first` 200 s vor `last` und Fenster 180 liegt ein Punkt 90 s vor `last` bei x 150), `testThermalTraceHoverNearestByTime` (Zeiten wie Mixed, Breite 300: x 160 → Index 3, x 40 → Index 1, x 300 → 4, leere Liste → nil), `testThermalTraceKeepsPointsOnModeSwitch` (`@MainActor`, `MonitorModel.shared`: `metric`, `lightweightMode` sichern; `lightweightMode = false`, `metric = .thermal`, `popoverOpened()`, direkt danach `defer` mit Rückstellung und `popoverClosed()`; `RunLoop.main.run(until: Date().addingTimeInterval(1.3))` → `n = thermalTrace.count` > 1, `firstTime = thermalTrace.first!.time`; `lightweightMode = true` → `thermalTrace.count == n`, `thermalTrace.first!.time == firstTime`, `testThermalTimerInterval() == 1`; `RunLoop.main.run(until: Date().addingTimeInterval(1.2))` → `thermalTrace.count > n`). Ausgabe: `Executed 937 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 936).
Umfang: geändert `Sources/Headroom/Lightweight.swift`, `Sources/Headroom/MonitorModel.swift` (nur `updateThermalTrace`, eine neue private Variable, eine Test-Hilfe), `Sources/Headroom/NebulaView.swift` (nur neues `ThermalTraceLayout`, in `ThermalTrace.body` `capacity`/`step`/`x`/Hover, `ProgramList.hint`), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: Zeichnung der Spur sonst ändern (Farben, Bänder, Marken, Beschriftung); `Tuning.thermalTraceWindow`, `Tuning.thermalTraceInterval` ändern; `tickThermal` ändern; `Header` ändern; neue Timer; andere Dateien; bestehende Tests ändern; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Füllt sich `thermalTrace` im Test nicht (Timer läuft im Testprozess nicht an) oder nutzt `ThermalTrace` `step` an einer weiteren Stelle: nicht raten, melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K3b), docs/architektur/lightweight-konzept.md (§2.2, §3.1), Sources/Headroom/Lightweight.swift, Sources/Headroom/MonitorModel.swift (Z. 50–66, 843–895, 1970–2028), Sources/Headroom/NebulaView.swift (Z. 834–1030, 1144–1232), Sources/Headroom/Bands.swift (Z. 30–40), Tests/HeadroomTests/AgentsFeedTests.swift (Z. 85–130), Tests/HeadroomTests/LightweightTests.swift

---

## K3c – Blase im 2-s-Takt, Menüleiste jede Sekunde (L6) (Sol medium)

- **Ziel:** Im Modus und bei offener Blase veröffentlicht `tickPressure` nur jeden zweiten Tick – das umfasst die Blasen-Größen, den Verlaufspunkt,
  die knappe Temperaturlesung und den Akkuwert; die Menüleiste rechnet weiter jeden Tick aus frischen privaten Werten. Warum: Neuzeichnen der
  offenen Blase ist der größte Posten bei offenem Fenster (Konzept §2.2 L6); ein `@Published`-Schreibzugriff auf einem ausgelassenen Tick hebt die
  Ersparnis auf.
- **Akku (Hauptchat-Entscheidung):** Frische Akkuwerte (`latestBattery`) gehen jeden Tick privat in Verlauf und Menüleiste; veröffentlicht wird
  `battery` im Tick nur auf Veröffentlichungs-Ticks. Systemmeldungen des Akkus (`batterySampler.start`-Rückruf) veröffentlichen wie heute sofort.
- **Ausnahme TEMP:** `tickThermal` bleibt unverändert (veröffentlicht im eigenen Takt); siehe „Ausgewiesene Ausnahme“ oben.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `tickPressure`: `updateMenuBar`, `updateWatts`, `updateBatteryReadout`, `queryState.update`,
  `notifier.evaluate` laufen weiter jeden Tick und lesen nur private Werte; alle veröffentlichten Zuweisungen stehen im `publish`-Zweig,
  `history.append` hängt an `Lightweight.appendsHistory`. Danach `zweitblick`.
- **Fertig wenn:** `Executed 943 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 942); die sechs neuen Tests waren vorher rot.

**Auftrag (Kurzvorlage):**

Ziel: L6 nach Konzept `docs/architektur/lightweight-konzept.md` §2.2 („Blase im 2-s-Takt“) und Vertrag in `docs/architektur/lightweight-karten.md`. Erst Tests, dann Umsetzung. (1) `Lightweight.publishesBubble(tick:lightweight:popoverOpen:)` = `!lightweight || !popoverOpen || tick % Tuning.Light.bubbleEveryNTicks == 0`. `Lightweight.appendsHistory(sinceLast:pointInterval:publish:lightweightOpen:)`: ohne `lightweightOpen` wie heute `sinceLast.map { $0 >= pointInterval } ?? true`; mit `lightweightOpen` `publish && (sinceLast.map { $0 >= pointInterval - Tuning.tickInterval / 2 } ?? true)`. Kommentar Deutsch: im Modus bei offener Blase hängt nur ein Veröffentlichungs-Tick einen Punkt an; die halbe Sekunde Spiel verhindert, dass ein Punkt wegen Timer-Jitter einen ganzen 2-s-Schritt zu spät kommt. (2) `MonitorModel.swift`: `tickCount += 1` an den Anfang von `tickPressure()` ziehen (nur verschieben); danach `let publish = Lightweight.publishesBubble(tick: tickCount, lightweight: lightweightMode, popoverOpen: isPopoverOpen)` und `let lightweightOpen = lightweightMode && isPopoverOpen`. Neue private, nicht veröffentlichte Werte: `latestPower = PowerSampler.Reading()`, `latestBattery = BatterySampler.Reading()`, `latestGPUAvailable = false`, `smoothedCPU = 0.0`, `smoothedGPU = 0.0`, `temperatureDue = false`, `testPowerOverride: PowerSampler.Reading? = nil`. Jeden Tick: Messung in lokale/private Werte (`thermalNow` statt direkt `thermal`; Leistung: im bestehenden Messzweig aus K2b `powerSampleCount += 1` und `latestPower = testPowerOverride ?? powerSampler.sample(detailed: showingEnergy)`, sonst `latestPower = PowerSampler.Reading()`; `latestGPUAvailable = gpuReading.available`; `fresh.thermal = thermalNow`, `fresh.watts/dcInWatts` aus `latestPower`). Akku: `if showingEnergy { batterySampler.refresh(); latestBattery = batterySampler.reading }`; `fresh.batteryPercent = latestBattery.charge`; im `batterySampler.start`-Rückruf und an der Stelle `battery = batterySampler.reading` nach dem Start (beide außerhalb von `tickPressure`) zusätzlich `latestBattery = …` vor `battery = …` (dort bleibt die Veröffentlichung sofort); `measuresPower(… batteryPresent: latestBattery.available …)`. Temperatur: `if tickCount % Lightweight.temperatureEveryNTicks(lightweight: lightweightMode) == 0 { temperatureDue = true }`; die Bedingung der knappen Messung wird `thermalTimer == nil, showTemperature, publish, temperatureDue || !thermalReading.available`, im Zweig zuerst `temperatureDue = false`, `temperatureMeasuredNow = true` bleibt (ohne Modus ist `publish` immer wahr: gleiches Verhalten wie heute). Verlauf: `if cpuReading.measured, Lightweight.appendsHistory(sinceLast: history.last.map { fresh.time.timeIntervalSince($0.time) }, pointInterval: historyPointInterval, publish: publish, lightweightOpen: lightweightOpen) { … }` (Inhalt unverändert). `updateSmoothedReadings` schreibt `smoothedCPU/GPU` immer und `displayCPU/GPU` nur über einen neuen Parameter `publish: Bool`. Nur wenn `publish`: `sample = fresh`, `cpu = cpuReading`, `gpu = gpuReading`, `thermal = thermalNow`, `power = latestPower`, und bei `showingEnergy` `battery = latestBattery`. `updateMenuBar` liest `smoothedCPU/GPU` und `latestGPUAvailable` statt `displayCPU/GPU` und `self.gpu.available`; `updateWatts` liest `latestPower` statt `power`; `updateBatteryReadout` liest `latestBattery` und `latestPower` statt `battery` und `power`. `queryState.update`, `notifier.evaluate`, `updateMenuBar`, `updateWatts`, `updateBatteryReadout` laufen jeden Tick wie heute. Kommentar Deutsch an `publish`: Menüleiste bleibt 1 s (Owner-Entscheidung), nur die offene Blase wird im Modus alle 2 s neu gerechnet; die TEMP-Spur hat ihren eigenen Takt (ausgewiesene Ausnahme). Test-Hilfe im Block am Dateiende: `// nur für Tests` `func testTick(power: PowerSampler.Reading) { testPowerOverride = power; tickPressure(); testPowerOverride = nil }`. Die Stelle für den Agenten-Kopf (`displayCPU`, `displayGPU` in der Berechnung mit `computePercent`) und `testSetHeadSources` bleiben unverändert.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`): `testPublishesBubbleEverySecondTickInLightweight` (Modus an, Blase offen: Ticks 1…6 → false, true, false, true, false, true), `testPublishesBubbleAlwaysOtherwise` (Modus aus offen, Modus an zu, Modus aus zu: Ticks 1…6 alle true), `testAppendsHistoryTable` (Abstand 2: ohne `lightweightOpen` nil → true, 1.9 → false, 2.0 → true, je mit `publish` true und false gleich; mit `lightweightOpen`: `publish` false und 5.0 → false, `publish` true und nil → true, 1.6 → true, 1.4 → false), `testOpenBubblePublishesEverySecondTick` (`@MainActor`, `MonitorModel.shared`: `lightweightMode`, `metric`, `page`, `showTemperature` sichern; `metric = .ram`, `showTemperature = false`, `lightweightMode = true`, `popoverOpened()` mit `defer` direkt danach; `var fired = 0`, `let sub = model.objectWillChange.sink { _ in fired += 1 }`; sechsmal `fired = 0; model.testTick(); ergebnis.append(fired > 0)` ohne RunLoop dazwischen → genau 3 × true, abwechselnd; dann `lightweightMode = false` und sechsmal dasselbe → 6 × true; `sub.cancel()`), `testEnergyViewPublishesEverySecondTick` (wie zuvor, aber `page = .main`, `metric = .energy`: im Modus genau 3 × true, abwechselnd – der Akkuwert veröffentlicht nicht auf ausgelassenen Ticks), `testSkippedTickMenuBarFreshBubbleKept` (`@MainActor`; `lightweightMode`, `metric`, `showWatts` sichern; `showWatts = true`, `metric = .ram`, `lightweightMode = true`, `popoverOpened()` mit `defer`; mit `objectWillChange`-Zähler höchstens zwei `testTick(power:)` mit `systemTotal 10, dcIn 10, available true`, bis ein Tick veröffentlicht hat; dann ein `testTick(power:)` mit `systemTotal 20, dcIn 20` → auf diesem ausgelassenen Tick feuert `objectWillChange` nicht, `model.menuBar.watts?.systemTotal == 20` (frischer Menüleistenwert), `model.power.systemTotal == 10` und `model.sample.watts == 10` (beibehaltener Blasenwert)). Bestehende `LoadDotTests`, `HistorySamplerTests`, `QueryStateTests` bleiben unverändert grün. Ausgabe: `Executed 943 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 942).
Umfang: geändert `Sources/Headroom/Lightweight.swift`, `Sources/Headroom/MonitorModel.swift` (nur `tickPressure`, `updateSmoothedReadings`, `updateMenuBar`, `updateWatts`, `updateBatteryReadout`, die zwei Akku-Zuweisungen beim Start, die sieben neuen privaten Werte, eine Test-Hilfe), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: `pressureTimer`-Intervall oder `Tuning.tickInterval` ändern; einen zweiten Timer anlegen; `tickThermal` ändern; `MenuBarState` oder Ansichten ändern; den Verlaufsabstand außerhalb von `Lightweight.appendsHistory` ändern (ohne Modus/bei geschlossener Blase bleibt er genau wie heute); `historyPointInterval` ändern; andere Dateien; bestehende Tests ändern; commit. Regeln: Abschnitt „Regeln für alle Codex-Karten“. Liest eine weitere Stelle außerhalb der genannten Funktionen `power`, `battery`, `gpu` oder `displayCPU` für die Menüleiste, oder feuert `objectWillChange` im Test auf einem ausgelassenen Tick aus einer anderen Quelle: nicht raten, Quelle melden.
Material: docs/architektur/lightweight-karten.md (Regeln, Vertrag, K3c), docs/architektur/lightweight-konzept.md (§1.5, §2.2), Sources/Headroom/Lightweight.swift, Sources/Headroom/MonitorModel.swift (Z. 160–240, 540–575, 695–720, 751–1020, 1465–1485, 1515–1590, 1970–2028), Sources/Headroom/PowerSampler.swift (Z. 15–35), Tests/HeadroomTests/AgentsFeedTests.swift (Z. 85–130), Tests/HeadroomTests/LightweightTests.swift

---

## K3d – Watt-Totzone 2 W im Modus (L10) (Sol medium) – nur bei Tor K0b `L10: ja`

- **Ziel:** Im Modus wechselt das Watt-Item seine Zahl erst, wenn der Messwert **mehr als** 2 W von der stehenden Zahl abweicht (heute mehr als
  0,75 W; `Watts.settle` hält bei `abs(value − shown) <= deadband`). Warum: nur sinnvoll, wenn K0b zeigt, dass das Watt-Item den Hauptteil der
  sichtbaren Inhaltswechsel trägt.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff-Stichprobe `updateWatts`. Danach `zweitblick`.
- **Fertig wenn:** `Executed 946 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 945).

**Auftrag (Kurzvorlage):**

Ziel: L10 nach Konzept `docs/architektur/lightweight-konzept.md` §2.1 und Vertrag in `docs/architektur/lightweight-karten.md`. Erst Tests, dann Umsetzung. (1) `Lightweight.wattsDeadband(lightweight:)` = `Tuning.Light.wattsDeadband` bei true, sonst `Tuning.wattsDeadband` (`Tuning.Light.wattsDeadband` gibt es seit K1). (2) `MonitorModel.updateWatts()`: beide `Watts.settle(…)`-Aufrufe mit `deadband: Lightweight.wattsDeadband(lightweight: lightweightMode)` (die Überladung `settle(_:shown:deadband:)` in `Bands.swift` gibt es schon). (3) `Lightweight.hint`: am Ende den Satz „ The power readout changes only when the reading moves by more than 2 W.“ anhängen.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle (in `LightweightTests`): `testWattsDeadband` (aus 0.75, an 2.0), `testWattsDeadbandBoundary` (`Watts.settle(12.0, shown: 10, deadband: Lightweight.wattsDeadband(lightweight: true))` = 10; `12.01` → 12; `8.0` → 10; `7.99` → 8), `testHintMentionsDeadband` (`Lightweight.hint` endet auf „The power readout changes only when the reading moves by more than 2 W.“). Ausgabe: `Executed 946 tests, with 19 tests skipped and 0 failures` (bei `L3: entfällt` 945).
Umfang: geändert `Sources/Headroom/Lightweight.swift`, `Sources/Headroom/MonitorModel.swift` (nur `updateWatts`), `Tests/HeadroomTests/LightweightTests.swift`.
Verboten: `Bands.swift` ändern (`Tuning.wattsDeadband`, `Tuning.Light`, `Watts.settle`); Temperatur-Totzone ändern; andere Dateien; bestehende Tests ändern; commit. Fehlt `Tuning.Light.wattsDeadband`: nicht anlegen, melden. Ändert `testSkippedTickMenuBarFreshBubbleKept` sein Ergebnis: nicht anpassen, melden. Bei Unklarheit nicht raten, melden.
Material: docs/architektur/lightweight-karten.md (Vertrag, K3d), Sources/Headroom/Lightweight.swift, Sources/Headroom/Bands.swift (Z. 1–60, 295–322), Sources/Headroom/MonitorModel.swift (Bereich `private func updateWatts`), Tests/HeadroomTests/LightweightTests.swift

---

## K5 – Nachher-Messung und Gerätetest (Messkarte für den Hauptchat)

- **Ziel:** Wirkung belegen (Konzept §4) – einzeln nur, wo zwischen A und B genau eine Maßnahme wechselt, sonst ehrlich als Paket – und das
  Umschalten am Gerät prüfen. Die Zahlen hier sind **instrumentiert** (Zähler aus K0a); die Doku-Zahlen kommen aus K5b.
- **Ausführer:** Hauptchat. Kein Bau parallel. Dauer ≈ 3 h + 1 h Footprint.
- **Vorgehen:** Release-Bau `./build.sh` aus dem Commit nach K3c/K3d, frisch starten, 60 s warten, Einstellungen wie in K0b. **In derselben
  Instanz** je Zustand Z1–Z8 (wie K0b) in der Reihenfolge A-B-B-A (A = Modus aus, B = an; umschalten in den Einstellungen per `osascript`, dann
  Blase wieder in den Zustand bringen) mit `scripts/measure-mlw1.sh <pid> 10 docs/architektur/messung-mlw1 <Z>-<A|B><1|2>` (je Modus 2 × 10
  Fenster), dazu `sample <pid> 10` je Zustand und Modus. Exit 1/3/4/5: Teil einmal wiederholen (neuer Versuch, gleiches Label).
- **Auswertung:** nur Versuche mit Zeile in `teile.csv`, je Teil genau die Fenster 1…10 je einmal in `reihe.csv`; je Label höchstens ein
  vollständiger Versuch (gibt es zwei, gilt der erste). Fehlt ein Teil auch nach Wiederholung, ist jedes Urteil aus diesem Zustand `unklar`.
  Rechnung je Zustand und Größe: A = 20 Fenster (A1+A2), B = 20 Fenster (B1+B2); **Einsparung d = Mittel(A) − Mittel(B)**; **Streuung
  s = √((s_A² + s_B²)/2)** mit s_A, s_B = Stichproben-Std.-Abw. **innerhalb** des jeweiligen Modus. `wirksam`: d > 2·s; `unwirksam`: d ≤ 2·s;
  `unklar`: Teil fehlt, oder (nur L10) weniger als 10 Watt-Inhaltswechsel in allen A-Fenstern zusammen. Für L10 ist die Größe `draw_watts` **je
  30-s-Fenster**, nicht die 10-min-Summe.
- **Footprint:** je Teil das Maximum der aktuellen `phys_footprint`-Stichproben und deren Mittel; getrennt gekennzeichnet der Prozess-Höchstwert
  `phys_footprint_peak` („seit App-Start, keinem Teil zuordenbar“). Dazu nach einem Öffnen/Schließen-Zyklus und nach 1 h zu – beides **nur Modus
  an** und so beschriftet („kein A/B-Vergleich“).
- **Gerätetest:** Modus **an** → GPU/POWER zeigen Platzhalter, Fenster springt beim Reiterwechsel nicht; App beenden und neu starten (Modus an) →
  Schalter steht weiter auf an **und** der GPU-Reiter zeigt den Platzhalter; 5 min warten, dann aus → Kurven wieder da, die 5 min als Lücke (keine
  Nulllinie); Temperatur-Item an: Blase zu → Zahl wechselt höchstens alle 5 s, Blase offen auf RAM → höchstens alle 5–6 s, **TEMP offen → jede
  Sekunde möglich (ausgewiesene Ausnahme)**; POWER/BATTERY offen → Zahlen wechseln höchstens alle 2 s; Dots weiter im Sekundentakt; TEMP offen,
  Modus umschalten → vorhandene Spur bleibt stehen und läuft ohne Sprung weiter; Einstellungen offen mit POWER als gewähltem Reiter, Watt- und
  Akku-Item aus → kein SMC-Zugriff (Watt im Agenten-Kopf leer).
- **Welche Maßnahmen wechseln je Zustand** (Standard: Watt-, Akku-, AI-Item an, Temperatur-Item aus, `showEverything` aus; L1/L2 wirken in jedem
  Zustand mit und bleiben ohnehin, bei geschlossener Blase nur auf Verlaufspunkt und JSON-Kodierung):

  | Z | wechselt zwischen A und B (außer L1/L2) |
  |---|---|
  | Z1 | L7, L10* |
  | Z2 | L5, L7, L10* |
  | Z3 | L6, L7, L10* |
  | Z4 | L3, L6, L7, L10* (Spalte `cpu_kinder_s − cpu_s`: nur L3) |
  | Z5, Z6, Z8 | L6, L7, L10* |
  | Z7 | L4, L6 (nur `tickPressure`; TEMP-Ausnahme), L7, L10* |

  *L10 nur, wenn gebaut. L2b wechselt in keinem Standardzustand (Items an).
- **Urteil (`## Urteil`):** Einzelzeilen `L<n>: <wirksam|unwirksam|unklar|bleibt (Nutzerwunsch)|entfällt (Tor K0b)> – einzeln: <Basis, d, s>`;
  Paketzeilen `Paket Z<n> (<Maßnahmen>): <wirksam|unwirksam|unklar> – cpu_s, d, s`; Paket-Maßnahmen `L<n>: Paket – <Zustände>`.

  | Maßnahme | Urteil | Basis |
  |---|---|---|
  | L1, L2 | `bleibt (Nutzerwunsch)` | Bericht nennt Paket Z5/Z6 |
  | L2b | einzeln, gerechnet | Aufrufzahl: `testPowerSamplerCallsUnderRest` belegt 0 statt 1 Aufruf je Tick unter der Ruhebedingung; Einsparung = Ticks je 30 s × 0,91 ms (Konzept §1/§2.2). `wirksam`, wenn der Test grün ist; kein CPU-Zustand nötig |
  | L3 | einzeln | Z4, Spalte `cpu_kinder_s − cpu_s` (nur `top`); bei Tor `L3: entfällt` → `entfällt (Tor K0b)`. Der geschlossene Fall (900 s, nur mit `showEverything`) ist funktional belegt (`testSystemStatsMaxAgeTable`, Diff-Stichprobe `refreshProcesses`), CPU dafür nicht gemessen – im Bericht so ausgewiesen |
  | L10 | einzeln (falls gebaut) | Z1, `draw_watts` je 30-s-Fenster (sichtbare Inhaltswechsel) |
  | L7 | einzeln nur bei `L10: nein` (Z1, `cpu_s`); sonst Paket Z1, Z2, Z8 | Takt des unberührten Boards (15 s) funktional belegt (`testAgentCadenceLightweight`, `BoardCadenceTests`, `testAgentTimerFollowsLightweight`), CPU nur Paket |
  | L4 | Paket | Z7 |
  | L5 | Paket | Z2 |
  | L6 | Paket | Z3, Z4, Z5, Z6, Z8 (nicht Z7: TEMP-Ausnahme) |

- **Danach – Rückbau:** Zurückgebaut wird nur eine Maßnahme mit **Einzelurteil `unwirksam`** (nie L1/L2): Rückbau-Lauf (`kartenplaner`), Commit.
  `unklar` → kein Rückbau, im Bericht als Messlücke. Paket-Maßnahmen werden nie aus der Messung allein zurückgebaut: Ist ein Paket in **allen** seinen
  Zuständen `unwirksam`, nennt der Bericht das mit den Zahlen und fragt den Nutzer, ob die zugehörigen Paket-Maßnahmen bleiben; Rückbau nur nach
  seiner Antwort. Bericht an den Nutzer mit ehrlicher Aussage zu L1/L2 (bei geschlossener Blase kaum Ersparnis), zu den nur funktional belegten
  Takten und zur Fern-Watt-Einschränkung. Danach K6a.
- **Ergebnis:** `docs/architektur/messung-mlw1.md` Teil `## Nachher (instrumentiert)` (je Z: A und B mit Mittel, Median, Max, Std.-Abw., d, s;
  Footprint wie oben), `## Urteil`.

---

## K6a – Zeichenzähler entfernen (Sol medium)

- **Ziel:** Der Messzähler aus K0a verschwindet vor der Messung des ausgelieferten Stands. Warum: die Debug-Logs unterscheiden sich gerade bei L10
  zwischen A und B und dürfen die Doku-Zahlen nicht färben.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Diff gegen den Stand vor K0a: `MenuBarController.swift` wieder wie vorher (`git diff 16eb17a -- Sources/Headroom/MenuBarController.swift` leer).
- **Fertig wenn:** Testbefehl gibt die erwartete Testzahl mit `0 failures` und `Zähler entfernt` aus, Exitcode 0.
- **Vorher (Chat):** erwartete Testzahl = letzte Code-Karte bzw. Rückbau-Karte eintragen.

**Auftrag (Kurzvorlage):**

Ziel: Den Messzähler aus Meilenstein M-LW1 (Karte K0a) aus `Sources/Headroom/MenuBarController.swift` entfernen: `import os`, `drawLog`, `drawKeys`, `countDraw` samt Kommentar und die fünf `countDraw("…")`-Aufrufe; `redraw(steps:)` wieder genau `if button.image !== image { button.image = image }`. Die Datei soll danach dem Stand von Commit `16eb17a` gleichen.
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1 && ! grep -qE "drawLog|countDraw|drawKeys" Sources/Headroom/MenuBarController.swift && git diff --quiet 16eb17a -- Sources/Headroom/MenuBarController.swift && echo "Zähler entfernt"
Testfälle: erste Zeile `Executed [Chat setzt ein] tests, with 19 tests skipped and 0 failures`, zweite Zeile `Zähler entfernt`; Exitcode 0.
Umfang: geändert nur `Sources/Headroom/MenuBarController.swift`.
Verboten: andere Dateien ändern; `scripts/measure-mlw1.sh` löschen oder ändern (bleibt für spätere Messungen); commit. Bei Unklarheit nicht raten, melden.
Material: Sources/Headroom/MenuBarController.swift (Z. 1–10 und Bereich `redraw(steps:)` bis `redrawAI`)

---

## K5b – Messung des ausgelieferten Stands (Messkarte für den Hauptchat)

- **Ziel:** Die Leistungszahlen für die Projektdoku am ausgelieferten Stand ohne Zähler erheben, mit demselben A-B-B-A-Verfahren.
- **Ausführer:** Hauptchat. Kein Bau parallel. Dauer ≈ 90 min.
- **Vorgehen:** Release-Bau `./build.sh` aus dem Commit nach K6a, frisch starten, 60 s warten, Einstellungen wie in K0b. In derselben Instanz Z1 und
  Z4 je A-B-B-A mit `scripts/measure-mlw1.sh <pid> 10 docs/architektur/messung-mlw1 <Z>-<A|B><1|2>-aus --ohne-zeichen`; Footprint wie K5 (je Teil
  Maximum der Stichproben, Prozess-Höchstwert getrennt). Auswertung, d und s wie K5. Exit 1/5: Teil einmal wiederholen.
- **Ergebnis:** `docs/architektur/messung-mlw1.md` Teil `## Ausgeliefert` (Z1, Z4: A und B mit Mittel, Median, Max, Std.-Abw., d, s; Footprint).
  Kein neues Urteil, kein Rückbau aus K5b; weicht d stark von K5 ab (Vorzeichen anders), im Bericht nennen.

---

## K6b – Hilfetext und Doku (Sol medium)

- **Ziel:** Hilfeseite und Projektdoku nennen den Modus und die gemessenen Zahlen des ausgelieferten Stands. Warum: „kein Code ohne Beleg“, Doku-Pflicht.
- **Vorher (Chat):** Liste der ausgelieferten Maßnahmen festlegen (Tor K0b, Urteil K5, Rückbau). Für jede **nicht** ausgelieferte Maßnahme den Text
  in **allen drei** Zielen streichen – Hilfetext, `PROJECT-STATE.md`, `ueberblick.md` –, und zwar: L3: „system processes in the CPU list once a
  minute, “ bzw. „/ 15 min closed“-Zeile; L5: „the temperature in the menu bar every 5 seconds, “; L6: „and the figures in an open window every 2
  seconds“; L7: „the agent count every 30 seconds, “; L4: den Satz „The temperature view records once a second; …“ (Ersatz legt der Rückbau-Lauf
  fest); L2b: im Hilfetext den ganzen Satz ab „Only when“, in `ueberblick.md` den Teil „Fern-Mac sieht bei ruhender Leistung keine Watt“, in
  `PROJECT-STATE.md` nichts dazu. Liste und Kommas danach glätten. Zahlenquelle: `## Ausgeliefert` (K5b). Erwartete Testzahl eintragen.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl; Snapshot-Lauf, `explanation.png` ansehen; Diff der Doku lesen (Zahlen = `## Ausgeliefert` in `messung-mlw1.md`;
  keine zurückgebaute Maßnahme in einem der drei Ziele). Danach Sol `pruefen`.
- **Fertig wenn:** Testbefehl gibt die erwartete Testzahl mit `0 failures` aus, Exitcode 0.

**Auftrag (Kurzvorlage):**

Ziel: Doku zum Lightweight-Modus (Meilenstein M-LW1) nachziehen; nur ausgelieferte Maßnahmen nennen (Liste am Auftragsende). (1) `Sources/Headroom/ExplanationView.swift`: neues `Topic` direkt vor dem `Topic` mit `title: "What does the AI dashboard show?"`, im Format der Nachbarn (mehrzeiliger String mit `\`-Umbrüchen, Absätze durch Leerzeile): Titel „What does Lightweight mode change?“, Text genau: „Lightweight mode stops recording graphics and power over time: the GPU and POWER views keep their live figures but show no curve. The readings themselves are still taken, because the compute dot and the power readout need them. Only when the power readout is off, the battery percentage is off or this Mac has no battery, and neither the POWER nor the BATTERY view is open, is power not measured at all; a Mac that monitors this one then shows no watts for it.“ Absatz „It also measures some things less often: system processes in the CPU list once a minute, the agent count every 30 seconds, the temperature in the menu bar every 5 seconds, and the figures in an open window every 2 seconds. The temperature view records once a second; while it is open, it and the menu bar temperature update once a second. The dots in the menu bar stay on the one-second beat.“ Absatz „Nothing recorded is deleted. Switching the mode off brings the curves back; the time it was on stays a gap.“ (2) `docs/PROJECT-STATE.md` §4 „Performance envelope“: Zeile `top` mit dem gemessenen Wert je Lauf aus `docs/architektur/messung-mlw1.md` (`## Tor`) und „Lightweight: every 60 s open / 15 min closed“ (nur wenn L3 ausgeliefert wird); neue Zeile „Lightweight mode“ mit CPU Z1 und Z4 Modus aus → an und Footprint (Maximum der Stichproben) aus `## Ausgeliefert`, Verweis auf die Messdatei. §3 Abschnitt „Measurement discipline“: ein Punkt (Englisch) „Lightweight mode (off by default) never lengthens the one-second menu-bar beat and never stops the GPU reading (compute dot = max(CPU, GPU)); it only stops recording GPU/power history and slows what the measurement in `messung-mlw1.md` justified.“ (3) `docs/architektur/ueberblick.md`: Tabelle „Pläne und Karten“ Zeile `lightweight-konzept.md`, `lightweight-karten.md`, `messung-mlw1.md` (Deutsch, eine Zeile „M-LW1 Konzept, Karten, Messung“); „Stand der Meilensteine“: Absatz „**M-LW1 gebaut**“ mit Datum, Kurzinhalt (Schalter in Settings → PERFORMANCE, GPU-/Power-Verlauf aus, gelockerte Takte nur im Modus mit Ausnahme TEMP-Ansicht, Fern-Mac sieht bei ruhender Leistung keine Watt) und den Kernzahlen aus `## Ausgeliefert`. [Chat setzt ein: „Nicht ausgeliefert: … – in Hilfe, PROJECT-STATE und ueberblick streichen: …“]
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle: `Executed [Chat setzt ein] tests, with 19 tests skipped and 0 failures`; Exitcode 0. Die Zahlen in der Doku stehen wörtlich in `docs/architektur/messung-mlw1.md` (`## Tor`, `## Ausgeliefert`).
Umfang: geändert `Sources/Headroom/ExplanationView.swift` (nur neues `Topic`), `docs/PROJECT-STATE.md` (§3 ein Punkt, §4), `docs/architektur/ueberblick.md`.
Verboten: andere Topics, Code oder Dateien ändern; Zahlen schätzen oder runden über die Messdatei hinaus; Zahlen aus `## Nachher (instrumentiert)` verwenden; eine nicht ausgelieferte Maßnahme nennen; commit. Fehlt in `messung-mlw1.md` ein Wert: nicht raten, als „offen“ eintragen und melden.
Material: docs/architektur/lightweight-karten.md (K6b), docs/architektur/messung-mlw1.md, Sources/Headroom/ExplanationView.swift (Z. 1–90, 190–260), docs/PROJECT-STATE.md (Z. 62–183), docs/architektur/ueberblick.md

---

## Review-Folgen S1

Quellen: Sol `pruefen` (`~/.claude/solo-daten/codex/20261117-212716-review-s1-mlw1/letzte.md`, 18 Befunde), `zweitblick`
(`docs/uebergabe/2026-11-17-s1-zweitblick.md`, 6 Befunde). Am Code HEAD `16eb17a` geprüft.

| Befund | Ergebnis | Wo / Grund |
|---|---|---|
| Sol 1 – `top`-Läufe doppelt über Fenstergrenzen, Division durch null | eingearbeitet | K0a: PIDs über den ganzen Lauf entdoppelt; K0b: Σ = 0 → wiederholen, dann „nicht messbar“ → `L3: entfällt` |
| Sol 2 – Snapshot-Schleife `[.gpu, .energy]` ohne Typ | eingearbeitet | K2b: `[Metric.ram, .cpu, …]` |
| Sol 3 = zw 1 – `history`/`thermalReading` veröffentlichen auf ausgelassenen Ticks | eingearbeitet (einmal gelöst) | K3b: `appendsHistory` (nur Veröffentlichungs-Ticks, ½ s Spiel), Temperatur über `temperatureDue` nur auf `publish`; Test zählt `objectWillChange` je Tick über `testTick()` |
| Sol 4 – Einzelurteile aus vermischten Zuständen | eingearbeitet | K5: Tabelle einzeln/Paket, Paketregel, kein Einzel-Rückbau aus vermischten Zuständen |
| Sol 5 – Messdauer 5 statt 10 min, Footprint nur am Ende | eingearbeitet | K0b 20 Fenster je Zustand; K5 je Modus 2 × 10 Fenster; Footprint je Minute roh |
| Sol 6 – Logstream ohne PID-Filter, Ausfall als null, keine Bereinigung | eingearbeitet | K0a: `processIdentifier ==`, `kill -0` → Exit 3, `trap` |
| Sol 7 – Persistenz nicht über `MonitorModel`, Settings nur „an“ | eingearbeitet | K1: `testModelStoresSetting`, Snapshot off/on; Wiederherstellung beim Start per Diff-Stichprobe `init` (privater `init` am Singleton nicht neu ausführbar) |
| Sol 8 – `wattsDeadband` „nur K3c“ vs. K1 legt an | eingearbeitet | Vertrag: K1 legt an (bei `L10: ja`), K3c ändert `Bands.swift` nicht |
| Sol 9 – GPU nicht verfügbar → 0 im Verlauf | eingearbeitet | K2a: `gpuReading.available ? utilization : nil` (`SystemSamplers.swift` `GPUSampler.Reading`: `available = false`, `utilization = 0`) |
| Sol 10 – kein Integrationstest L2b, kein Lücken-Test | teilweise | L2b: `testPowerRestsWhenUnused` über `testTick()`. Lücke: verworfen – `Trace.line` unterbricht bei `nil` schon (`NebulaView.swift`, lokale Funktion im `Canvas`, ohne Umbau nicht testbar, unverändert); K5-Gerätetest prüft die Lücke |
| Sol 11 – Höhe nur je Reiter an/aus geprüft | eingearbeitet | K2b: alle sechs Reiter × beide Modi, eine Höhe |
| Sol 12 = zw 5 – TEMP-Punkte rutschen beim Taktwechsel heraus | eingearbeitet | K3a: Spur beginnt beim Umschalten leer (Neustart über den Startweg), Test `testThermalTraceRestartsOnModeSwitch` |
| Sol 13 – Akku-Wert einen Tick alt | eingearbeitet | K3b: `battery`-Zuweisung bleibt jeden Tick (Ausnahme benannt, L6 ohne Z6 beurteilt) |
| Sol 14 – Zweig `L3: entfällt` unvollständig | eingearbeitet | Testzahlen-Tabelle beide Zweige; K1 streicht `Tuning.Light.systemStatsMaxAge*` und Hint-Teil; K5 `entfällt (Tor K0b)`; K6 „nur wenn ausgeliefert“ |
| Sol 15 – nach Rückbau keine Messung des ausgelieferten Stands | eingearbeitet | K5 „Danach“: Nachmessung → `## Nachher (ausgeliefert)`; K6 nimmt diese Zahlen |
| Sol 16 = zw 4 – Texte versprechen Messpause auch bei offenem POWER/BATTERY | eingearbeitet | Hint „…, unless the POWER or BATTERY view is open“; Hilfe „neither the POWER nor the BATTERY view is open“ |
| Sol 17 – Exitcodes der Testbefehle | eingearbeitet | alle Testbefehle mit `set -o pipefail`; K6 `! grep -q … && echo "drawLog entfernt"` |
| Sol 18 – Grenze genau 2 W | eingearbeitet | K3c: „mehr als 2 W“ (`Watts.settle`: `<= deadband` hält), Grenztest `testWattsDeadbandBoundary` |
| zw 2 – Fern-Mac verliert Watt bei L2b | eingearbeitet als bekannte Einschränkung | kein vorhandener Indikator für `system`-Abfragen (`QueryState.lastDemand` nur bei `request.agents`, `RemoteMonitor` fragt `agents` nur bei `wantsAgents`); keine Remote-Änderung; Hint, Hilfe, `ueberblick.md`, Bericht nennen es |
| zw 3 – L2b-Bedingung in keinem Messzustand | eingearbeitet | Z1b (Watt-, Akku-, AI-Item aus, Blase zu) in K0b und K5 |
| zw 6 – tote `Tuning.Light.systemStatsMaxAge*` bei `L3: entfällt` | eingearbeitet | K1 „Vorher (Chat)“ streicht sie (Tor steht vor K1 fest) |

## Review-Folgen Astra

Quelle: Review Astra (`~/.claude/solo-daten/codex/20261117-225545-review-astra-mlw1/letzte.md`), nur Teil (1), Befunde 1–19; Teil (2)
„Keep chats expanded“ (Befunde 20–22) gehört nicht zu diesem Kartensatz. Jeder Befund am Code HEAD `16eb17a` geprüft; Leitlinie des Hauptchats:
Messaufwand klein, lieber ehrliches Paketurteil als Zusatzmessung.

| Befund | Ergebnis | Wo / Grund |
|---|---|---|
| 1 – Einzelurteile aus vermischten Zuständen, Widerspruch „kein Einzel-Rückbau“ / „jede `unwirksam`-Zeile“ | eingearbeitet | K5: Tabelle „wechselt je Zustand“; Einzelurteil nur, wo außer L1/L2 genau eine Maßnahme wechselt (L3 über die Kinderspalte in Z4, L10 über `draw_watts` in Z1, L7 in Z1 nur bei `L10: nein`, L2b gerechnet); L4/L5/L6 nur Paket. Rückbau nur aus Einzelurteil `unwirksam`; Paket nur nach Nutzerentscheidung |
| 2 – Statistikregel verwirft perfekten Unterschied; L10-Summe gegen Fensterstreuung | eingearbeitet | K5: d = Mittel(A) − Mittel(B), s = gepoolte Std.-Abw. innerhalb der Modi; L10 je 30-s-Fenster; drittes Urteil `unklar` (Teil fehlt, < 10 Watt-Wechsel) ohne Rückbau |
| 3 – `top`-CPU durch Kinder an den Grenzen verfälscht | eingearbeitet (ohne Eichung) | K0a: „Ruhe ohne Kind“ an Anfang und Ende (Exit 5), `teile.csv` mit Gesamtwerten; K0b: CPU je Lauf nur aus den Teil-Gesamtwerten (vollständige Start-/Endpaare). Eichung gegen ein Kind bekannter Last verworfen (Hauptchat: Aufwand) |
| 4 – Wiederholungen verdoppeln Rohdaten | eingearbeitet | K0a: Spalte `versuch`, `teile.csv` nur bei vollständigem Versuch; K0b/K5/K5b: nur vollständige Versuche, exakt 20 bzw. 10 eindeutige Fenster je Teil |
| 5 – L10-Tor zählt Zuweisungen statt sichtbarer Wechsel; Stream ungeprüft | eingearbeitet | K0a: `countDraw` zählt nur bei geändertem Inhalt (Watt/Temperatur/Akku: Readout-Wert, AI: `AIItemImage.text`, Dots: Bildidentität aus dem Cache), `privacy: .public`; Stream-Probe mit Last auf die Zielinstanz, Exit 4. Zeichenzeitmessung verworfen (Hauptchat) – Zielgröße ist ausdrücklich „sichtbare Inhaltswechsel“ |
| 6 – Z1b isoliert L2b nicht (JSON-Kodierung durch L1/L2) | eingearbeitet | L2b nicht mehr aus CPU, sondern aus gezählten Aufrufen (`powerSampleCount`, Tests in K2b) × 0,91 ms (Konzept §1). Z1b entfällt in K0b und K5 (spart 2 × 40 min); löst auch S1 zw 3 anders |
| 7 – Messzustände für 900-s-Takt (geschlossen, `showEverything`) und unberührtes Board fehlen | eingearbeitet ohne neue Messzustände | funktional belegt: `testSystemStatsMaxAgeTable`, Diff-Stichprobe `refreshProcesses`; `testAgentCadenceLightweight`, `BoardCadenceTests`, neuer `testAgentTimerFollowsLightweight`. K5-Urteil weist CPU dafür nur als Paket/nicht gemessen aus |
| 8 – Footprint-Spitze keinem Zustand zuordenbar | eingearbeitet | K0b/K5/K5b: je Teil Maximum der aktuellen `phys_footprint`-Stichproben, Prozess-Höchstwert getrennt gekennzeichnet; Stundenmessung nur Modus an, so beschriftet. Frischer A- und B-Lauf über 1 h verworfen (Hauptchat: Aufwand) |
| 9 – Doku-CPU mit aktiver Zeichenzählung, Nachmessung nur A-B | eingearbeitet | K6 geteilt: K6a entfernt den Zähler, K5b misst Z1/Z4 A-B-B-A mit `--ohne-zeichen`, K6b schreibt die Doku aus `## Ausgeliefert`; K5 heißt jetzt „instrumentiert“ |
| 10 – K3a löscht die TEMP-Spur gegen Konzept §3.1 | eingearbeitet | neue Karte K3b: Timer neu, Punkte bleiben, Lage/Hover über `ThermalPoint.time` (`ThermalTraceLayout`), Tests auf Erhalt und Zeitlage. Frühere Vorgabe „Puffer leeren“ (S1 Sol 12 = zw 5) aufgehoben |
| 11 – alte Temperatur als neue Verlaufsmessung | eingearbeitet | K3a: `temperatureMeasuredNow` + `Lightweight.recordsTemperature`; Zwischen-Tick-Test `testHistoryTemperatureOnlyOnMeasuringTick`. Am Code: Temperatur im Verlauf wird nirgends gezeichnet (`cpuTemperature` nur in `MonitorModel`), die Lücken sind unsichtbar |
| 12 – 2-s-Takt gilt in POWER/BATTERY/TEMP nicht | eingearbeitet | K3c: `latestBattery` privat für Verlauf und Menüleiste, `battery` nur auf Veröffentlichungs-Ticks, Test `testEnergyViewPublishesEverySecondTick`; TEMP als ausgewiesene Ausnahme in Hint (Vertrag), Hilfe (K6b), Gerätetest und Urteil (K5, L6 ohne Z7). S1 Sol 13 (Akku jeden Tick) damit ersetzt |
| 13 – fehlende GPU-Auslastung als 0 gespeichert, Live-Kopf | eingearbeitet | neue Karte K2a: `utilizationMeasured`, `GPUSampler.utilization(from:)`, drei getrennte Tests (fehlt, ungültig, echte 0); Live-Kopf „—“. Am Code bestätigt: `number()` liefert 0 bei fehlendem Schlüssel, `available` wird trotzdem true |
| 14 – ausgewählter statt sichtbarer Energiereiter; Mac ohne Akku | eingearbeitet | K2b: `showingEnergy` mit `page == .main`, Test `testPowerRestsOnSettingsPage`; Hint und Hilfe nennen „battery percentage is off or this Mac has no battery“ |
| 15 – L2b-Test belegt keinen unterlassenen Aufruf | eingearbeitet | K2b: Zähler `powerSampleCount` direkt vor dem Aufruf, `testPowerSamplerCallsUnderRest` (0 unter Ruhe, genau +1 bei sichtbarem POWER) |
| 16 – K3b-Integrationstest prüft nur die Blase | eingearbeitet | K3c: `testTick(power:)` mit privatem `testPowerOverride`; `testSkippedTickMenuBarFreshBubbleKept` prüft auf dem ausgelassenen Tick frischen Menüleisten- und beibehaltenen Blasenwert |
| 17 – Snapshot-Tests stellen Zustand nicht sicher zurück | eingearbeitet | Regel „Sichern + `defer` direkt nach `popoverOpened()`“; K1 und K2c konkret (Modus, Seite, Reiter, `programsExpanded`) |
| 18 – Gerätetest übersieht kaputte Wiederherstellung | eingearbeitet | K5-Gerätetest: vor dem Neustart an, nach dem Neustart Schalter an und GPU-Platzhalter, dann erst Lückenprüfung |
| 19 – Fern-Watt-Satz bleibt nach L2b-Rückbau | eingearbeitet | K6b „Vorher (Chat)“: Streichliste gilt für Hilfe, `PROJECT-STATE.md` und `ueberblick.md` gleichermaßen; Abnahme prüft alle drei |
