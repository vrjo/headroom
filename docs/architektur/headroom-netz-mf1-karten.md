# M-F1 – Karten: Zwei Punkte, fließende Farben, Temperatur-Default aus

Quelle: `docs/CONCEPT-HEADROOM-NETZ.md` §3 „Nutzerentscheid 3“, §3a (nur Formeln), §3b, §5 (M-F1).
Stand des Codes: Commit `7c23f58` plus unkommittete M1-Dateien (siehe „Für alle Karten“).
Nur lokal – die Fern-Gruppe (zweites Statusitem, Kürzel, Settings → Remote) ist **nicht** Teil von M-F1 (kommt in M-N1).

## Reihenfolge

```
K1 (Kern + Tests) ──► K2a (Modell) ──► K2b (Menüleiste) ──► K4 (Snapshot)
                                  └──► K3 (Settings)   [dateigetrennt von K2b]
K5 (Doku) – jederzeit, baut nichts
```
- K2b und K3 berühren verschiedene Dateien und dürften parallel laufen; **Builds aber nacheinander**
  (gemeinsames `.build`, SwiftPM sperrt): erst K2b fertig testen lassen, dann K3 – oder K3 starten,
  während K2b noch liest, und die Testläufe nicht gleichzeitig.
- K5 ist reine Doku, darf parallel zu allem laufen.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Nicht anfassen:** `Sources/ProcessCore/`, `Sources/HeadroomAgents/`, `Tests/ProcessCoreTests/`,
  `Package.swift`, `build.sh` (unkommittete M1-Arbeit), `Codex Image *.png`. Nichts committen.
- App-UI-Texte **Englisch**, Code-Kommentare **Deutsch** (sie tragen das *Warum*, nicht das *Was*).
- Swift 5.9 muss kompilieren: **keine nachgestellten Kommas in Argumentlisten**, kein `if`/`switch`
  als Ausdruck, keine Swift-6-Sprachmittel.
- Keine Abhängigkeiten, kein Netzwerkcode, `Bands.swift` bleibt **nur `import Foundation`**.
- Watt- und Temperaturbilder werden **nicht** gecacht (34-MB-Lehre, Kommentar an `WattsImage`).
- Menüleiste zeichnet nur bei echter Änderung neu (Werte nur zuweisen, wenn `!=`).
- Ampelstufen (`Band.level`, `PressureLevel`) bleiben für Benachrichtigungen erhalten – `Notifier`
  und `Band` nicht ändern.
- Testlauf: `swift test --filter <Name>` im Repo-Wurzelordner. Der erste Lauf baut alle Ziele (dauert).

## Vertrag (gilt für K1, K2a, K2b, K3, K4 – Namen und Signaturen genau so)

**`Sources/Headroom/Bands.swift`** (nur Foundation), neu unterhalb von `enum Band`:

```swift
/// Farbverlauf der Punkte: Grün (0) → Gelb (0,6) → Rot (1), interpoliert in OKLab.
enum LoadColor {
    struct RGB: Equatable { var r: Double; var g: Double; var b: Double }
    struct Lab { var L: Double; var a: Double; var b: Double }
    /// Anker in sRGB 0…1 – **dieselben Zahlen** wie `PressureLevel.nsColor` (HeadroomApp.swift).
    static let darkAnchors: [(load: Double, rgb: RGB)]   // (0, 0.36/0.94/0.74), (0.6, 0.99/0.80/0.36), (1, 1.00/0.45/0.48)
    static let lightAnchors: [(load: Double, rgb: RGB)]  // (0, 0.05/0.58/0.40), (0.6, 0.80/0.50/0.00), (1, 0.84/0.16/0.20)
    static func rgb(for load: Double, dark: Bool) -> RGB  // load geklemmt 0…1, nicht-endlich → 0
    static func oklab(_ c: RGB) -> Lab                    // sRGB → linear → OKLab (Ottosson)
    static func rgb(_ lab: Lab) -> RGB                    // zurück, Kanäle auf 0…1 geklemmt
}

/// 32 Farbstufen; Stufe s steht für load = s / 31.
enum LoadStep {
    static let count = 32
    static func step(for load: Double) -> Int             // Int((clamp(load,0,1) * 31).rounded()), nicht-endlich → 0
    static func load(of step: Int) -> Double              // Double(clamp(step,0,31)) / 31
}

/// Hysterese je Punkt: gegen Flackern bei konstanter Last.
struct LoadStepTracker {
    private(set) var shown: Int?
    mutating func update(_ load: Double?) -> Int?
}

/// Die Formeln aus §3a, ohne Zusammenlegen von RAM.
enum Load {
    static func cpu(percent: Double) -> Double?                       // percent/100, geklemmt; nicht-endlich → nil
    static func gpu(percent: Double, available: Bool) -> Double?      // !available oder nicht-endlich → nil
    static func ram(usedFraction: Double?, pressure: PressureLevel) -> Double
    static func compute(cpu: Double?, gpu: Double?) -> Double?        // max der vorhandenen; beide nil → nil
}
```

Regeln dazu (verbindlich):
- `rgb(for:dark:)`: Segment wählen (0…0,6 oder 0,6…1), `t` linear im Segment, in OKLab `L`, `a`, `b`
  linear mischen, zurück nach sRGB (Gamma `c <= 0.0031308 ? 12.92c : 1.055·c^(1/2.4) − 0.055`), klemmen.
- `Load.ram`: `max(clamp(usedFraction ?? 0, 0, 1) × 0.8, floor)` mit floor `normal 0 · warning 0.75 · critical 1.0`.
- Lokale CPU: `usagePercent` ist bereits über alle Kerne gemittelt (0…100) – das entspricht
  `cpuPercent / (100 × Kerne)` aus §3a. Darum `Load.cpu(percent:)` = `percent / 100`.
- `LoadStepTracker.update(load)`:
  1. `load == nil` → `shown = nil`, Zähler zurück, `nil` liefern.
  2. `target = LoadStep.step(for: load)`, `position = clamp(load,0,1) × 31`.
  3. `shown == nil` → `shown = target`.
  4. `target == shown` → Zähler zurück.
  5. `abs(position − Double(shown)) > 1.5` → sofort `shown = target`, Zähler zurück.
  6. sonst: gleiche `target` wie im Vortick → Zähler + 1, andere → Zähler = 1 mit neuer `target`;
     Zähler ≥ 3 → `shown = target`, Zähler zurück.
  7. `shown` liefern.

**`Sources/Headroom/MenuBarDots.swift`** (neu, nur Foundation):

```swift
/// Einstellung „Status dots“. Gespeichert unter "dotStyle"; Default `.two`.
enum DotStyle: String, CaseIterable { case two, three }

enum DotLayout {
    /// Zellen der Punkte von links nach rechts.
    /// .two   → [[.cpu, .gpu], [.ram]]  (feste Reihenfolge: Rechenleistung links, RAM rechts)
    /// .three → order.filter { Metric.dotMetrics.contains($0) && visible.contains($0) }.map { [$0] }
    static func cells(style: DotStyle, order: [Metric], visible: Set<Metric>) -> [[Metric]]
    static func cellIndex(of metric: Metric, in cells: [[Metric]]) -> Int?
    /// Welche Ansicht ein Klick auf diese Zelle öffnet: enthält die Zelle `current`, bleibt es
    /// `current` (zweiter Klick schließt wie heute); eine Ein-Metrik-Zelle liefert ihre Metrik;
    /// die Rechenzelle liefert `.gpu`, wenn `gpu` vorhanden und `> cpu ?? 0`, sonst `.cpu`.
    static func metric(forCell cell: [Metric], current: Metric, cpu: Double?, gpu: Double?) -> Metric
}

enum DotTooltip {
    /// "This Mac\nCPU 50 % · GPU 100 % · Memory 62 % (normal)"
    /// Prozent gerundet (`Int(x.rounded())`), nicht-endlich oder nil → "—" (also "GPU —");
    /// Druckwort = `pressure.label.lowercased()` ("normal" / "elevated" / "critical").
    static func text(cpuPercent: Double?, gpuPercent: Double?, memoryPercent: Double, pressure: PressureLevel) -> String
}

enum MenuBarDefaults {
    static let temperatureOffMigrationKey = "migratedTemperatureOff"
    /// Einmalig: setzt "showTemperature" auf false und merkt sich das unter dem Schlüssel.
    /// Ein zweiter Aufruf ändert nichts – wer die Temperatur danach wieder einschaltet, behält sie.
    static func migrate(_ defaults: UserDefaults)
}
```

**`Sources/Headroom/MonitorModel.swift`** (K2a):
- `struct DotSteps: Equatable { var ram: Int? = 0; var cpu: Int? = 0; var gpu: Int? = 0; var compute: Int? = 0 }`
  (Farbstufen 0…31, `nil` = grau).
- `MenuBarState`: neu `@Published fileprivate(set) var steps = DotSteps()` und
  `@Published fileprivate(set) var dotsTooltip = ""`.
- `MonitorModel`: neu `@Published var dotStyle: DotStyle` (speichert `rawValue` unter "dotStyle").
- `showTemperature`-Default `false`, `MenuBarDefaults.migrate(defaults)` direkt nach `adoptLegacySettings()`.

**`Sources/Headroom/MenuBarImages.swift`** (K2b):
- `extension LoadColor { static func color(for load: Double) -> NSColor }` – dynamisch (hell/dunkel)
  wie `PressureLevel.nsColor`, mit **demselben** Konstruktor `NSColor(red:green:blue:alpha:)`.
- `StatusDot.image(for steps: [Int?]) -> NSImage` ersetzt `image(for levels: [PressureLevel])`;
  `nil` → `NSColor.tertiaryLabelColor`. Cache LRU, höchstens `StatusDot.cacheLimit = 64` Einträge.

---

## K1 – Rechenkern: Farbverlauf, Stufen, Last, Punktaufteilung (Tests zuerst)

**Ziel:** Alle reinen Regeln von M-F1 als testbare Funktionen, bevor irgendetwas angezeigt wird – die
Farbe und das Nicht-Flackern sollen am Test feststehen, nicht erst am Symbol.

**Ausführer:** `umsetzer` sonnet hoch

**Abnahme:** `swift test --filter LoadDotTests` grün; Diff-Stichprobe `Bands.swift` (nur Foundation,
`Band` unverändert); in `LoadDotTests.swift` den Flacker-Test lesen.

**Dateien:**
- neu `Tests/HeadroomTests/LoadDotTests.swift`
- neu `Sources/Headroom/MenuBarDots.swift`
- geändert `Sources/Headroom/Bands.swift` (nur anhängen unter `enum Band`; `Tuning`, `Band`, `Watts`,
  `PowerDirection`, `SensorHold` bleiben unverändert)
- nicht anfassen: alles andere, insbesondere `MonitorModel.swift`, `MenuBarImages.swift`.

**Vorbild:** `DisplayLogicTests` in `Tests/HeadroomTests/HeadroomTests.swift` (Testform);
`enum Band`/`struct SensorHold` in `Bands.swift` (Kommentarstil, kleine reine Typen).

**Lesepaket:** diese Kartendatei (Abschnitte „Für alle Karten“, „Vertrag“, K1);
`Sources/Headroom/Bands.swift` (ganz, 232 Z.); `Tests/HeadroomTests/HeadroomTests.swift` Z. 1–160;
`Sources/Headroom/MemorySampler.swift` Z. 1–26 (`PressureLevel`);
`Sources/Headroom/MonitorModel.swift` Z. 1–28 (`Metric`, `dotMetrics`);
`Sources/Headroom/HeadroomApp.swift` Z. 98–121 (`nsColor`-Anker).

**Vorgehen:** Erst `LoadDotTests.swift` mit genau diesen Tests schreiben (Klasse `LoadDotTests`),
`swift test --filter LoadDotTests` laufen lassen (rot: kompiliert nicht), dann umsetzen bis grün.
- `testAnchorsAreExact`: `rgb(for: 0/0.6/1, dark: true/false)` gleich dem jeweiligen Anker, Toleranz 1e-6
  je Kanal; Ankerzahlen gleich denen in `HeadroomApp.swift` (hart im Test eingetragen).
- `testHueFallsMonotonically`: für `dark` und `!dark` über `s in 0..<32`: Farbton
  `atan2(lab.b, lab.a)` in Grad aus `oklab(rgb(for: LoadStep.load(of: s), …))` ist nicht steigend
  (Toleranz 1e-9). Helligkeit **nicht** prüfen (die Anker selbst sind in L nicht monoton: Gelb ist heller als Grün).
- `testThirtyTwoDistinctSteps`: `step(for: 0) == 0`, `step(for: 1) == 31`, `step(for: 0.5) == 16`,
  `step(for: -1) == 0`, `step(for: 2) == 31`, `step(for: .nan) == 0`; die 32 Farben der Stufen sind paarweise verschieden.
- `testOutOfRangeLoadIsClamped`: `rgb(for: -0.5)` == Anker 0, `rgb(for: 7)` == Anker 1, `rgb(for: .infinity)` == Anker 0.
- `testComputeIsTheBottleneck`: `compute(cpu: 0.5, gpu: 1.0) == 1.0`; `compute(cpu: 0.4, gpu: nil) == 0.4`;
  `compute(cpu: nil, gpu: nil) == nil`; `gpu(percent: 80, available: false) == nil`; `cpu(percent: .nan) == nil`; `cpu(percent: 150) == 1`.
- `testMemoryTurnsRedOnlyUnderPressure`: `ram(usedFraction: 1, pressure: .normal) == 0.8`;
  `ram(0.5, .warning) == 0.75`; `ram(0.9, .warning) == 0.75`; `ram(0.2, .critical) == 1.0`; `ram(nil, .normal) == 0`.
- `testConstantLoadDoesNotFlicker`: Tracker auf 10/31 einschwingen, dann 60 Ticks abwechselnd
  10.4/31 und 10.6/31 → `shown` bleibt immer 10.
- `testSteadyNewStepWinsAfterThreeTicks`: von Stufe 10 aus dreimal 11/31 → nach Tick 1 und 2 noch 10, nach Tick 3 = 11.
- `testBigJumpSwitchesAtOnce`: von 0 aus `update(0.5)` → sofort 16.
- `testMissingLoadIsGrey`: `update(nil) == nil`, danach `update(0.3)` sofort `step(for: 0.3)`.
- `testTwoDotCells`: `cells(.two, …) == [[.cpu, .gpu], [.ram]]` unabhängig von `order`/`visible`;
  `.three` mit `order [.gpu, .ram, .cpu, .energy]`, `visible [.ram, .gpu]` → `[[.gpu], [.ram]]`;
  `cellIndex(of: .gpu, in: twoCells) == 0`.
- `testComputeCellOpensTheBusierView`: `metric(forCell: [.cpu, .gpu], current: .ram, cpu: 0.3, gpu: 0.9) == .gpu`;
  `cpu: 0.9, gpu: 0.3` → `.cpu`; `gpu: nil` → `.cpu`; `current: .cpu, cpu: 0.1, gpu: 0.9` → `.cpu`.
- `testTooltip`: `text(cpuPercent: 50, gpuPercent: 100, memoryPercent: 62.4, pressure: .normal) ==
  "This Mac\nCPU 50 % · GPU 100 % · Memory 62 % (normal)"`; mit `gpuPercent: nil` steht `GPU —`.
- `testTemperatureMigrationRunsOnce`: eigene Suite `UserDefaults(suiteName: "headroom.tests.\(UUID().uuidString)")!`
  (am Ende `removePersistentDomain`); `showTemperature = true` setzen, `migrate` → false; wieder true
  setzen, `migrate` → bleibt true. **Nie `UserDefaults.standard` im Test.**

**Fertig wenn:** `swift test --filter LoadDotTests` endet mit
`Executed 14 tests, with 0 failures`.

**Grenzen:** Keine Anzeige, kein Modell, keine Settings. Keine Zahlen in den Anker-Konstanten
„verbessern“. **Stoppsignal:** Wenn ein Anker-Test oder der Farbton-Test nur mit anderen Ankerzahlen
oder anderem Mischraum grün wird – nicht raten, melden (mit den gemessenen Werten).

**Regeln:** siehe „Für alle Karten“; `Bands.swift` bleibt Foundation-only; jede neue Funktion mit
kurzem deutschem Warum-Kommentar (OKLab statt RGB: RGB-Mischung Grün/Rot wird trüb-bräunlich).

**Größe:** 3 Dateien, ≤ 35 Aufrufe.

---

## K2a – Modell: Laststufen, Tooltip, Punktstil, Temperatur aus

**Ziel:** Das Modell liefert je Tick die Farbstufen (mit Hysterese) und den Tooltip-Text, merkt sich
den Punktstil und schaltet die Temperatur für alle einmalig aus. Die alte Ampel (`dots`) läuft in
dieser Karte noch mit, damit das Programm zwischendurch baut.

**Ausführer:** `umsetzer` sonnet hoch

**Abnahme:** `swift build` ohne Fehler; `swift test --filter LoadDotTests` weiter grün; Diff-Stichprobe
der Funktion `updateMenuBar` und der Init-Zeilen um `showTemperature`.

**Dateien (Datei > 1 000 Zeilen – nur diese Anker bearbeiten):**
- geändert `Sources/Headroom/MonitorModel.swift`:
  - Bereich `struct DotColors` / `final class MenuBarState` (≈ Z. 95–155): `DotSteps` neu neben
    `DotColors`; in `MenuBarState` `steps` und `dotsTooltip` ergänzen (`dots` bleibt).
  - Bereich `@Published var visibleDots` … `func setDot` (≈ Z. 320–370): `dotStyle` ergänzen
    (`didSet { defaults.set(dotStyle.rawValue, forKey: "dotStyle") }`).
  - `private init()` (≈ Z. 483–530): nach `Self.adoptLegacySettings()` die Zeile
    `MenuBarDefaults.migrate(defaults)`; `dotStyle = DotStyle(rawValue: defaults.string(forKey: "dotStyle") ?? "") ?? .two`;
    `showTemperature = defaults.object(forKey: "showTemperature") as? Bool ?? false`.
  - `tickPressure()` Aufruf `updateMenuBar(ram: fresh.level)` (≈ Z. 657) → `updateMenuBar(sample: fresh)`.
  - Abschnitt `// MARK: Glättung und Bänder`, Funktion `updateMenuBar` (≈ Z. 754–770): neue Fassung,
    die **zusätzlich** zu `DotColors` die Stufen und den Tooltip setzt (siehe unten).
- nicht anfassen: `MenuBarController.swift`, `MenuBarImages.swift`, `SettingsView.swift`, `Bands.swift`,
  `MenuBarDots.swift`.

**Inhalt `updateMenuBar(sample:)`** (vier private `LoadStepTracker`-Felder `ramStep`, `cpuStep`,
`gpuStep`, `computeStep` neben `recentCPU`):
```
cpu     = Load.cpu(percent: displayCPU)
gpu     = Load.gpu(percent: displayGPU, available: self.gpu.available)
ram     = Load.ram(usedFraction: sample.usedPercent / 100, pressure: sample.level)
compute = Load.compute(cpu: cpu, gpu: gpu)
nextSteps = DotSteps(ram: ramStep.update(ram), cpu: cpuStep.update(cpu),
                     gpu: gpuStep.update(gpu), compute: computeStep.update(compute))
nextTip = DotTooltip.text(cpuPercent: displayCPU,
                          gpuPercent: self.gpu.available ? displayGPU : nil,
                          memoryPercent: sample.usedPercent, pressure: sample.level)
```
Zuweisen nur bei Änderung (`if menuBar.steps != nextSteps`, ebenso Tooltip). Die bisherige
`DotColors`-Berechnung mit `Band.level` bleibt in dieser Karte unverändert stehen.
Glättung: CPU/GPU sind schon über `Tuning.smoothingTicks` gemittelt (`displayCPU`/`displayGPU`);
RAM wird nicht zusätzlich geglättet (ändert sich langsam, die Stufen-Hysterese genügt) – als
Kommentar festhalten.

**Vorbild:** `updateBatteryReadout()` (Zuweisung nur bei Änderung) und `adoptLegacySettings()` (einmalige Migration) in derselben Datei.

**Lesepaket:** diese Kartendatei („Für alle Karten“, „Vertrag“, K2a); `Sources/Headroom/MonitorModel.swift`
nur Z. 95–160, 320–375, 455–530, 640–660, 725–800; `Sources/Headroom/MenuBarDots.swift`;
`Sources/Headroom/Bands.swift` ab `enum LoadColor`.

**Fertig wenn:** `swift build 2>&1 | tail -3` zeigt `Compiling`/`Build complete!` ohne `error:`, und
`swift test --filter LoadDotTests` endet mit `Executed 14 tests, with 0 failures`.

**Grenzen:** Nur die genannten Anker. `canHideDot`/`setDot`/`visibleDots` unverändert (gelten nur im
Drei-Punkte-Stil). **Stoppsignal:** Wenn `self.gpu` oder `sample.usedPercent` nicht so heißen bzw.
nicht erreichbar sind, oder der Init-Ablauf eine andere Reihenfolge erzwingt – nicht raten, melden.

**Regeln:** „Für alle Karten“; der Kommentar an `showTemperature` nennt den Nutzerentscheid
(Default aus, einmalige Migration für Bestehende).

**Größe:** 1 Datei, ≤ 25 Aufrufe.

---

## K2b – Menüleiste: zwei Punkte, Verlaufsfarben, Tooltip, Klickzonen

**Ziel:** Die Menüleiste zeigt im Stil `.two` zwei Punkte (Rechenleistung, RAM), im Stil `.three` die
bisherigen drei, beide in Verlaufsfarben; Tooltip und Bedienungshilfe nennen die Einzelwerte. Danach
wird die alte Ampel der Punkte entfernt.

**Ausführer:** `umsetzer` sonnet hoch

**Abnahme:** `swift build` fehlerfrei; `swift test --filter LoadDotTests` und
`swift test --filter DisplayLogicTests` grün; Diff-Stichprobe `MenuBarController.rebuildItem`,
`redraw(dots:)`/neuer Name, `metric(at:in:)`, `anchorScreenX(for:)`; `grep -n "DotColors" Sources` leer.

**Dateien:**
- geändert `Sources/Headroom/MenuBarImages.swift`: Abschnitt `// MARK: - Punkte` (`enum StatusDot`)
  nach Vertrag; `extension LoadColor { color(for:) }` direkt davor. Watt/Temperatur/Batterie unverändert.
- geändert `Sources/Headroom/MenuBarController.swift`: siehe unten.
- geändert `Sources/Headroom/MonitorModel.swift` **nur**: `struct DotColors` und `MenuBarState.dots`
  löschen, in `updateMenuBar(sample:)` die `DotColors`/`Band.level`-Zeilen löschen.
- nicht anfassen: `SettingsView.swift`, `Bands.swift`, `MenuBarDots.swift`, `HeadroomApp.swift`, Tests.

**Änderungen in `MenuBarController.swift`:**
- `activeMetrics` ersetzen durch `private var dotCells: [[Metric]]` =
  `DotLayout.cells(style: model.dotStyle, order: model.metricOrder, visible: model.visibleDots)`.
  Alle Verwender umstellen: `checkDotsItem`, `rebuildItem` (`length = cellWidth × dotCells.count`),
  `metric(at:in:)` (Index → Zelle → `DotLayout.metric(forCell:current: model.metric, cpu: model.displayCPU/100, gpu: model.gpu.available ? model.displayGPU/100 : nil)`),
  `anchorScreenX(for:)` (Index über `DotLayout.cellIndex`). `itemBlocks()` bleibt wie es ist.
- Zeichnen: Sink auf `model.menuBar.$steps` statt `$dots`; Bild = `StatusDot.image(for: dotCells.map(step))`
  mit `step([.cpu,.gpu]) = steps.compute`, `[.ram] = steps.ram`, `[.cpu] = steps.cpu`, `[.gpu] = steps.gpu`
  (private Hilfsfunktion im Controller). `level(of:in:)` und alte `accessibilityLabel(dots:metrics:)` entfallen.
- Tooltip: Sink auf `model.menuBar.$dotsTooltip` → `dotsItem?.button?.toolTip = text` und
  `setAccessibilityLabel("Headroom — " + text.replacingOccurrences(of: "\n", with: ", "))`;
  in `rebuildItem` beides einmal mit dem aktuellen Wert setzen. `scheduleDotsAccessibility` entfällt.
- Neuer Sink `model.$dotStyle.dropFirst()` → `DispatchQueue.main.async { rebuildItem(); TransientPanel.shared.updateArrow(anchorScreenX: anchorScreenX(for: model.metric)) }`
  (gleiches Muster wie `model.$metricOrder`).
- Log-Zeilen (`note(...)`) auf die Zellen umstellen (z. B. `cpu+gpu,ram`), Text Deutsch wie bisher.

**Gestaltung (fest):** Zellbreite `StatusDot.cellWidth = 13`, Durchmesser 9, senkrecht mittig – wie
heute. Abstand und Größe ändern sich nicht; nur die Anzahl (2 bzw. 1–3) und die Farbe. Grau =
`NSColor.tertiaryLabelColor`. Bild bleibt `isTemplate = false`. Cache-Schlüssel: Stufen
(`"n"` für nil) mit `-` verbunden + `MenuBarImages.cacheSuffix`; LRU über ein Array der Schlüssel,
beim Überschreiten von 64 den ältesten entfernen.

**Vorbild:** bestehender `StatusDot` (Zeichnung, Cache-Schlüssel) und der `model.$metricOrder`-Sink in `install()`.

**Lesepaket:** diese Kartendatei („Für alle Karten“, „Vertrag“, K2b); `Sources/Headroom/MenuBarController.swift`
(ganz, 755 Z.); `Sources/Headroom/MenuBarImages.swift` (ganz, 239 Z.); `Sources/Headroom/MonitorModel.swift`
nur Z. 95–160 und 725–800; `Sources/Headroom/MenuBarDots.swift`; `Sources/Headroom/Bands.swift` ab `enum LoadColor`;
`Sources/Headroom/HeadroomApp.swift` Z. 98–121.

**Fertig wenn:** `swift build` ohne `error:`; `swift test --filter LoadDotTests` →
`Executed 14 tests, with 0 failures`; `grep -rn "DotColors\|menuBar.dots" Sources/Headroom` liefert nichts.

**Grenzen:** Kein zweites Statusitem, keine Fern-Gruppe, kein Kürzel (M-N1). Watt-, Temperatur-,
Batterie-Items und `install()`-Reihenfolge unverändert. Klickverhalten (zweiter Klick schließt,
Rechtsklick = Menü) unverändert. **Stoppsignal:** Wenn der Pfeil (`TransientPanel.updateArrow`) oder
`adoptMenuBarArrangement` nur mit Änderungen außerhalb dieser Dateien weiter stimmt – nicht raten, melden.

**Regeln:** „Für alle Karten“; der Wachhund `checkDotsItem` darf das Item nie entfernen, solange
`dotCells` nicht leer ist (im Stil `.two` nie leer).

**Größe:** 3 Dateien, ≤ 45 Aufrufe.

---

## K3 – Settings: „Status dots“, Notizen, Temperatur

**Ziel:** In Settings → MENU BAR wählt man zwei oder drei Punkte; die Einzelschalter je Punkt gibt es
nur bei drei; die Notizen beschreiben die Verlaufsfarben statt der alten Schwellen.

**Ausführer:** `umsetzer` sonnet hoch

**Abnahme:** `swift build` fehlerfrei; Diff-Stichprobe der Gruppe `group("MENU BAR")`; Bild
`/tmp/headroom-mf1/shots/settings.png` aus dem Snapshot-Lauf (Befehl unten) ansehen.

**Dateien:** geändert nur `Sources/Headroom/SettingsView.swift` (Gruppe `group("MENU BAR")` und
`dotNote(for:)`). Nicht anfassen: alles andere.

**Gestaltung (fest, am Bestand):**
- Erste Zeile der Gruppe, vor den Punkt-Schaltern: `SettingRow(title: "Status dots", note: …, divider: true)`
  mit `Segments(options: [("Two", DotStyle.two), ("Three", DotStyle.three)], selection: $model.dotStyle, accent: accent)`.
  Note: `"Two dots: compute — the busier of processor and graphics — and memory. Three dots: processor, graphics and memory each on their own."`
- Der `ForEach` der Punkt-Schalter steht in `if model.dotStyle == .three { … }`; sonst unverändert.
- `dotNote(for:)`:
  - `.ram`: `"Used memory and the pressure macOS reports. It turns red only under critical pressure, not because memory is full."`
  - `.cpu`: `"Processor load across all cores. The colour runs from green at idle through amber at 60 % to red at full load."`
  - `.gpu`: `"Graphics load, on the same colour scale as the processor dot."`
- „Chip temperature“-Note: `"Two lines: the hottest processor core over the hottest spot of the graphics unit. Off unless you switch it on."`
- Keine `withAnimation` um den Stilwechsel außer der in `Segments` schon vorhandenen (die Seite liegt
  in einer `ScrollView` mit fester Höhe 580 – das Fenster ändert seine Größe nicht).

**Vorbild:** Zeile „Program list on open“ (`Segments` mit `SectionStart`) in derselben Datei.

**Lesepaket:** diese Kartendatei („Für alle Karten“, „Vertrag“, K3); `Sources/Headroom/SettingsView.swift`
Z. 1–140, 250–265, 338–426.

**Fertig wenn:** `swift build` ohne `error:`; dann
`mkdir -p /tmp/headroom-mf1/home && HOME=/tmp/headroom-mf1/home CFFIXED_USER_HOME=/tmp/headroom-mf1/home HEADROOM_SNAPSHOTS=/tmp/headroom-mf1/shots swift test --filter SnapshotTests/testRenderSurfaces`
endet mit `Executed 1 test, with 0 failures` und `/tmp/headroom-mf1/shots/settings.png` existiert.

**Grenzen:** Keine neuen Gruppen, keine Fern-Einstellungen. **Stoppsignal:** Wenn `model.dotStyle`
fehlt (K2a nicht gelaufen) – nicht nachbauen, melden.

**Regeln:** „Für alle Karten“; UI-Text Englisch, Farbe nur für Zustand – Bedienelemente bleiben neutral (`accent`).

**Größe:** 1 Datei, ≤ 15 Aufrufe.

---

## K4 – Snapshot der Punkte bei 0 / 0,3 / 0,6 / 0,8 / 1,0

**Ziel:** Sichtprüfung der Verlaufsfarben ohne laufende Menüleiste: die Punktbilder werden headless als PNG gerendert.

**Ausführer:** `handgriff` haiku hoch

**Aufrufgrenze:** 15. **Stand-Datei:** `/tmp/headroom-mf1/K4-stand.md` (nach jedem Schritt eine Zeile anhängen).

**Abnahme:** Bilder `/tmp/headroom-mf1/shots/dots-*.png` ansehen (Chat): Grün → Gelb → Rot ohne
Braunton, hell und dunkel lesbar; Rampe mit 32 sichtbar verschiedenen Stufen.

**Dateien:** geändert nur `Tests/HeadroomTests/SnapshotTests.swift` – neue Methode
`testRenderMenuBarDots` in `final class SnapshotTests`, nach `testRenderSurfaces`. Sonst nichts.

**Code (genau so einfügen):**
```swift
    /// Die Punkte der Menüleiste in Verlaufsfarben, hell und dunkel – ohne Modell, ohne Home.
    @MainActor
    func testRenderMenuBarDots() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let loads: [Double] = [0, 0.3, 0.6, 0.8, 1.0]
        for (name, dark) in [("dark", true), ("light", false)] {
            for load in loads {
                let step = LoadStep.step(for: load)
                try writeDots(StatusDot.image(for: [step, step]), dark: dark,
                              to: "\(output)/dots-\(name)-\(String(format: "%.1f", load)).png")
            }
            try writeDots(StatusDot.image(for: (0..<LoadStep.count).map { Optional($0) }), dark: dark,
                          to: "\(output)/dots-\(name)-ramp.png")
        }
    }

    /// Vierfach vergrößert auf Leistenhintergrund, damit man die Farbe beurteilen kann.
    @MainActor
    private func writeDots(_ image: NSImage, dark: Bool, to path: String) throws {
        let scale: CGFloat = 4
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            image.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path))
    }
```
Zusätzlich im Kopfkommentar der Klasse eine Zeile ergänzen:
`///     … swift test --filter SnapshotTests/testRenderMenuBarDots   (nur die Menüleisten-Punkte)`.

**Vorbild:** `testRenderSurfaces` und `render(_:name:into:)` in derselben Datei.

**Lesepaket:** diese Kartendatei (K4); `Tests/HeadroomTests/SnapshotTests.swift` (ganz, 81 Z.).

**Fertig wenn:**
`mkdir -p /tmp/headroom-mf1/home && HOME=/tmp/headroom-mf1/home CFFIXED_USER_HOME=/tmp/headroom-mf1/home HEADROOM_SNAPSHOTS=/tmp/headroom-mf1/shots swift test --filter SnapshotTests/testRenderMenuBarDots`
endet mit `Executed 1 test, with 0 failures`, und `ls /tmp/headroom-mf1/shots/dots-*.png | wc -l` ergibt `12`.

**Grenzen:** Nur diese Datei, nur diese Methode und die Kommentarzeile. **Stoppsignal:** Kompiliert
der Code nicht (z. B. `StatusDot.image(for:)` hat eine andere Signatur) – nicht umbauen, Fehlermeldung
in die Stand-Datei und melden.

**Regeln:** Kommentare Deutsch; Swift 5.9 (keine nachgestellten Kommas in Argumentlisten); nichts committen.

**Größe:** 1 Datei, ≤ 15 Aufrufe.

---

## K5 – Projektstand: Entscheidungen festhalten

**Ziel:** Die neuen Regeln stehen in `docs/PROJECT-STATE.md` §3, damit sie niemand still zurückdreht.

**Ausführer:** `handgriff` haiku hoch

**Aufrufgrenze:** 8. **Stand-Datei:** `/tmp/headroom-mf1/K5-stand.md`.

**Abnahme:** `git diff docs/PROJECT-STATE.md` – nur die drei Punkte unten, an der genannten Stelle.

**Dateien:** geändert nur `docs/PROJECT-STATE.md`, Abschnitt `### Colour discipline` (unter §3), am Ende
des Abschnitts anhängen. Nichts sonst.

**Text (genau so, Englisch wie der Rest der Datei):**
```markdown
- **Menu bar dots flow, they do not step** (M-F1). Colour comes from `LoadColor` (OKLab between
  the three traffic-light anchors at 0 / 0.6 / 1.0) in 32 steps with one step of hysteresis
  (`LoadStepTracker`). Mixing in RGB turns green-to-red muddy brown. Bright green means idle,
  bright red means full — nothing else. `Band.level` stays for notifications only.
- **Two dots by default: compute = max(CPU, GPU), and memory.** Memory turns red only through
  pressure, never through occupancy alone (100 % used = 0.8). "Three dots" keeps CPU, GPU and
  memory separate.
- **Chip temperature in the menu bar is off by default**, and existing installs were switched off
  once (`MenuBarDefaults.migrate`, key `migratedTemperatureOff`). Turning it back on sticks.
```

**Vorbild:** die vorhandenen Fettdruck-Spiegelstriche in `### Layout and animation`.

**Lesepaket:** `docs/PROJECT-STATE.md` Z. 64–125.

**Fertig wenn:** `grep -c "M-F1\|migratedTemperatureOff" docs/PROJECT-STATE.md` ergibt `2`.

**Grenzen:** Keine anderen Abschnitte, keine Umformulierung bestehender Zeilen. **Stoppsignal:** Gibt es
`### Colour discipline` nicht – melden.

**Regeln:** nichts committen.

**Größe:** 1 Datei, ≤ 8 Aufrufe.

---

## Abdeckung M-F1 („Fertig wenn“ aus §5)

| Punkt | Karte |
|---|---|
| `LoadColor` 0/0,6/1 exakt, monoton (Farbton), 32 Stufen | K1 |
| `load`: Engpass, fehlender Wert, Druckstufen | K1 |
| kein Flackern bei konstanter Last (Hysterese 1,5 Stufen / 3 Ticks) | K1 (Test), K2a (Verdrahtung) |
| zwei Punkte / drei Punkte, Klickzonen, Tooltip | K2b |
| Einstellung „Status dots“ | K2a (Speicher), K3 (Ansicht) |
| Temperatur Default aus + einmalige Migration | K1 (Funktion+Test), K2a (Aufruf), K3 (Text) |
| Snapshot 0/0,3/0,6/0,8/1,0 | K4 |
| Regeln festhalten | K5 |

Nicht in M-F1: Fern-Gruppe, Kürzel, ein Statusitem je Rechner mit Watt im selben Bild (M-N1);
Verlaufsfarbe für die Druckkurve im Diagramm (siehe Fragen im Rückgabebericht).
