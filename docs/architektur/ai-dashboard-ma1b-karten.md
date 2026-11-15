# M-A1b – Karten: AI-Item und Dashboard „This Mac“

Quelle: `docs/architektur/ai-dashboard.md` §2 (E6–E9), §3, §4 „M-A1b“, §5; `docs/CONCEPT-AI-DASHBOARD.md`
§2.1–2.4, §3, §5; `docs/CONCEPT-AGENT-LITE.md` §3. Stand des Codes: Commit `70afa13` (M-A1a samt Fix F1 drin:
`AgentSampler`, `AgentClassifier`, `showAIItem`, `// MARK: Agenten` in `MonitorModel.swift`).

## Reihenfolge

```
K1 (Metric.agents, AI-Item, Klickweg, Takt) ──► K2a (Layout-Logik, Modellzustand) ──► K2b (AgentsView, Snapshots) ──► K5 (Quit „left running“) ──► Z (zweitblick auf K5)
K1 ──► K3 (Settings, Explanation)          parallel zu K2a/K2b/K5 (getrennte Dateien)
K4 (Abbau HeadroomAgents)                  jederzeit, parallel zu allem (getrennte Dateien)
```
- **Nacheinander:** K1 → K2a → K2b → K5 → Z. Jede braucht Typen oder Dateien der vorigen
  (`MonitorModel.swift` ändern K1, K2a, K5; `AgentsView.swift` K2b, K5).
- **Parallel möglich:** K3 (nur `SettingsView.swift`, `ExplanationView.swift`; braucht K1, weil K1 in
  `SettingsView.swift` einen `switch` ergänzt) und K4 (nur `Package.swift`, `build.sh`,
  `Sources/HeadroomAgents/`, `docs/architektur/ueberblick.md`).
- **Rechenlast:** alle Karten bauen im selben `.build` (SwiftPM sperrt). Nie zwei `swift build`/`swift test`
  gleichzeitig. Scheitert ein Build an einer Datei **außerhalb** der eigenen Karte (paralleler Kollege
  mitten in der Arbeit): diese Datei nicht anfassen, 2 Minuten warten, neu bauen; nach dem dritten Mal melden.
- K2 aus den Kartenhinweisen ist wegen der Größe in **K2a** (Logik, testbar ohne Oberfläche) und **K2b**
  (Ansicht) geteilt. Abnahme „30 s ohne Sprung“ liegt als Zustandstest in K2a und als Höhentest in K2b.
- Zwischenstand nach K1 (gewollt): Klick auf „AI“ öffnet die Blase mit der alten Oberfläche und leerer
  Liste, Titel „AI agents“. K2b ersetzt das durch das Dashboard.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Nicht anfassen:** `Sources/Headroom/ProcessScanner.swift`, `Notifier.swift`, der Abschnitt
  `// MARK: Beenden` in `MonitorModel.swift` (Beenden-Pfad), `Codex Image *.png`. Nichts committen.
  Plan §5: Will eine Karte `ProcessScanner` oder den Beenden-Pfad ändern → anhalten, melden.
- **Große Dateien** (`MonitorModel.swift` 1 388 Z., `NebulaView.swift` 2 240 Z.): nur die genannten Anker
  und Bereiche lesen und ändern, nie ganz lesen.
- **E4 Namensgleichheit:** Headroom hat eigene `ProcessIdentity` und `ByteFormat`. In jeder Datei mit
  `import ProcessCore` heißt der ProcessCore-Typ **immer** `ProcessCore.ProcessIdentity`; den Headroom-Typ
  dort nicht beim Namen nennen (Typ aus dem Zusammenhang ableiten lassen, z. B. `.init(pid:startedAtMicroseconds:)`).
- **Prozent (Plan §3, E7):** jede Prozentanzeige über `Share.percent(cpuPercent:cores:)` bzw.
  `AgentChat.compute(cores:)`, formatiert mit `Share.label` (ganzzahlig, „<1 %“). Speicher 1024er-Basis
  (`ByteFormat.compact` → „1.0 GB“, „530 MB“).
- **Texte aus fremden Quellen** (Titel, Projektname, Pfade, Prozessnamen) nur über `AgentText.clean`
  anzeigen; `AgentProject.path` nie roh (Review M-A1a, Befund 6).
- **Kein Springen (PROJECT-STATE §3):** jede Höhenänderung hängt an einem Modellzustand, der in **beiden**
  Watch-Listen steht (`TransientPanel.watchContentSize`, `FloatingWindow` gleichnamig); keine Animation bei
  Höhenänderung; Balken ändern nie Breite/Höhe beim Überfahren; Zahlen `monospacedDigit`.
- **Farben:** Zustand = Ampel (`LoadColor`), Menge = Weiß abgestuft (`Nebula.ink/body/mute`), Warnung =
  `Nebula.alert`. Keine neuen Farben, keine Icons in Zeilen.
- App-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*).
- Swift 5.9-Sprachmodus: keine nachgestellten Kommas in Argumentlisten, kein `if`/`switch` als Ausdruck,
  keine Swift-6-Mittel. Tests nie mit `UserDefaults.standard`, nie `MonitorModel.shared` (außer Snapshot-Tests).
- Testlauf im Repo-Wurzelordner `/Users/gab/Documents/LLM/Ram Monitor Mac`, Pfad in Anführungszeichen.

## Vertrag (gilt für K1, K2a, K2b, K5 – Namen und Signaturen genau so)

**`Sources/Headroom/MonitorModel.swift`**
```swift
enum Metric: String, CaseIterable, Identifiable {
    case ram, cpu, gpu, energy, battery, thermal, agents          // K1: agents hinten; label "AI"
    /// Alle Ansichten mit Segment im Fenster – ohne .agents (das Dashboard hat kein Segment). K1.
    static let windowMetrics: [Metric]
    /// Gespeicherte Reihenfolge prüfen: Unbekanntes, Doppeltes und "agents" fallen weg,
    /// fehlende windowMetrics kommen hinten an. K1.
    static func sanitizedOrder(_ stored: [String]) -> [Metric]
}

final class MenuBarState {   // bestehend
    @Published fileprivate(set) var aiBusy: Int?                   // K1: busy-Zahl fürs AI-Item; nil = keine Messung
}

final class MonitorModel {   // bestehend, Ergänzungen
    // K1, in // MARK: Agenten
    static func agentsDashboardVisible(surfaceOpen: Bool, metric: Metric, page: Page) -> Bool  // surfaceOpen && metric == .agents && page == .main
    private func syncAgentsDashboard()                              // ruft agentsDashboardOpened/Closed bei Wechsel
    private func applyAgents(summary: AgentSummary?, report: AgentReport?)  // einzige Stelle, die agentSummary/agentReport/menuBar.aiBusy setzt
    // K2a
    @Published var agentSort: AgentSort                             // UserDefaults "agentSort", Default .memory
    @Published private(set) var agentReserve = AgentsReserve()      // nur wachsen; beim Schließen zurück auf AgentsReserve()
    // K5
    @Published private(set) var armedLeftRunning: String?           // AgentChat.id der scharfgeschalteten Zeile
    func quitLeftRunning(_ chat: AgentChat)
}
```

**`Sources/Headroom/AgentsLayout.swift`** (K2a, neu, `import Foundation`, ohne SwiftUI):
```swift
enum AgentSort: String, CaseIterable { case memory, compute }

struct AgentMore: Equatable { let count: Int; let footprint: UInt64; let cpuPercent: Double }

struct AgentRowsPlan: Equatable { let rows: [AgentChat]; let more: AgentMore? }

/// Reservierte Höhe eines Abschnitts. Wächst, solange das Dashboard offen ist, nie zurück.
struct AgentsReserve: Equatable {
    var rows: Int = 0          // Zeilen-Plätze à 28 pt (Chat-Zeilen + "+ n more" + "No agents running"/leer)
    var appsLine = false       // Zeile "Apps: …" (22 pt) einmal gezeigt → bleibt
    func grown(to needed: AgentsReserve) -> AgentsReserve   // rows = max, appsLine = oder
}

enum AgentsLayout {
    static let maxRows = 8
    /// memory: footprint absteigend; compute: cpuPercent absteigend. Gleichstand: label(main) mit
    /// localizedStandardCompare aufsteigend, dann id aufsteigend.
    static func sorted(_ chats: [AgentChat], by sort: AgentSort) -> [AgentChat]
    /// frozen nil → sorted. Sonst: ids aus frozen in deren Reihenfolge (nur noch vorhandene),
    /// danach neue Chats in sortierter Reihenfolge.
    static func ordered(_ chats: [AgentChat], by sort: AgentSort, frozen: [String]?) -> [AgentChat]
    /// Erste maxRows aus ordered; Rest summiert in more (nil, wenn kein Rest).
    static func plan(_ chats: [AgentChat], by sort: AgentSort, frozen: [String]?) -> AgentRowsPlan
    /// report nil → rows 1 (leere Zeile), chats leer → rows 1 ("No agents running"),
    /// sonst plan.rows.count + (more != nil ? 1 : 0). appsLine = report.apps Summe footprint > 0.
    static func needed(for report: AgentReport?) -> AgentsReserve
    /// main: "<Projekt> · <Titel>"; ohne Projekt oder Titel == Projektname: nur Titel.
    /// tool: "Codex" für .chat(.codex), "agy" für .chat(.agy), sonst nil.
    static func label(_ chat: AgentChat) -> (main: String, tool: String?)
    /// "11.2 / 16 GB": used mit einer, total ohne Nachkommastelle, 1024er-Basis, en_US_POSIX.
    static func memoryHeader(used: UInt64, total: UInt64) -> String
}
```

**`Sources/Headroom/AgentsView.swift`** (K2b, neu, `import SwiftUI`):
```swift
/// Ein Rechner-Abschnitt. Die Ansicht nimmt eine Liste davon (M-N1 hängt mbp an, Plan §4).
struct AgentHostSection: Identifiable, Equatable {
    let id: String              // "local"
    let name: String            // "This Mac"
    let isLocal: Bool           // nur lokal gibt es Quit an „left running“
    let ramStep: Int?           // LoadStep, nil → grauer Punkt
    let computeStep: Int?
    let computePercent: Double? // max(CPU, GPU) 0–100; nil → "—"
    let usedBytes: UInt64?
    let totalBytes: UInt64?
    let watts: Int?             // System gesamt; nil → kein Wert
    let cores: Int
    let report: AgentReport?    // nil → erste Antwort steht aus
}

/// Rein, ohne Modell – für Snapshots und den Höhentest.
struct AgentsDashboard: View {
    let sections: [AgentHostSection]
    let sort: AgentSort
    let reserve: AgentsReserve
    var armedID: String? = nil
    var onSort: (AgentSort) -> Void = { _ in }
    var onQuit: ((AgentChat) -> Void)? = nil      // nil → kein Quit-Knopf (bis K5)
    var onSettings: () -> Void = {}
    var onExplain: () -> Void = {}
}

/// Hängt AgentsDashboard ans Modell.
struct AgentsView: View {
    @ObservedObject var model: MonitorModel
    let explain: () -> Void
}
```

**`Sources/Headroom/LeftRunningQuit.swift`** (K5, neu, `import Foundation`, `import ProcessCore`):
```swift
enum LeftRunningQuit {
    enum Refusal: Equatable { case notLeftRunning, protectedPID, gone, restarted, foreignUser, partOfAgent, noLongerLeftRunning }
    enum Verdict: Equatable { case quit(ProcessEntry), refuse(Refusal) }
    /// Adapter E8: Startzeit-µs 1:1, killable = (uid == ownUID). Keine Änderung am Beenden-Pfad.
    static func entry(from snapshot: ProcessSnapshot, ownUID: uid_t) -> ProcessEntry
    static func check(_ chat: AgentChat, fresh: AgentReport, processes: [ProcessSnapshot], ownUID: uid_t) -> Verdict
    /// Zwei Klicks auf dieselbe Zeile innerhalb von Tuning.forceArmWindow (30 s) = bestätigt.
    struct Arming: Equatable {
        private(set) var id: String?
        private(set) var at: Date?
        /// true = zweiter Klick, bestätigt (Zustand danach leer). false = jetzt scharfgeschaltet.
        mutating func press(id: String, now: Date) -> Bool
        mutating func reset()
    }
}
```
**`Sources/Headroom/AgentSampler.swift`** (K5, Ergänzung):
```swift
/// Wie run(keepReport: true), liefert zusätzlich die frischen Prozesse (mit cwd) für die Quit-Prüfung.
func runForQuit() -> (summary: AgentSummary, report: AgentReport, processes: [ProcessSnapshot])
```

---

## K1 – `Metric.agents`, AI-Item, Klickweg, Takt beim Start

**Ziel:** Ein eigenes Menüleisten-Item „AI n“ (DASH §2.1) öffnet die Blase mit `metric = .agents`; die
Agentenmessung läuft ab Programmstart, solange das Item an ist. Das Dashboard gilt als offen, wenn die
Blase steht, `metric == .agents` und `page == .main` – daran hängt der 3-s-Takt.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts.

**Abnahme:** `swift test --filter AgentsItemTests`; Diff-Stichprobe `MenuBarController.swift` (AI-Item wird
als **letztes** Item angelegt, nicht in `itemBlocks`); `grep -n "agents" Sources/Headroom/NebulaView.swift`
zeigt nur Switch-Arme und `sectionTitle`; Diff `// MARK: Beenden` leer.

**Dateien:**
- geändert `Sources/Headroom/MonitorModel.swift` – nur diese Anker:
  - `enum Metric` (≈ Z. 11): `case agents` hinten; `label`: `.agents` → `"AI"`; `windowMetrics`,
    `sanitizedOrder` laut Vertrag (Kommentar: das Dashboard ist kein Segment – sieben Segmente passen nicht
    in 384 pt, und `metricOrder` steuert auch die Punkte).
  - `final class MenuBarState` (≈ Z. 146): `@Published fileprivate(set) var aiBusy: Int?`.
  - `@Published var page` (≈ Z. 179): `{ didSet { syncAgentsDashboard() } }`.
  - `@Published var metric` `didSet` (≈ Z. 182): am Ende `syncAgentsDashboard()`.
  - `private init()` Reihenfolge (≈ Z. 518–525): die Schleife samt `metricOrder = order + Metric.allCases…`
    ersetzen durch `metricOrder = Metric.sanitizedOrder(defaults.array(forKey: "metricOrder") as? [String] ?? [])`;
    der Kommentar darüber bleibt sinngemäß.
  - `start()` (≈ Z. 555): als letzte Zeile `updateAgentCadence()` (in M-A1a bewusst weggelassen; jetzt ist
    das Item sichtbar).
  - `popoverOpened()` nach `updateThermalTrace()` und `popoverClosed()` nach `radar.flush()`: `syncAgentsDashboard()`.
  - `visibleGroups` (≈ Z. 1090): `.agents` in den Arm `.gpu, .energy, .battery, .thermal`.
  - `// MARK: Agenten`: `agentsDashboardVisible`, `syncAgentsDashboard`, `applyAgents` laut Vertrag.
    `syncAgentsDashboard`: `let visible = Self.agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric: metric, page: page)`;
    `visible != agentsDashboardOpen` → `agentsDashboardOpened()` bzw. `agentsDashboardClosed()`.
    `applyAgents`: nur bei `!=` zuweisen: `agentSummary`, `agentReport`, `menuBar.aiBusy = summary?.busyCount`.
    `tickAgents` und der `.off`-Zweig von `updateAgentCadence` (`applyAgents(summary: nil, report: nil)`)
    gehen über `applyAgents`; `agentsDashboardClosed` setzt `agentReport` weiter auf nil (über `applyAgents(summary: agentSummary, report: nil)`).
- geändert `Sources/Headroom/MenuBarController.swift`:
  - `private var aiItem: NSStatusItem?`, `aiItemInstallationAllowed`.
  - `install()`: nach dem Block für `rebuildItem()` (1,05 s) ein weiterer `asyncAfter(1.4)`:
    `aiItemInstallationAllowed = true; rebuildAIItem()`. **Als letztes anlegen** – AppKit merkt sich
    Positionen nach Reihenfolge der Entstehung (Kommentar an `makeItem`); die vier bestehenden behalten so
    ihre Plätze, und das neue Item erscheint links der Punkte.
  - Beobachter wie bei `showWatts`/`watts`: `model.$showAIItem` (dropFirst, `DispatchQueue.main.async` →
    `rebuildAIItem()`), `model.menuBar.$aiBusy` (dropFirst → `redrawAI(_:)`).
  - neuer Abschnitt `// MARK: AI-Item` nach `// MARK: Batterie-Item`: `rebuildAIItem()` (Item anlegen,
    wenn nil – **immer**, auch bei `showAIItem == false`, dann unsichtbar –, `makeItem(named: "ai", length: AIItemImage.width)`,
    Ziel/Aktion `aiClicked`, `sendAction(on: [.leftMouseUp, .rightMouseUp])`), `redrawAI(_ busy: Int?)`
    (`guard aiItemInstallationAllowed || aiItem != nil`; `setItem(item, visible: model.showAIItem)`; Bild
    `AIItemImage.image(busy:)`; `button.setAccessibilityLabel("Headroom — \(n) AI chats working")` bzw.
    `"Headroom — AI agents"` ohne Zahl; `button.toolTip` = derselbe Text ohne „Headroom — “),
    `@objc aiClicked()` (Rechtsklick/Ctrl → `showMenu(on: aiItem)`, sonst `select(metric: .agents)`).
  - `isStatusWindow`: `aiItem` in die Liste (der Pfeil folgt beim ⌘-Ziehen).
  - `itemFor`: `case .agents: return aiItem`. `itemBlocks()` **nicht** ändern (das AI-Item ist kein Segment).
- geändert `Sources/Headroom/MenuBarImages.swift`: neu `@MainActor enum AIItemImage` nach `enum BatteryImage`:
  `nonisolated static func text(busy: Int?) -> String` (nil/≤ 0 → `"AI"`; 1…99 → `"AI n"`; > 99 → `"AI 99"`),
  `static let width: CGFloat` = `ceil(MenuBarImages.width(of: "AI 88", …))` + 2, `static func image(busy: Int?) -> NSImage`
  – Schrift `MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)` (Tabellenziffern wie die Watt-Zahlen),
  schwarz gezeichnet, `isTemplate = true` (neutral, färbt AppKit), **linksbündig** in fester Breite `width`,
  senkrecht wie `BatteryImage`. Kein Bildspeicher (Kommentar wie `WattsImage`).
- geändert `Sources/Headroom/NebulaView.swift` (nur Anker): `sectionTitle` → `case .agents: return "AI agents"`;
  in den erschöpfenden `switch model.metric`/`switch metric` (≈ Z. 383, 585, 683, 1218) `.agents` in den Arm
  von `.gpu` aufnehmen (`case .gpu, .agents:`); `private struct ShareBar` → `struct ShareBar` (K2b nutzt ihn).
- geändert `Sources/Headroom/ActivityMonitorLink.swift`: `case .gpu, .thermal, .agents: return nil`.
- geändert `Sources/Headroom/SettingsView.swift`: nur `dotNote(for:)` → `case .energy, .battery, .thermal, .agents: return ""`.
- neu `Tests/HeadroomTests/AgentsItemTests.swift` (zuerst schreiben, rot laufen lassen).
- nicht anfassen: `PopoverView.swift`, `TransientPanel.swift`, `FloatingWindow.swift`, `AgentSampler.swift`,
  `// MARK: Beenden`, übrige Tests.

**Vorbild:** Watt-Item in `MenuBarController.swift` (`rebuildWattsItem`, `redrawWatts`, `wattsClicked`);
`BatteryImage` in `MenuBarImages.swift`; Tests `Tests/HeadroomTests/ShareTests.swift`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1); `MenuBarController.swift` Z. 1–60, 117–145,
196–215, 318–322, 371–432, 497–620, 668–762; `MenuBarImages.swift` Z. 30–80, 160–272; `MonitorModel.swift`
Z. 1–30, 140–190, 345–356, 415–430, 505–530, 553–585, 963–1030, 1071–1110; `ActivityMonitorLink.swift`;
`SettingsView.swift` Z. 268–280; `NebulaView.swift` nur die Zeilen, die `grep -n "switch model.metric\|switch metric\|private struct ShareBar"` nennt (je ±12 Zeilen).

**Tests zuerst – `AgentsItemTests`** (4 Tests):
- `testItemText`: nil → „AI“, 0 → „AI“, 3 → „AI 3“, 12 → „AI 12“, 120 → „AI 99“.
- `testItemWidthHoldsTwoDigits` (`@MainActor`): `AIItemImage.image(busy: b).size.width == AIItemImage.width`
  für b ∈ {nil, 1, 88, 120}.
- `testDashboardIsNotASegment`: `Metric.windowMetrics` == `[.ram, .cpu, .gpu, .energy, .battery, .thermal]`;
  `sanitizedOrder(["agents", "cpu", "cpu", "bogus", "ram"])` == `[.cpu, .ram, .gpu, .energy, .battery, .thermal]`;
  `sanitizedOrder([])` == `windowMetrics`.
- `testDashboardVisibility`: nur `(true, .agents, .main)` → true; `(false, .agents, .main)`, `(true, .ram, .main)`,
  `(true, .agents, .settings)` → false.

**Fertig wenn:** `swift test --filter AgentsItemTests` → `Executed 4 tests, with 0 failures`; `swift test`
gesamt ohne Fehler; `swift build` → `Build complete!`.

**Grenzen:** Keine Dashboard-Ansicht (K2b), keine Settings-Zeile (K3). `itemBlocks`/`adoptMenuBarArrangement`
unverändert. **Stoppsignal:** Das AI-Item lässt sich nur mit eigenem `autosaveName` oder durch Umstellen der
Anlage-Reihenfolge der bestehenden Items stabil platzieren, oder ein `switch` braucht mehr als einen
zusätzlichen Arm → nicht raten, melden.

**Regeln:** „Für alle Karten“; Item-Farbe immer neutral (Vorlagenbild); keine Animation; Takt fest (DASH §5).

**Größe:** 7 Dateien, davon 4 mit je 1–3 Zeilen; ≤ 45 Aufrufe.

---

## K2a – Layout-Logik und Modellzustand (Sortierung, nur wachsen, eingefrorene Reihenfolge)

**Ziel:** Alles, was über Höhe und Reihenfolge entscheidet, als reine, getestete Funktionen plus der
Modellzustand dazu – damit die Ansicht (K2b) nur noch zeichnet. Belegt „30 s offen ohne Höhen- oder
Reihenfolgesprung“ als Zustandstest.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1.

**Abnahme:** `swift test --filter AgentsLayoutTests`; Diff-Stichprobe `TransientPanel.swift` und
`FloatingWindow.swift` (je genau eine Zeile `model.$agentReserve…` in der Watch-Liste).

**Dateien:**
- neu `Sources/Headroom/AgentsLayout.swift` (Vertrag), `Tests/HeadroomTests/AgentsLayoutTests.swift` (zuerst, rot).
- geändert `Sources/Headroom/MonitorModel.swift`: nach `showAIItem` `@Published var agentSort: AgentSort`
  (`didSet` → `defaults.set(agentSort.rawValue, forKey: "agentSort")`), in `private init()` nach `showAIItem`
  laden (`AgentSort(rawValue: …) ?? .memory`); nach `agentReport` `@Published private(set) var agentReserve = AgentsReserve()`;
  in `applyAgents`: ist das Dashboard offen, `let next = agentReserve.grown(to: AgentsLayout.needed(for: report))`,
  bei `!=` zuweisen; `agentsDashboardOpened()` setzt vor dem ersten Lauf `agentReserve = AgentsReserve()`,
  `agentsDashboardClosed()` ebenso danach.
- geändert `Sources/Headroom/TransientPanel.swift` `watchContentSize(of:)` und `Sources/Headroom/FloatingWindow.swift`
  (gleichnamige Liste, ≈ Z. 158): je `model.$agentReserve.map { _ in () }.eraseToAnyPublisher()` anhängen.
- nicht anfassen: Ansichten, `MenuBarController.swift`, `// MARK: Beenden`.

**Vorbild:** `orderedGroups` in `NebulaView.swift` (`ProgramList`, eingefrorene Reihenfolge: Bekanntes an
alter Stelle, Neues hinten); `AgentClassifierTests` (Aufbau fester Listen).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K2a); `AgentClassifier.swift` Z. 1–70 (Typen);
`AgentSessions.swift` nur `enum AgentText`; `Bands.swift` Z. 88–106 (`Share`); `NebulaView.swift` Z. 1192–1215;
`MonitorModel.swift` Z. 212–220, 345–360, 505–535, 963–1040 (Stand nach K1); `TransientPanel.swift` Z. 195–225;
`FloatingWindow.swift` Z. 150–175.

**Tests zuerst – `AgentsLayoutTests`** (8 Tests; Chats direkt bauen, Hilfsfunktion
`chat(_ id:, project:, title:, kind:, mib:, cpu:)`):
- `testSortMemoryAndCompute`: A 300 MiB/10 %, B 500/5, C 100/80 → memory [B, A, C], compute [C, A, B].
- `testTieBreaksByLabelThenId`: gleicher footprint, Labels „Shooter · b“, „Shooter · a“, „Alpha“ →
  „Alpha“, „Shooter · a“, „Shooter · b“; gleiche Labels → id aufsteigend.
- `testPlanCapsAtEightWithMore`: 12 Chats je 10·i MiB, cpu i → 8 Zeilen, `more` = count 4, footprint und
  cpuPercent = Summe der 4 kleinsten; 8 Chats → `more == nil`.
- `testLabelAndToolSuffix`: Claude mit Projekt Shooter, Titel „Physics tuning“ → („Shooter · Physics tuning“, nil);
  Codex Projekt Shooter, Titel „Shooter“ → („Shooter“, „Codex“); agy ohne Projekt, Titel „Antigravity“ →
  („Antigravity“, „agy“); leftRunning Projekt Shooter, Titel „left running: node“ → („Shooter · left running: node“, nil).
- `testNeededRows`: report nil → (1, false); leer → (1, false); 3 Chats + App 300 MiB → (3, true); 12 Chats → (9, …).
- `testReserveOnlyGrowsOverThirtySeconds`: 10 Takte à 3 s mit Chat-Zahlen [3, 5, 2, 12, 0, 4, 9, 1, 8, 3] und
  Apps abwechselnd an/aus; `reserve = reserve.grown(to: needed)` → rows-Folge [3, 5, 5, 9, 9, 9, 9, 9, 9, 9],
  appsLine ab dem ersten „an“ immer true; Folge nie fallend.
- `testFrozenOrderHoldsWhilePointerInside`: Takt 1 sortiert [A, B, C, D] → frozen; in Takt 2–10 ändern sich die
  Werte so, dass sortiert [D, C, B, A] wäre → `ordered(…, frozen:)` bleibt [A, B, C, D]; in Takt 5 kommt E dazu
  → [A, B, C, D, E]; in Takt 7 fällt B weg → [A, C, D, E].
- `testMemoryHeader`: `memoryHeader(used: 11.2 GiB, total: 16 GiB)` == „11.2 / 16 GB“; (512 MiB, 8 GiB) → „0.5 / 8 GB“.

**Fertig wenn:** `swift test --filter AgentsLayoutTests` → `Executed 8 tests, with 0 failures`;
`swift test` gesamt ohne Fehler; `swift build` → `Build complete!`.

**Grenzen:** Keine SwiftUI in `AgentsLayout.swift`. Kein `screenListCeiling` (größte Höhe ≈ 411 pt: 18 + 34 + 1 +
34 + 9 × 28 + 22 + 40 + 10 – passt auf jeden Bildschirm). **Stoppsignal:** `applyAgents` aus K1 fehlt oder
setzt die Werte an mehreren Stellen; ein Test verlangt eine Abweichung vom Vertrag → nicht raten, melden.

**Regeln:** „Für alle Karten“; Sortierung absteigend, Gleichstand nach Name (DASH §2.2); höchstens 8 Zeilen.

**Größe:** 5 Dateien, ≤ 40 Aufrufe.

---

## K2b – `AgentsView` und Snapshots

**Ziel:** Die Ansicht DASH §2.2 für „This Mac“ in eigener Datei (E9), nimmt eine Liste von Rechnern entgegen,
zeigt die Zustände §2.4 lokal. Snapshots für die Sichtprüfung, ein Höhentest belegt „kein Springen“.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K2a.

**Abnahme:** `swift test --filter AgentsViewTests`; Snapshots (Befehl unten) – Chat sieht die PNG-Dateien
`agents-empty`, `agents-pending`, `agents-3`, `agents-12-memory`, `agents-12-compute`, `agents-left-running` an
(Spalten bündig, „+ 4 more“, Balken, keine Zahl > 100 %); Diff `PopoverView.swift` (nur der `.main`-Zweig).

**Dateien:**
- neu `Sources/Headroom/AgentsView.swift` (`AgentHostSection`, `AgentsDashboard`, `AgentsView` laut Vertrag).
- neu `Tests/HeadroomTests/AgentsViewTests.swift`.
- geändert `Sources/Headroom/PopoverView.swift`: Zweig `.main` → `if model.metric == .agents { AgentsView(model: model, explain: { model.page = .explanation }) } else { NebulaSurface(…) }`.
- geändert `Tests/HeadroomTests/SnapshotTests.swift`: neuer Test `testRenderAgentsDashboard` (braucht nur
  `HEADROOM_SNAPSHOTS`, kein Modell, wie `testRenderMenuBarDots`; nutzt das vorhandene `render`).
- nicht anfassen: `NebulaView.swift` (ShareBar ist seit K1 intern), Modell, `MenuBarController.swift`.

**Aussehen (fest; Abstände innerhalb der Höhen frei nur, wo „frei“ steht):**
- Ganzes: `VStack(spacing: 0)`, Breite 384, Rand waagrecht 18, oben 18, unten 10; Grund kommt aus `PopoverView`
  (`Nebula.void`), kein Aurora, kein Diagramm, keine Icons außer im Fuß.
- **Kopf 34 pt:** links `Text("AI agents")` 13 pt semibold `Nebula.ink`; rechts `Text("Sort")` 10 pt `Nebula.mute`,
  6 pt Abstand, Umschalter „Memory“ | „Compute“: Kapsel `Color.white.opacity(0.06)`, Innenrand 2; je Segment
  `Button` (plain) Text 11 pt medium, Rand waagrecht 8, senkrecht 3; gewählt `Nebula.ink` auf `Capsule` mit
  `Color.white.opacity(0.14)`, sonst `Nebula.body`. Ohne Animation. Danach Linie 1 pt `Nebula.hair`.
- **Rechner-Kopf 34 pt** (je Abschnitt): `HStack(spacing: 8)`: Name 12 pt semibold `Nebula.ink`, Breite 92
  links, `lineLimit(1)`; zwei Kreise ⌀ 7 pt, Abstand 3, Farbe `LoadColor.rgb(for: LoadStep.load(of: step), dark: true)`
  (nil → `Color.white.opacity(0.2)`), links RAM, rechts Compute; `Share.label(computePercent)` 11 pt
  `monospacedDigit` `Nebula.body`, Breite 40 rechtsbündig; `AgentsLayout.memoryHeader` 11 pt
  `monospacedDigit` `Nebula.body`; `Spacer`; Watt „33 W“ 11 pt `monospacedDigit` `Nebula.body`.
  Fehlender Wert → „—“. Erste Antwort aus (`report == nil`) → alle Zahlen „—“.
- **Chat-Zeile 28 pt:** Hintergrund `ShareBar(share:, tone: .white)` Höhe 24, mittig; Anteil = sortierter Wert
  am Rechner (Memory: `footprint / totalBytes`; Compute: `compute(cores:) / 100`). Darüber `HStack(spacing: 6)`,
  Innenrand waagrecht 6: Zeichen 10 pt, Breite 10 – `●` busy (`Nebula.ink`), `○` idle (`Nebula.body`),
  `◦` left running (`Nebula.body`), kein Zeichen bei `status == nil` und nicht left running;
  Titel `label.main` 12 pt `Nebula.ink`, `lineLimit(1)`, `truncationMode(.tail)`, danach `" · " + tool` in
  `Nebula.mute` (als verkettetes `Text`); Quit-Platz (nur K5, siehe dort); RAM `ByteFormat.compact` 11 pt
  `monospacedDigit` `Nebula.body`, Spalte 64 rechtsbündig; Compute `Share.label(chat.compute(cores:))`, Spalte
  44 rechtsbündig; `cpuMeasured == false` → „—“. Tooltip der Zeile: `AgentText.clean(project.path)`, ohne Projekt keiner.
- **„+ n more“ 28 pt:** ohne Balken, Zeichenplatz leer, `Text("+ \(n) more")` 12 pt `Nebula.body`, Summen in
  denselben Spalten. Nicht aufklappbar.
- **Leere Plätze:** bis `reserve.rows` mit leeren 28-pt-Zeilen auffüllen (frei gewordene Zeilen bleiben leer).
  `report != nil`, keine Chats → erste Zeile `Text("No agents running")` 12 pt `Nebula.mute`.
- **Apps 22 pt:** nur wenn `reserve.appsLine`; Text `"Apps: " + Namen mit ByteFormat.compact, getrennt " · "`,
  10 pt `Nebula.mute`, Einzug 16, `lineLimit(1)`; Apps mit 0 Byte weglassen; keine → Zeile leer (Höhe bleibt).
- Zwischen Abschnitten Linie 1 pt `Nebula.hair` (heute nur einer).
- **Fuß 40 pt fest:** Linie 1 pt `Nebula.hair` oben; `Text("Routing: not set up")` 11 pt `Nebula.mute`
  (Zustand DASH §2.4 „kein Fernrechner“, bis M-R1); rechts Knöpfe `gearshape` (→ `onSettings`) und
  `questionmark.circle` (→ `onExplain`) wie `icon(_:tint:action:)` in `Footer` (`NebulaView.swift`):
  12 pt, `Nebula.body`, Rahmen 20 × 20, Abstand 14, `.buttonStyle(.plain)`.
- **Eingefroren:** `@State private var frozenOrder: [String]?` in `AgentsDashboard` – `.onHover` über dem
  Zeilenblock setzt die ids der aktuellen Zeilen bzw. nil (wie `ProgramList`); `onChange(of: sort)` → nil.
  Zeilen aus `AgentsLayout.plan(report.chats, by: sort, frozen: frozenOrder)`. Nicht `frozenOrder` aus
  `NebulaView` wiederverwenden.
- `AgentsView` baut einen Abschnitt `AgentHostSection(id: "local", name: "This Mac", isLocal: true,
  ramStep: model.menuBar.steps.ram, computeStep: model.menuBar.steps.compute, computePercent: max(displayCPU,
  gpu.available ? displayGPU : 0) – nil, solange nicht gemessen, usedBytes: model.sample.used,
  totalBytes: model.sample.total, watts: model.menuBar.watts?.systemTotal, cores: model.cpu.coreCount,
  report: model.agentReport)` (`displayMeasured` ist privat – `computePercent` immer setzen; heißt ein Feld anders → Stoppsignal), `sort: model.agentSort`, `reserve: model.agentReserve`,
  `onSort: { model.agentSort = $0 }`, `onSettings: { model.page = .settings }`, `onExplain: explain`; `onQuit` bleibt nil (K5).

**Vorbild:** `NebulaSurface`/`Footer`/`ProgramList` in `NebulaView.swift` (Aufbau, Schriften, Hover-Freeze);
`testRenderMenuBarDots` in `SnapshotTests.swift`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K2b, Aussehen); `Sources/Headroom/AgentsLayout.swift`;
`AgentClassifier.swift` Z. 1–70; `PopoverView.swift`; `NebulaView.swift` Z. 14–30, 140–230, 281–318,
1143–1278, 1537–1560, 1636–1662; `Bands.swift` Z. 88–190; `MemorySampler.swift` Z. 248–277;
`Tests/HeadroomTests/SnapshotTests.swift`; `MonitorModel.swift` Z. 101–160 (`DotSteps`, `MenuBarState`), 750–770.

**Tests:**
- `AgentsViewTests.testHeightDependsOnlyOnReserve` (`@MainActor`, kein Env nötig): `NSHostingView` mit
  `sizingOptions = [.intrinsicContentSize]` für `AgentsDashboard` mit `reserve = AgentsReserve(rows: 9, appsLine: true)`
  und (a) 3 Chats, (b) 12 Chats, (c) 0 Chats, (d) `report == nil` → `intrinsicContentSize.height` in allen vier
  gleich (± 0,5); mit `rows: 3` kleiner als mit `rows: 9`.
- `SnapshotTests.testRenderAgentsDashboard`: feste Chats im Test gebaut (Projekte Shooter, Sprachapp, Hermes;
  ein Codex-Chat, ein agy-Chat, ein „left running: vite“ mit `◦`), Rechner 16 GiB, 10 Kerne; Fälle wie in
  der Abnahme; `agents-left-running` mit `onQuit: { _ in }` (zeigt den Knopf erst nach K5) und einmal
  `armedID` gesetzt als `agents-left-running-armed`. Dateinamen genau so.

**Fertig wenn:** `swift test --filter AgentsViewTests` → `Executed 1 test, with 0 failures`; `swift test`
gesamt ohne Fehler; Snapshot-Lauf
`HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-ma1b/shots swift test --filter SnapshotTests/testRenderAgentsDashboard`
legt 7 PNG-Dateien in `/tmp/headroom-ma1b/shots` ab (Pfade im Bericht).

**Grenzen:** Kein Quit-Knopf-Verhalten (K5), kein Routing-Aufruf, kein Fernrechner-Platzhalter. Kein Hover-
Wachsen, keine Animation. **Stoppsignal:** Die Höhe hängt trotz `reserve` von der Chat-Zahl ab und lässt sich
nur über Änderungen an `TransientPanel`/`FloatingWindow` jenseits der Watch-Liste beheben, oder das Aussehen
muss sichtbar von DASH §2.2 abweichen → nicht raten, melden (Plan: zurück zum Nutzer).

**Regeln:** „Für alle Karten“; feste Spalten 64/44 pt, max. 8 Zeilen, keine Icons in Zeilen, Chats nie beenden.

**Größe:** 4 Dateien, ≤ 45 Aufrufe.

---

## K3 – Settings-Zeile „AI agents“ und Satz in `ExplanationView`

**Ziel:** Das AI-Item lässt sich abschalten (aus = keine Agentenmessung, DASH §2.1), und die Erklärseite sagt,
was das Dashboard zeigt und warum GPU je Chat fehlt (DASH §2.2).

**Ausführer:** `handgriff` haiku hoch
**Hängt ab von:** K1 (gleiche Datei `SettingsView.swift`). Parallel zu K2a/K2b/K5 möglich.
**Aufrufgrenze:** 12. **Stand-Datei:** `/tmp/headroom-ma1b/K3-stand.md` (nach jedem Schritt eine Zeile).

**Abnahme:** `swift build` → `Build complete!`; Diff beider Dateien (nur die zwei Stellen unten).

**Dateien:**
- geändert `Sources/Headroom/SettingsView.swift`: im `SettingRow` „Battery percentage“ `divider: true`
  ergänzen (Argument nach `note:`); direkt danach neu:
  ```swift
  SettingRow(
      title: "AI agents",
      note: "Shows how many Claude Code chats are working right now. Click it for the agents dashboard. Off: Headroom does not look for agents at all."
  ) {
      Switch(isOn: $model.showAIItem, accent: accent)
  }
  ```
- geändert `Sources/Headroom/ExplanationView.swift`: nach dem `Topic` „What colours CPU and GPU?“ ein neues:
  ```swift
  Topic(
      title: "What does the AI dashboard show?",
      text: """
      One row per chat: a Claude Code session, a Codex project or an Antigravity agent, \
      with every process it started. Memory and compute are shares of the whole Mac, \
      like everywhere else here. The number in the menu bar counts Claude Code chats \
      that are working right now; Codex and Antigravity do not report that. \
      GPU per chat is not shown — macOS does not expose it per process. \
      “Left running” is a leftover process, such as a dev server, still sitting in one of \
      your projects after its chat ended. Only those can be quit here, with two clicks.
      """
  )
  ```
- nicht anfassen: alles andere, auch `dotNote(for:)` (K1).

**Vorbild:** `SettingRow` „Battery percentage“ und `Topic` „What do CPU and GPU measure?“ in denselben Dateien.

**Lesepaket:** nur diese Karte; `SettingsView.swift` Z. 84–110; `ExplanationView.swift` Z. 190–230.

**Vorgehen:** 1. `mkdir -p /tmp/headroom-ma1b`. 2. Beide Einfügungen genau wie oben (Einrückung wie die
Nachbarn). 3. `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && swift build 2>&1 | tail -3`.

**Fertig wenn:** `swift build` endet mit `Build complete!`.

**Grenzen:** Texte genau so, keine weiteren Zeilen. **Stoppsignal:** `SettingRow` hat kein `divider`-Argument
oder `model.showAIItem` fehlt, oder der Build scheitert an einer Datei außerhalb dieser Karte (dann Regel
„Rechenlast“ oben) → nicht raten, Stand-Datei füllen, melden.

**Regeln:** App-Texte Englisch; Pfad mit Leerzeichen in Anführungszeichen; nichts committen.

**Größe:** 2 Dateien, ≤ 12 Aufrufe.

---

## K4 – Abbau `HeadroomAgents`

**Ziel:** Die M1-Testapp entfällt (DASH §0, §6): ein Bundle weniger, kein zweites Ziel.

**Ausführer:** `handgriff` haiku hoch
**Hängt ab von:** nichts (parallel zu allem; ändert keine Datei einer anderen Karte).
**Aufrufgrenze:** 12. **Stand-Datei:** `/tmp/headroom-ma1b/K4-stand.md`.

**Abnahme:** `swift build` → `Build complete!`; `grep -rn "HeadroomAgents\|Headroom Agents" Package.swift build.sh Sources`
leer; `ls Sources` ohne `HeadroomAgents`.

**Dateien:**
- geändert `Package.swift`: den Block `// Headroom Agents: reine AppKit-Menüleisten-App …` samt
  `.executableTarget(name: "HeadroomAgents", …)` entfernen; Kommentar über `ProcessCore` ersetzen durch
  `// Reine Mess-Funktionen ohne AppKit und SwiftUI; Headroom misst damit die Agenten.`
- geändert `build.sh`: von der Zeile `# Zweite App: Headroom Agents — reines AppKit, eigenes Bundle, eigene Kennung.`
  bis einschließlich `codesign --force --sign - "$AGENTS_APP"` alles löschen, dazu die letzte Zeile
  `echo "==> Fertig: $(pwd)/$AGENTS_APP"`. Die Zeile `echo "==> Fertig: $(pwd)/$APP  (Version $VERSION)"` bleibt.
- gelöscht `Sources/HeadroomAgents/` (beide Dateien, mit `rm -r`, nicht `git rm`).
- geändert `docs/architektur/ueberblick.md`: Tabellenzeile `| \`HeadroomAgents\` | M1-Testapp, entfällt in M-A1 |` löschen.
- nicht anfassen: ein vorhandenes gebautes `Headroom Agents.app` im Repo-Ordner (Build-Ergebnis, nicht löschen –
  im Bericht nennen), alles andere.

**Vorbild:** —. **Lesepaket:** nur diese Karte; `Package.swift`; `build.sh` Z. 75–116.

**Fertig wenn:** `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && swift build 2>&1 | tail -1` → `Build complete!`
und der `grep` aus der Abnahme ist leer. **Nicht** `./build.sh` ausführen (Release-Build, dauert, nicht nötig).

**Grenzen:** Nur die vier Stellen. **Stoppsignal:** eine andere Datei verweist auf `HeadroomAgents`
(`grep -rn HeadroomAgents --include=*.swift --include=*.sh .` außerhalb von `docs/` und `.build/`) → nicht
raten, melden.

**Regeln:** nichts committen; Pfad mit Leerzeichen in Anführungszeichen.

**Größe:** 3 Dateien + 1 Ordner, ≤ 12 Aufrufe.

---

## K5 – Quit an „left running“-Zeilen (Risiko-Muster: Tests zuerst, danach `zweitblick`)

**Ziel:** Ein vergessener Dev-Server lässt sich aus dem Dashboard beenden – über den bestehenden, geprüften
Pfad (`ProcessScanner.terminate(_:style:)` mit `ProcessIdentity.isCurrent`), nur die Waisen-PID, nur `SIGTERM`,
nach zwei Klicks und einer frischen Neuklassifizierung unmittelbar vor dem Signal (E8). Falsche Prozesse
beenden = Datenverlust; darum zuerst die Tests mit Sollwerten.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K2b. Danach Karte **Z**.

**Abnahme:** `swift test --filter LeftRunningQuitTests`; Diff-Stichprobe: `ProcessScanner.swift` und
`// MARK: Beenden` unverändert; in `quitLeftRunning` genau ein Aufruf `scanner.terminate(entry, style: .graceful)`,
kein `.forced`, kein `kill(`; `grep -n "memberPIDs" Sources/Headroom/LeftRunningQuit.swift` zeigt nur Prüfungen,
keine Ziele.

**Dateien:**
- neu `Tests/HeadroomTests/LeftRunningQuitTests.swift` – **zuerst** schreiben und rot laufen lassen.
- neu `Sources/Headroom/LeftRunningQuit.swift` (Vertrag).
- geändert `Sources/Headroom/AgentSampler.swift`: Rumpf von `run(keepReport:)` in
  `private func measure(keepReport: Bool) -> (AgentSummary, AgentReport, [ProcessSnapshot])` verschieben
  (liefert die Snapshots **mit** cwd); `run` und neu `runForQuit()` (mit `keepReport: true`) rufen ihn. Verhalten
  von `run` unverändert (AgentSamplerTests bleiben grün).
- geändert `Sources/Headroom/MonitorModel.swift`, nur `// MARK: Agenten`: `private var leftRunningArming = LeftRunningQuit.Arming()`,
  `@Published private(set) var armedLeftRunning: String?`, `func quitLeftRunning(_ chat: AgentChat)`;
  in `agentsDashboardClosed()` Arming zurücksetzen (`reset()`, `armedLeftRunning = nil`).
- geändert `Sources/Headroom/AgentsView.swift`: Quit-Knopf und `armedID`, `AgentsView` übergibt
  `onQuit: { model.quitLeftRunning($0) }`, `armedID: model.armedLeftRunning`.
- nicht anfassen: `ProcessScanner.swift`, `// MARK: Beenden`, `AgentClassifier.swift`, `TerminateButton`.

**Regeln der Prüfung (`LeftRunningQuit.check`, in dieser Reihenfolge, erste Verweigerung gewinnt):**
1. `chat.kind != .leftRunning` → `.notLeftRunning`
2. `chat.rootPID <= 1` → `.protectedPID`
3. kein Snapshot mit `pid == chat.rootPID` in `processes` → `.gone`
4. `snapshot.identity.startedAtMicroseconds != chat.rootStartMicroseconds` → `.restarted`
5. `snapshot.uid != ownUID` → `.foreignUser`
6. in `fresh.chats` ein Chat mit `kind != .leftRunning`, dessen `rootPID == pid` oder `memberPIDs.contains(pid)`;
   oder eine `fresh.apps` mit `memberPIDs.contains(pid)` → `.partOfAgent`
7. kein Chat in `fresh.chats` mit `kind == .leftRunning`, `id == chat.id` und `rootPID == pid` → `.noLongerLeftRunning`
8. sonst `.quit(entry(from: snapshot, ownUID: ownUID))` – **eine** `ProcessEntry`, nur die Waise; Kinder
   (`memberPIDs` ohne die Wurzel) werden nie Ziel.

**Ablauf `quitLeftRunning(_ chat:)`:** `guard chat.kind == .leftRunning, let agentSampler`; `leftRunningArming.press(id: chat.id, now: Date())`
→ false: `armedLeftRunning = chat.id`, Ende (kein Signal). true: `armedLeftRunning = nil`; `let fresh = agentSampler.runForQuit()`;
`applyAgents(summary: fresh.summary, report: fresh.report)`; `LeftRunningQuit.check(chat, fresh: fresh.report, processes: fresh.processes, ownUID: getuid())`
→ `.quit(entry)`: `_ = scanner.terminate(entry, style: .graceful)` (prüft unmittelbar davor `isCurrent` gegen
den Kernel), danach `Task { @MainActor … }` mit 0,4 s und 1,6 s je `tickAgents()`; `.refuse`: nichts senden
(die frische Liste zeigt die Wahrheit). Abgelaufene Scharfschaltung (> `Tuning.forceArmWindow`) zeigt die Zeile
nicht mehr als scharf: `armedLeftRunning` beim nächsten `tickAgents` auf nil, wenn die Frist um ist.

**Aussehen des Knopfs (fest):** nur bei `section.isLocal && chat.kind == .leftRunning && onQuit != nil`, im
Titelbereich rechts vor der RAM-Spalte (Spalten bleiben bündig, Titel kürzt sich): `Button` plain,
`Image(systemName: "xmark")` 9 pt bold, Farbe `Color(red: 1, green: 0.45, blue: 0.48)`, Feld 19 × 19 mit
`RoundedRectangle(cornerRadius: 6)` `Color.white.opacity(0.10)`, Trefferfläche 26 × 26 (wie `TerminateButton`,
ohne dessen Force-Logik und ohne Wahltaste). Scharf (`armedID == chat.id`): Feld `opacity(0.22)`, und der
Titel lautet `"Click again to quit \(prozessname)"` (`prozessname` = Teil nach `"left running: "`), gleiche Schrift,
keine Höhenänderung. Hilfetext: `"Quit this leftover process (SIGTERM). Its child processes keep running."`;
`accessibilityLabel("Quit")`.

**Vorbild:** `terminate(_ entry:in:forced:)` in `MonitorModel.swift` (Ablauf, Nachschau) – nur lesen;
`TerminateButton` in `SharedViews.swift` (Optik); `testTerminateRefuses…` am Ende von `Tests/HeadroomTests/HeadroomTests.swift`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K5); `ProcessScanner.swift` Z. 1–60, 665–742;
`MonitorModel.swift` Z. 1236–1350 (nur lesen), `// MARK: Agenten` (Stand nach K2a); `AgentSampler.swift`;
`AgentClassifier.swift` Z. 1–70; `Sources/Headroom/AgentsView.swift`; `SharedViews.swift` Z. 292–368;
`Tests/HeadroomTests/AgentFixtures.swift`; `HeadroomTests.swift` Z. 250–270; `ProcessTable.swift` Z. 1–60.

**Tests zuerst – `LeftRunningQuitTests`** (14 Tests; `import ProcessCore`, `@testable import Headroom`;
Chats/Berichte direkt bauen; `own = getuid()`; Basis: Waise 6000, Start S = 1_794_600_006_000_000, Kind 6001,
Chat `left:6000:S`, members [6000, 6001]; Snapshot 6000 mit uid own, Pfad `/opt/homebrew/bin/node`):
1. `testQuitsOnlyTheOrphanItself`: `.quit(e)` mit `e.pid == 6000`, `e.identity.startedAtMicroseconds == S`,
   `e.killable == true`, `e.uid == own`, `e.ppid == 1`; das Urteil trägt genau diese eine `ProcessEntry`, nie 6001.
2. `testRefusesChangedStartTime`: Snapshot-Start S + 1 → `.refuse(.restarted)`; S + 1_000_000 → `.restarted`.
3. `testRefusesForeignUID`: Snapshot-uid own + 1 → `.refuse(.foreignUser)`; `entry(from:ownUID:)` dafür → `killable == false`.
4. `testRefusesWhenPidIsNowAnAgentRoot`: `fresh` mit `.chat(.claude)` rootPID 6000 (gleicher Start) → `.partOfAgent`.
5. `testRefusesWhenPidIsNowAChatMember`: `fresh` mit `.chat(.claude)` rootPID 50001, members [50001, 6000] → `.partOfAgent`;
   ebenso, wenn 6000 in `fresh.apps[0].memberPIDs`.
6. `testRefusesWhenNoLongerLeftRunning`: `fresh` ohne den Chat → `.noLongerLeftRunning`; `fresh` mit gleichem id
   aber rootPID 6001 → ebenso.
7. `testRefusesWhenGone`: `processes` ohne 6000 → `.gone`.
8. `testRefusesWrongKindAndLowPIDs`: Chat `.chat(.claude)` → `.notLeftRunning`; left running mit rootPID 1 und 0 → `.protectedPID`.
9. `testClassifierOrphanScenario`: `AgentClassifier.classify(AgentFixtures.snapshots("orphans"), …)` (wie in
   `AgentClassifierTests`) → Chat `left:6000:…` → `check` gegen denselben Bericht und dieselben Snapshots → `.quit(e)`, `e.pid == 6000`.
10. `testArmingNeedsTwoClicksWithinWindow`: t0 press(a) → false; t0 + 5 s press(a) → true; danach press(a) → false;
    press(a) bei t, press(a) bei t + 31 s → false (neu scharf); press(a), press(b) → false, false; dann press(b) → true.
11. `testRunForQuitReturnsProcessesWithCwd`: `AgentSampler` mit Fake-`scan` (Waise 6000 cwd nil, `currentDirectory` → Projektpfad)
    → `processes` enthält 6000 mit gesetztem cwd; `report` == Bericht aus `run(keepReport: true)` eines zweiten, gleich gebauten Samplers.
12. `testRealOrphanIsTerminatedAndItsChildKeepsRunning`: `Process` `/bin/sh` mit `["-c", "/bin/sleep 60 & wait"]`
    starten; Kind über `ProcessTable().scan()` mit `ppid == sh` finden (bis 2 s nachsehen); Snapshot von sh aus
    demselben Scan; Chat leftRunning für sh (members [sh, kind]), `fresh` mit genau diesem Chat → `.quit(e)`;
    `ProcessScanner().terminate(e, style: .graceful)` → true; binnen 2 s ist sh weg (`kill(sh, 0) != 0`), das Kind
    lebt (`kill(kind, 0) == 0`). Aufräumen in `defer`/`addTeardownBlock`: `kill(kind, SIGKILL)`, `kill(sh, SIGKILL)`.
13. `testRealProcessWithChangedStartIsNotSignalled`: `/bin/sleep 60` starten, echten Start aus dem Scan; Eintrag
    mit Start + 1_000_000 → `ProcessScanner().terminate(e, style: .graceful)` → false, Prozess läuft weiter; aufräumen.
14. `testPidGoneBetweenCheckAndSignal`: `/bin/sleep 60`, `check` → `.quit(e)`; dann selbst `kill(pid, SIGKILL)` und
    `waitUntilExit()`; `ProcessScanner().terminate(e, style: .graceful)` → false.

**Fertig wenn:** erst rot (Bericht nennt die Fehlerzeile des ersten Laufs), dann
`swift test --filter LeftRunningQuitTests` → `Executed 14 tests, with 0 failures`; `swift test --filter AgentSamplerTests`
ohne Fehler; `swift test` gesamt ohne Fehler; Snapshot `agents-left-running-armed` (Befehl aus K2b) neu erzeugt.

**Grenzen:** Kein `SIGKILL`, keine Force-Stufe, keine Wahltaste, kein Beenden von Kindern oder Chats, nur lokal.
Keine Änderung an `ProcessScanner.swift` oder `// MARK: Beenden` (der Adapter ist keine Änderung, E8). Tests
starten nur eigene `sleep`/`sh`-Prozesse und räumen sie auf. **Stoppsignal:** ein Test lässt sich nur durch
Ändern des Beenden-Pfads grün machen; `ProcessScanner.terminate` schickt etwas anderes als `SIGTERM` an eine
Waise ohne Oberfläche; die Neuklassifizierung braucht fremde UIDs; ein Sollwert oben scheint falsch → nicht
raten, melden.

**Regeln:** „Für alle Karten“; Plan §5 (Beenden-Pfad nicht ändern); DASH §2.2 (Chats nie beenden, Quit nur an
„left running“, nur lokal); PROJECT-STATE §3 Safety (Reihenfolge eingefroren unter dem Zeiger – der zweite
Klick trifft dieselbe Zeile; Scharfschaltung verfällt nach 30 s und beim Schließen).

**Größe:** 5 Dateien, ≤ 50 Aufrufe.

---

## Z – `zweitblick` auf den Diff von K5

**Ziel:** Unabhängige Prüfung des Beenden-Wegs, bevor er in die App geht (Risiko-Muster).

**Ausführer:** `zweitblick` opus hoch
**Hängt ab von:** K5.

**Abnahme:** Bericht mit Befunden (hoch/mittel/niedrig, je Datei + Anker); kein Code geändert.

**Dateien:** keine Änderung. Prüfgegenstand: `git diff` von K5 (`LeftRunningQuit.swift`, `AgentSampler.swift`,
`MonitorModel.swift` `// MARK: Agenten`, `AgentsView.swift` Quit-Knopf, `LeftRunningQuitTests.swift`).

**Lesepaket:** diese Datei (Vertrag, K5); der Diff; `ProcessScanner.swift` Z. 1–60, 665–742; `AgentClassifier.swift`
Regel 3 (Waisen) und `cwdCandidates`.

**Prüffragen:** Kann ein Klick je etwas anderes als die eine Waisen-PID treffen (PID-Wiederverwendung, Wechsel der
Zeile unter dem Zeiger, abgelaufene Scharfschaltung, Fenster zu und wieder auf)? Liegt zwischen frischer Prüfung
und Signal ein vermeidbares Zeitfenster außer dem `isCurrent` im Pfad? Kann eine Waise mit Agenten darunter
(tmux, F1.1) oder ein App-Prozess „left running“ werden und damit Ziel sein? Testen die Tests die Sollwerte
wirklich (nicht nur den Erfolgsweg)?

**Fertig wenn:** Bericht liegt vor. Hoher Befund → Fix-Karte vor dem Commit, Nutzer informieren.

**Grenzen:** Nichts ändern. **Stoppsignal:** Diff berührt `ProcessScanner.swift` oder `// MARK: Beenden` → sofort hoch melden.

---

## Abdeckung M-A1b (Plan §4)

| Punkt | Karte |
|---|---|
| `Metric.agents`, AI-Item `Headroom.ai`, feste Breite zwei Ziffern, Klickweg, `updateAgentCadence()` in `start()` | K1 |
| `AgentsView` „This Mac“, nimmt Liste von Rechnern, Zustände §2.4 lokal (leer, erste Antwort aus, kein Fernrechner → „Routing: not set up“) | K2b |
| Sortierumschalter, gespeichert | K2a (Zustand), K2b (Knopf) |
| Höhe nur wachsen, Reihenfolge eingefroren, 30 s ohne Sprung | K2a `testReserveOnlyGrowsOverThirtySeconds`, `testFrozenOrderHoldsWhilePointerInside`; K2b `testHeightDependsOnlyOnReserve` |
| Snapshot leer / 3 / 12 mit „+ n more“ / Compute | K2b |
| Pfade nur über `AgentText.clean` | K2b (Tooltip), Regel „Für alle Karten“ |
| Settings „Show AI item“, Satz in `ExplanationView` | K3 |
| `HeadroomAgents` aus `Package.swift`, `build.sh`, Ordner | K4 |
| Quit „left running“ (geänderte Startzeit, fremde UID, Wurzel/Mitglied bei Neuklassifizierung, Kinder bleiben, PID weg) | K5 Tests 2, 3, 4/5, 12, 7/14 → `zweitblick` Z |
| Nutzer sieht AI-Item in der echten Menüleiste | nach K5/Z: Chat baut `./build.sh`, Nutzer prüft (computer-use findet die Menüleisten-App nicht) |

## Offene Punkte

Keine. Getroffene Festlegungen, die der Nutzer beim Abnahmeblick sehen sollte: Das AI-Item entsteht als
letztes Item und steht daher zunächst links der Punkte (per ⌘-Ziehen verschiebbar); Quit an „left running“
verlangt zwei Klicks und sendet nur `SIGTERM` (keine Force-Stufe); der Fuß zeigt bis M-R1 „Routing: not set up“.
