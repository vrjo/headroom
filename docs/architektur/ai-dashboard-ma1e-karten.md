# M-A1e – Karten: Wer arbeitet, mit welchem Modell, wohin geht die Last

Quelle: `docs/architektur/ai-dashboard.md` §3 (Invarianten), §4 „M-A1e“ (Ziele 1–7, E20–E27, **Review R1–R12 geht vor**,
Abnahme, Kartenhinweise), §5. Messung: `docs/architektur/messung-ml1.md`, `scripts/measure-ml1.sh`.
Stand des Codes: Commit `a294eeb` (M-A1d fertig: `AgentTranscript.swift`, zweite Zeile, Scrollen, Deckel; dazu nur
`scripts/peak-watch.sh` aus K0; heute `swift test` → **174 Tests, 4 skipped**).
Review vor dem Bau: `docs/architektur/ai-dashboard-ma1e-review.md` (Befunde 1–15, eingearbeitet).

## K0 – erledigt, nicht übernommen

K0 (Speicher-Rückgabe nach Spitze) wurde gemessen und **nicht übernommen**: `malloc_zone_pressure_relief` gab 0 Byte
zurück (wirkungslos). Commit `a294eeb` behält nur den Spitzen-Fänger `scripts/peak-watch.sh`; kein Code, kein Test dazu.
Die Testzahlen unten gehen deshalb von 174 aus (kein „+1“). Der Hauptchat wertet `peaks.csv`/`sample` am Ende von
M-A1e aus und schreibt die Ursache in `messung-ml1.md`.

## Reihenfolge

```
K1a ─► K1b ─► K1c ─► K2a ─► K2b ─┬─► Z (zweitblick) ─► K3 (Last) ─────────────────────────┐
                                 └─► K4a1 (Layout, Modell, Menüleiste) ─► K4a2 ─► K4b ─────┴─► K4c (Last-Block) ─► K5
```
- **Nacheinander:** K1a → K1b → K1c → K2a → K2b → Z → K3; K2b → K4a1 → K4a2 → K4b; K4c erst nach **K3 und K4b**;
  K5 zuletzt. K1c wartet auf K1b, weil `testLoadBlockKeepsHeight` `AgentLoad` aus K1b braucht (Review 5). Der
  K4a-Strang wartet auf K2b, weil die K1c-Tests 4/9 `ModelName.text` aus K2a brauchen und erst mit echten Feldern aus
  K2b etwas zeigen (Review 3). K3 wartet auf Z (ein hoher Befund kann den Sampler ändern).
- **Parallel möglich:** nach K2b der Strang Z/K3 ∥ K4a1/K4a2/K4b – getrennte Dateien: Z/K3 fassen nur
  `AgentLoad.swift`, `AgentSampler.swift` an (Z gar nichts); K4a1/K4a2/K4b nur `AgentsLayout.swift`, `AgentsView.swift`,
  `MenuBarImages.swift`, `MenuBarController.swift`, `MonitorModel.swift`, `AgentsViewTests.swift`, `SnapshotTests.swift`.
  Eine Fix-Karte aus Z, die eine dieser Dateien berühren müsste, läuft **nicht** parallel. **K4a1, K4a2, K4b, K4c nie
  gleichzeitig** (gleiche Dateien, R9).
- **Rechenlast:** alle Karten bauen im selben `.build` (SwiftPM sperrt). Nie zwei `swift build`/`swift test` gleichzeitig.
  Scheitert ein Build an einer Datei **außerhalb** der eigenen Karte (paralleler Kollege mitten in der Arbeit): diese
  Datei nicht anfassen, 2 Minuten warten, neu bauen; nach dem dritten Mal melden.
- **Schnitt-Abweichung von R9:** „K1 Tests rot“ ist in **K1a** (Modell, Agent-Leser, Zählung), **K1b** (Lastgruppen,
  GPU-Rate, System-CPU) und **K1c** (Reihenfolge, Zeile, Menüleiste, Pulsieren) geteilt – ein K1 hätte 15 Dateien
  berührt. K2 ist in **K2a** (`AgentWork` + `TranscriptDirectory`) und **K2b** (Sampler) geteilt, K4a in **K4a1**
  (Layout, Modell, Menüleiste) und **K4a2** (Pulsieren, Spalten, Snapshots) – je ≤ 50 Aufrufe (Review 8). Zusätzlich
  **Z** (`zweitblick` auf K2a+K2b, Risiko-Muster private Transkripte). Sonst Schnitt wie R9.
- **Zwischenstände (gewollt):** nach K1a/K1b/K1c ist `swift test` rot nur in den dort genannten Klassen. Nach K2a sind
  `AgentWorkTests` und die Leser-Tests 1–9 von `AgentSubagentTests` grün, die Sampler-Tests 10–17 noch rot. Nach K2b
  zählt der Sampler Agenten, die App zeigt aber noch `AI 3` (Menüleiste kommt in K4a1). Nach K4a1 vor K4a2 zeigt die
  Menüleiste „n agents“, die Liste ist noch nach dem alten `AgentSort` geordnet, ohne Pulsieren, mit Compute-Spalte.
  Nach K4b vor K3/K4c gibt es keinen Last-Block (Test `testLoadBlockKeepsHeight` bleibt rot bis K4c).
- **Testzahl:** 174 heute → nach K1a **200** (+10 +17 −1) → nach K1b **217** (+17) → nach K1c **231** (+14:
  `AgentsLayoutTests` 12 → 21, `AgentsItemTests` 4 → 5, `AgentsViewTests` 3 → 7). Ab dann bleibt es bei
  **231 Tests, 4 skipped**.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Nicht anfassen:** `ProcessScanner.swift`, `Notifier.swift`, `LeftRunningQuit.swift`, Abschnitt `// MARK: Beenden`
  in `MonitorModel.swift`, `AgentClassifier.classify` (Regeln), `Codex Image *.png`, `docs/` (außer K5:
  `docs/architektur/messung-ma1e.md` und `docs/architektur/messung-ma1e/`). Nichts committen. Will eine Karte
  `ProcessScanner` oder den Beenden-Pfad ändern → anhalten, melden.
- **Tests aus K1a/K1b/K1c sind fest.** Spätere Karten ändern diese Tests nicht. Ausnahme, ausdrücklich in der Karte
  genannt: K4a2 darf in `AgentsViewTests.swift`/`SnapshotTests.swift` das entfallende Argument `sort:` streichen, K4c
  in `SnapshotTests.swift` den Parameter `agents:` samt `chat.agents = agents`. K1a stellt in `AgentTranscriptTests.swift`
  genau zwei Alter von 300 auf 400 (Review 2, sonst nichts in dieser Datei). Hält
  eine Karte einen Test für falsch: nicht ändern, melden (Test, Sollwert, Begründung).
- **Private Transkripte (E12, E21):** Aus Haupt- und Agent-Transkripten werden zusätzlich zu den M-A1d-Feldern nur
  `message.model` und das oberste Feld `effort` gelesen und sofort über `ModelName` auf feste Formen gebracht
  (Anzeigename aus Muster, Stufe aus fester Menge). Aus `meta.json` nur `agentType`, `description`, `model`, `effort`,
  `finished`. `description` ist **nur Anzeige**: nie geloggt (`print`, `os_log`, `NSLog`), nie in Fehlermeldungen,
  nie in `QueryAgent`/Socket. Kein Gesprächstext in Feld, Cache oder Rückgabe.
- **Nur synthetische Daten:** Tests bauen alles im Temp-Ordner (`FileManager.default.temporaryDirectory`,
  `addTeardownBlock` löscht). **Nie** Dateien unter `~/.claude` öffnen, kopieren oder auflisten. Texte: `"synthetic"`.
- **Dateizugriff (E13):** nur über `TranscriptDirectory`; `open(… O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstat`
  bzw. `lstat`; jede öffentliche Methode prüft slug (`isSafeSlug`), sessionId und jede id (`isSafeID`) selbst;
  Obergrenzen (`tailBytes`, `maxMetaFiles`, `maxMetaBytes`, `maxSubagentListing`) nie erhöhen.
- **E4:** In Dateien mit `import ProcessCore` heißt der ProcessCore-Typ `ProcessCore.ProcessIdentity`.
- **Texte aus fremden Quellen** (Titel, Projekt, Prozessnamen, `agentType`, `description`, GPU-Client-Namen) nur über
  `AgentText.clean`, dazu die Längen aus dem Vertrag.
- **Prozent (§3, E7):** jede Anzeige über `Share.percent(cpuPercent:cores:)` und `Share.label`; 100 % = ganzer Rechner.
- **Kein Springen:** Höhe hängt nur an `agentReserve` (steht in beiden Watch-Listen: `TransientPanel.swift`
  `watchContentSize`, `FloatingWindow.swift` `watchContentSize`); keine Animation bei Höhenänderung; Zahlen
  `monospacedDigit`; Reihenfolge eingefroren, solange der Zeiger in der Liste ist.
- **Lightweight:** bei geschlossenem Dashboard keine Transkript-Inhalte, kein GPU-Lesen, keine Lastgruppen; kein neuer
  Prozessstart (kein `ioreg`, kein zusätzliches `top`). Einzige Ausnahme: `HostTicks.read()` (ein `host_processor_info`,
  im Prozess) läuft in jedem Sampler-Lauf, damit das Δ der System-CPU zum Δ der Prozess-CPU passt (K3).
- App-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*). Swift-5.9-Modus: keine nachgestellten Kommas in
  Argumentlisten, kein `if`/`switch` als Ausdruck. Tests nie mit `UserDefaults.standard`, nie `MonitorModel.shared`.
- Testlauf: `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && swift test …` (Pfad mit Leerzeichen, quoten).

## Vertrag (gilt für K1a–K4c – Namen und Signaturen genau so)

**`Sources/Headroom/AgentWork.swift`** (neu, nur `import Foundation`; Gerüst K1a, Inhalt K2a):
```swift
/// Modell und Stufe (E20). Nur feste Formen, nie roher Text aus der Datei.
struct ModelInfo: Equatable {
    var model: String? = nil      // Anzeigename, z. B. "Opus 5.5"
    var effort: String? = nil     // genau eines von low, medium, high, xhigh, max
}
enum ModelName {
    /// "claude-<family>-<a>[-<b>][-<yyyymmdd>]" → "Family a[.b]" (family [a-z]{2,20}, a/b 1–2 Ziffern);
    /// Alias [a-z]{2,20} → "Family" (erster Buchstabe groß); "inherit", "default", "<synthetic>", alles andere → nil.
    static func display(_ raw: String?) -> String?
    /// Nur low|medium|high|xhigh|max (genau so, Kleinschrift); sonst nil.
    static func effort(_ raw: Any?) -> String?
    /// "Opus 5.5 · high" · "Opus 5.5" (ohne Stufe) · nil (ohne Modell, auch wenn Stufe da ist).
    static func text(_ info: ModelInfo?) -> String?
}
/// Laufender Subagent für die Anzeige (Ziel 3). Stabil: keine Zeitstempel.
struct SubagentInfo: Equatable, Identifiable {
    let id: String
    let type: String              // AgentActivityRules.agentName(agentType), ≤ 20
    let description: String       // AgentActivityRules.agentDescription, ≤ 40, nur Anzeige (E21)
    var model: ModelInfo? = nil
}
extension AgentActivityRules {
    /// Letzte assistant-Zeile (von hinten) mit message.model ≠ "<synthetic>" und nicht isSidechain:
    /// ModelInfo(model: display(message.model), effort: effort(object["effort"])). Erste Zeile verwerfen, wenn
    /// !fromFileStart. Keine solche Zeile oder display == nil → nil.
    static func model(tail data: Data, fromFileStart: Bool) -> ModelInfo?
    /// AgentText.clean, höchstens 40 Zeichen, getrimmt; nil/leer → "".
    static func agentDescription(_ raw: String?) -> String
}
```

**`Sources/Headroom/AgentTranscript.swift`** (Gerüst K1a, Inhalt K2a):
```swift
struct SubagentMeta: Equatable {          // bestehend; zwei Felder mit Vorgabe dazu (alte Inits bleiben gültig)
    let stamp: FileStamp; let name: String
    var description: String = ""
    var model: ModelInfo? = nil           // aus meta.json model/effort; beide fehlen → nil
}
struct SubagentScan: Equatable {
    var running: [SubagentInfo] = []      // sortiert nach (type, id); model = SubagentMeta.model
    var expired: [String] = []            // jsonl regulär, Alter ≥ runningWindow (nicht in der Zukunft)
    var missing: [String] = []            // meta.json da, agent-<id>.jsonl fehlt (lstat scheitert) – Review 14
    var lstats = 0                        // lstat-Aufrufe auf agent-<id>.jsonl
    var metaReads = 0                     // gelesene meta.json (≤ maxMetaFiles)
}
// in TranscriptDirectory:
    static let runningWindow: TimeInterval = 300            // K2a (heute 120), E22
    /// Wie runningSubagents, aber ids aus `skip` ohne lstat überspringen und alles Gelesene zurückgeben.
    func scanSubagents(slug: String, sessionId: String, ids: [String], skip: Set<String>, now: Date,
                       memory: inout SubagentMemory) -> SubagentScan
    /// lstat url/<slug>/<sessionId>/subagents/agent-<id>.jsonl, regulär → Stempel.
    func agentStamp(slug: String, sessionId: String, id: String) -> FileStamp?
    /// Letzte tailBytes von agent-<id>.jsonl, gleiche Regeln wie readTail.
    func agentTail(slug: String, sessionId: String, id: String) -> TranscriptTail?
```
`runningSubagents(…) -> [String]` bleibt mit gleicher Signatur und gleichem Verhalten (K2a: Hülle um `scanSubagents`
mit `skip: []`, Namen sortiert) – die M-A1d-Tests bleiben grün (zwei davon mit Alter 400 statt 300, K1a, Review 2).

**`Sources/Headroom/AgentClassifier.swift`** (K1a; K1b nur `load`):
```swift
// struct AgentChat, hinter `agents` (Z. 32):
    var model: ModelInfo? = nil            // Hauptchat, nur offenes Dashboard (E20)
    var runningAgents = 0                  // laufende Subagenten, auch bei geschlossenem Dashboard (E23, R3)
    var subagents: [SubagentInfo] = []     // nur offenes Dashboard, sortiert (type, id)
    var childCPUPercent: Double = 0        // Summe CPU der Mitglieder ohne Wurzel, roh wie top; nur offen (Ziel 5)
// struct AgentReport:
    var subagentCount: Int { chats.reduce(0) { $0 + $1.runningAgents } }
    var load: AgentLoad? = nil             // K1b; nur offenes Dashboard
```
`agents: [String]` bleibt bis K4c stehen (ab K2b nicht mehr gesetzt), K4c löscht es.

**`Sources/Headroom/AgentSampler.swift`** (K1a Gerüst/Zähler, K1b Parameter, K2b/K3 Inhalt):
```swift
// AgentSummary: let subagentCount: Int   (init: report.subagentCount)
    private(set) var subagentAccesses = 0  // +1 je subagentsStamp, +1 je subagentIDs, + scan.lstats + scan.metaReads
                                           // die Zählung erhöht nur diesen Zähler, nie transcriptAccesses (Review 7)
    private(set) var agentTailReads = 0    // Aufrufe von agentTail
    func run(keepReport: Bool, expanded: Set<String> = [], system: [SystemLoad] = [])
        -> (summary: AgentSummary, report: AgentReport?)
// init bekommt (K1b) als letzten Parameter: gpu: GPUClientReading = IOKitGPUClients()
```
`runForQuit()` bleibt unverändert (ruft intern `measure(keepReport: true, expanded: [], system: [])`).
`run(keepReport: false)` liefert wie heute `report == nil`; was geschlossen gezählt wird, steht nur in `summary` und in
den Zählern. K2b löscht `subagentCache` und `runningAgents(for:slug:sessionId:)` (ersetzt durch den Zähl-Cache).
Ab K3 privat im Sampler: `var hostCPU = HostCPUMemory()` (eigene `previousTicks`, nicht `CPUSampler`).

**`Sources/Headroom/AgentLoad.swift`** (neu, `import Foundation`, `import IOKit`, `import ProcessCore`; Gerüst K1b, Inhalt K3):
```swift
struct LoadPart: Equatable { let label: String; let percent: Double }   // percent = Rechneranteil 0–100
struct AgentLoad: Equatable {
    var claudeCPU: Double = 0; var claudeGPU: Double? = nil; var claudeParts: [LoadPart] = []  // ≤ 2
    var chatsCPU: Double = 0; var chatParts: [LoadPart] = []                                 // ≤ 2
    var other: [LoadPart] = []                                                               // ≤ 3, je ≥ 2 %
    var system: Double? = nil      // Rechneranteil 0–100: Gesamt-CPU − eigene gemessene Prozesse, ≥ 0; nil ohne Gesamtwert
}
struct SystemLoad: Equatable { let pid: pid_t; let name: String; let cpuPercent: Double }   // roh wie top
struct GPUClientSample: Equatable { let pid: pid_t; let name: String; let nanoseconds: UInt64 }
/// Gesamt-CPU des Rechners aus Δ-Ticks (Entscheidung 5, Review 1). `ticks` im Aufbau von host_processor_info
/// (PROCESSOR_CPU_LOAD_INFO): je Kern CPU_STATE_MAX (= 4) Zähler user, system, idle, nice.
struct HostCPUMemory {
    /// Σ Δ(nicht idle) / Σ Δ(alle) · 100 über alle Kerne, Δ mit `&-` (Überlauf wie CPUSampler). Erster Lauf, andere
    /// Länge als zuvor, Länge kein Vielfaches von 4 oder Σ Δ == 0 → nil. Merkt sich immer den neuen Stand.
    mutating func share(ticks: [UInt32]) -> Double?
}
enum HostTicks {
    /// Ein host_processor_info-Aufruf, Werte kopieren, vm_deallocate; Fehler → nil. Kein Prozessstart.
    static func read() -> [UInt32]?
}
protocol GPUClientReading { func read() -> [GPUClientSample] }
final class IOKitGPUClients: GPUClientReading { func read() -> [GPUClientSample] }     // R1
struct GPURateMemory {
    /// Proben je PID summieren; Rate = Δns / (Δt · 1e9) · 100, je PID auf 100 gedeckelt. Erster Lauf, neue PID,
    /// Zähler kleiner als zuvor, Δt ≤ 0 → kein Eintrag. Merkt sich den neuen Stand.
    mutating func rates(_ samples: [GPUClientSample], at time: TimeInterval) -> [pid_t: Double]
}
enum AgentLoadRules {
    static let claudeAppPrefix = "/Applications/Claude.app/"
    /// "pid 123, Claude Helper" → (123, "Claude Helper"); sonst nil. Name über AgentText.clean, ≤ 30.
    static func parseCreator(_ raw: String?) -> (pid: pid_t, name: String)?
    static func load(processes: [ProcessSnapshot], chats: [AgentChat], gpu: [pid_t: Double],
                     gpuNames: [pid_t: String], system: [SystemLoad], hostCPU: Double?, cores: Int) -> AgentLoad
}
```

**`Sources/Headroom/AgentsLayout.swift`** (K1c Gerüst, K4a1/K4b Inhalt):
```swift
enum AgentGroup: Int, Comparable {
    case working, waiting, idle, leftRunning
    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }   // Review 4: so wörtlich
}
struct AgentGroupMemory {
    static let holdSeconds: TimeInterval = 10
    /// R6: working sofort; zurück erst nach holdSeconds ohne „working-Signal“. Vergisst ids, die fehlen.
    mutating func groups(for chats: [AgentChat], now: Date) -> [String: AgentGroup]
}
enum AgentRow: Equatable, Identifiable {
    case chat(AgentChat)
    case agent(chatID: String, SubagentInfo)
    case more(chatID: String, count: Int)
    var id: String   // chat.id · "<chatID>/agent/<id>" · "<chatID>/more"
}
// in enum AgentsLayout:
    static let maxAgentRows = 8
    static let loadBlockHeight: Double = 60
    static func signal(_ chat: AgentChat) -> AgentGroup                     // Gruppe ohne Hysterese
    static func rows(_ chats: [AgentChat], groups: [String: AgentGroup], expanded: Set<String>,
                     frozen: [String]?) -> [AgentRow]
    static func needed(for report: AgentReport?, expanded: Set<String> = []) -> AgentsReserve   // ersetzt needed(for:)
    static func detail(_ chat: AgentChat, cores: Int) -> String
    static func agentDetail(_ agent: SubagentInfo) -> String
    /// R12: behält nur ids von Chats in `chats` mit runningAgents > 0 (Review 9).
    static func pruneExpanded(_ expanded: Set<String>, chats: [AgentChat]) -> Set<String>
```

**`Sources/Headroom/MenuBarImages.swift`** (K1c Gerüst, K4a1 Inhalt):
```swift
struct AIWorking: Equatable { let chats: Int; let subagents: Int; var total: Int { chats + subagents } }
// in AIItemImage (ersetzt text(busy:)/image(busy:)):
    nonisolated static func text(_ working: AIWorking?) -> String     // "AI" · "1 agent" · "5 agents" · "99 agents"
    nonisolated static func tooltip(_ working: AIWorking?) -> String  // "AI agents" · "2 chats · 3 subagents working"
    static func image(_ working: AIWorking?) -> NSImage
```

**`Sources/Headroom/AgentsView.swift`** (K1c Gerüst, K4a2 Inhalt): `final class PulseLayerView: NSView` mit
`static let animationKey = "pulse"`, `let dot: CALayer` und `func apply(pulsing: Bool, color: NSColor, reduceMotion: Bool)`;
`struct AgentStatusDot: NSViewRepresentable` (K4a2). `AgentsDashboard` (K4a2): Parameter `sort`/`onSort` entfallen,
neu `var groups: [String: AgentGroup] = [:]`; (K4b) `var expanded: Set<String> = []`, `var onToggle: (String) -> Void = { _ in }`.

**`Sources/Headroom/MonitorModel.swift`** (K4a1/K4a2/K4b/K4c; Datei > 1 000 Zeilen → nur die genannten Anker):
`aiBusy: Int?` (Z. 175, im Menüleisten-Teil `menuBar`) → `@Published fileprivate(set) var aiWorking: AIWorking?` (K4a1);
`@Published private(set) var agentGroups: [String: AgentGroup]` (K4a1); `agentSort` und Schlüssel-Lesen entfallen (K4a2,
der Defaults-Eintrag wird **nicht** gelöscht); `@Published private(set) var expandedAgentChats: Set<String>` und
`func toggleAgentChat(_ id: String)` (K4b);
Systemwerte für „Other“ (K4c).

---

## K1a – Leser-Tests rot und Gerüst (Modell, Agent-Leser, Zählung)

**Ziel:** Alle Sollwerte für Modellname, Stufe, Agent-Details und die Zählung bei geschlossenem Dashboard als Tests,
bevor Logik steht – der Leser fremder Dateien wird gegen feste Werte gebaut.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts.

**Abnahme:** `swift build` → `Build complete!`; `swift test 2>&1 | grep -E "error: -\["` nennt nur `AgentWorkTests`
und `AgentSubagentTests`; Stichprobe: Stubs liefern nil/[]/0/"".

**Dateien:**
- neu `Sources/Headroom/AgentWork.swift` – Vertrag ganz, alle Funktionen als Stub (`nil`, `""`).
- geändert `Sources/Headroom/AgentTranscript.swift` – `SubagentMeta` zwei Felder, `SubagentScan` (mit `missing`), Stubs
  `scanSubagents` (gibt `SubagentScan()`), `agentStamp`/`agentTail` (nil). `runningWindow` **bleibt 120** (K2a ändert).
- geändert `Sources/Headroom/AgentClassifier.swift` – vier `AgentChat`-Felder, `AgentReport.subagentCount` (ohne `load`).
- geändert `Sources/Headroom/AgentSampler.swift` – `AgentSummary.subagentCount`, zwei Zähler,
  `run(keepReport: Bool, expanded: Set<String> = [])` (reicht vorerst nur `keepReport` an `measure` weiter;
  den Parameter `system` ergänzt K1b, weil `SystemLoad` erst dort entsteht).
- neu `Tests/HeadroomTests/AgentWorkTests.swift` (10 Tests), neu `Tests/HeadroomTests/AgentSubagentTests.swift` (17 Tests),
  geändert `Tests/HeadroomTests/AgentSamplerActivityTests.swift`: `testSubagentsOnlyForBusyChats` löschen (E22 ersetzt).
- geändert `Tests/HeadroomTests/AgentTranscriptTests.swift` – **nur** zwei Alter von `300` auf `400` (Review 2: mit
  `runningWindow = 300` liegen sie auf der Grenze, mtime-Rundung macht sie sonst zufällig „laufend“):
  in `testRunningSubagents` die Zeile `writeAgent(subagents, "ddd", …, age: 300, …)` und in
  `testRunningAgentFoundBeyondThousandIDs` `age: isNew ? 5 : 300` → `age: isNew ? 5 : 400`. Sonst nichts in dieser Datei.
- nicht anfassen: alles andere.

**Vorbild:** `AgentTranscriptTests.swift` „Zeilen-Bausteine“ (Z. 56–115: `line`, `prompt`, `use`, `text`) und
`makeSubagents`/`writeAgent` (Bereich um `testRunningSubagents`, Z. 452–500); `AgentSamplerActivityTests.swift` Z. 1–115
(`process`, `sampler`, `makeSetup`).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1a); `AgentTranscript.swift` Z. 40–66 und 247–460;
`AgentClassifier.swift` Z. 1–60; `AgentSampler.swift` ganz (309); `AgentTranscriptTests.swift` Z. 1–120 und 440–631;
`AgentSamplerActivityTests.swift` ganz (222). (~1 900 Zeilen.)

**Tests zuerst – `AgentWorkTests`** (10; assistant-Zeile = `{"type":"assistant","effort":E,"message":{"model":M,"role":"assistant","stop_reason":"tool_use","content":[{"type":"text","text":"synthetic"}]}}`):
1. `testModelNameFromIDs`: `claude-opus-5-5`→„Opus 5.5“, `claude-fable-5-2`→„Fable 5.2“, `claude-haiku-4-5-20251001`→„Haiku 4.5“,
   `claude-opus-4`→„Opus 4“, `sonnet`→„Sonnet“, `opus`→„Opus“; nil für `<synthetic>`, `inherit`, `default`, `gpt-5`,
   `claude-opus-5-5-x`, `claude-OPUS-5-5`, `""`, `nil`, 200 × „a“.
2. `testEffortValues`: `low`,`medium`,`high`,`xhigh`,`max` → gleich; nil für `HIGH`, `turbo`, `""`, `3`, `nil`.
3. `testModelText`: („Opus 5.5“,„high“)→„Opus 5.5 · high“; („Opus 5.5“,nil)→„Opus 5.5“; (nil,„high“)→nil; nil→nil.
4. `testLastAssistantLineWins`: Zeilen opus/high, dann sonnet/low → „Sonnet“/„low“.
5. `testSyntheticSkipped`: opus/high, dann `<synthetic>` → „Opus 5.5“/„high“.
6. `testNoRealAssistantIsNil`: nur user + `<synthetic>` → nil; leere Daten → nil.
7. `testEffortMissingOrBroken`: ohne `effort` → effort nil; `"effort": 5` → nil; Modell bleibt.
8. `testCutFirstLineIgnored`: erste Zeile ohne Anfang (`fromFileStart: false`) ist die einzige mit Modell → nil.
9. `testSidechainIgnored`: letzte assistant-Zeile `isSidechain: true` (sonnet), davor opus → „Opus 5.5“.
10. `testAgentDescriptionClean`: Steuerzeichen raus, 500 × „x“ → 40 Zeichen, nil → `""`.

**Tests zuerst – `AgentSubagentTests`** (17; Temp-Ordner wie Vorbild; `writeAgent(…, age:)` setzt jsonl-mtime):
Leser (`TranscriptDirectory`): 1 `testScanReadsTypeDescriptionModel` (meta `agentType` umsetzer, `description` „synthetic task“,
`model` sonnet, `effort` high → `SubagentInfo(type: "umsetzer", description: "synthetic task", model: ("Sonnet","high"))`);
2 `testScanMetaWithoutModel` (model nil); 3 `testScanFinishedNotRunning`; 4 `testWindow299And301` (299 s läuft, 301 s
nicht und steht in `expired`); 5 `testSkipCostsNoLstat` (ids in `skip` → `lstats` zählt sie nicht); 6 `testHundredAgentsCapThirtyTwo`
(100 frische → `metaReads == 32`, `running.count == 32`); 7 `testAgentTailModel` (agent-jsonl mit opus/medium →
`AgentActivityRules.model` über `agentTail` = „Opus 5.5“/„medium“); 8 `testAgentTailUnsafe` (id `../x`, `a/b`, 65 Zeichen,
Symlink, Ordner statt Datei → nil; `agentStamp` ebenso); 9 `testDescriptionControlAnd500` (meta-`description` mit `\u{7}` und
500 Zeichen → bereinigt, 40).
Sampler (`run`, Hauptchat wie `makeSetup`): 10 `testIdleChatCountsAgents` (status idle, 1 laufender Agent → `runningAgents 1`);
11 `testClosedCountsWithoutTranscripts` (Chat mit 2 laufenden Agenten, `keepReport: false` → `report == nil`, daher nur:
`summary.subagentCount == 2`, `transcriptReads 0`, `agentTailReads 0`, `transcriptAccesses 0` – Review 6/7); 12 `testClosedHundredOldIDsOneAccess` (100 ids, jsonl 400 s alt; Lauf 1,
dann Lauf 2 ohne Ordneränderung → Δ`subagentAccesses == 1`); 13 `testCountCacheSurvivesDropTranscripts` (nach
`dropTranscripts()` Lauf 2 wie 12 → Δ 1); 14 `testAgentModelOnlyForExpanded` (meta ohne model; `expanded: []` →
`agentTailReads 0`, model nil; `expanded: [chatID]` → 1 Lesen, „Opus 5.5“; Lauf 3 → weiter 1); 15 `testMetaModelWins`
(meta sonnet/high, agent-jsonl opus/low, aufgeklappt → „Sonnet“/„high“); 16 `testChatModelKeepsLastKnown` (Haupttranskript
opus/high → `model` „Opus 5.5“/„high“; dann nur `<synthetic>`-Zeile angehängt → bleibt); 17 `testSummaryCounts`
(busy + 2 Agenten → `busyCount 1`, `subagentCount 2`).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter AgentWorkTests` → `Executed 10 tests`;
`--filter AgentSubagentTests` → `Executed 17 tests`; beide mit Fehlern; `swift test` → `Executed 200 tests`, Fehler nur in
diesen zwei Klassen; `--filter AgentTranscriptTests` grün.
**Grenzen:** Keine Logik in Stubs (sonst ist „rot“ kein Beleg). `runningSubagents` nicht ändern.
**Stoppsignal:** Ein Sollwert widerspricht dem Vertrag oder E20–E23/R3–R5 → nicht raten, melden.
**Regeln:** „Für alle Karten“, besonders „Nur synthetische Daten“, „Private Transkripte“.
**Größe:** 8 Dateien, davon 4 mit wenigen Zeilen Gerüst und eine mit zwei Zahlen; ≤ 50 Aufrufe.

---

## K1b – Last-Tests rot und Gerüst (Lastgruppen, GPU-Rate, System-CPU)

**Ziel:** Sollwerte für Lastgruppen (E25, R2), GPU-Rate (E24, R1) und die Zeile „System“ (Entscheidung 5) als Tests,
bevor Logik steht.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a. Vor K1c (K1c braucht `AgentLoad`).

**Abnahme:** `swift test --filter AgentLoadTests` → `Executed 17 tests` mit Fehlern; sonst nur K1a-Klassen rot.

**Dateien:** neu `Sources/Headroom/AgentLoad.swift` (Vertrag ganz, Stubs: `rates` → `[:]`, `load` → `AgentLoad()`,
`parseCreator` → nil, `IOKitGPUClients.read` → `[]`, `HostCPUMemory.share` → nil, `HostTicks.read` → nil); geändert `AgentClassifier.swift` (`AgentReport.load`);
geändert `AgentSampler.swift` (`system:` an `run`, `gpu:` am Init, gespeichert, ungenutzt); neu `Tests/HeadroomTests/AgentLoadTests.swift`.

**Vorbild:** `AgentSamplerActivityTests.process(…)` für `ProcessSnapshot`; `ShareTests.swift` für Prozentwerte.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1b); `AgentClassifier.swift` Z. 1–60; `AgentSampler.swift` Z. 1–100;
`Sources/ProcessCore/ProcessTable.swift` (`ProcessSnapshot`, 209); `ShareTests.swift` (41).

**Tests zuerst – `AgentLoadTests`** (17; `cores: 10`, also 100 % roh = 10 % Rechner; Tests 1–7 rufen `load` mit
`hostCPU: nil` und prüfen `system == nil` nicht eigens):
1 `testClaudeGroupAppAndChats` (Claude-App-Prozesse unter `/Applications/Claude.app/…` 100 % roh + Claude-Chat-Wurzel 20 %
→ `claudeCPU 12`); 2 `testClaudePartsWindowAndActivity` (App 100, Chat „Sprachapp“ mit `vitest`-Kind 40 →
`claudeParts == [("window",10), ("Testing (Sprachapp)",6)]` (Wurzel 20 + `vitest` 40); Chat ohne E18-Name → „chat (<Projekt>)“);
3 `testChatsRowChildren` (Kinder `vitest` 40 in Sprachapp, `swift-build` 20 in Shooter → `chatsCPU 6`,
`chatParts == [("vitest · Sprachapp",4), ("swift-build · Shooter",2)]`); 4 `testOtherTopThreeFromTwoPercent` (eigene
`ChatGPT.app` 30, `Mail.app` 25, `foo` 21, `bar` 19 → drei Teile, „bar“ (1,9) fehlt; App-Name aus erstem `*.app`-Pfadteil);
5 `testKernelTaskIsHeat` (System `kernel_task` 80 → „heat“ 8; `WindowServer` 70 → „WindowServer“ 7);
6 `testWithoutSystemNoHeatButGPU` (`system: []`, GPU-Rate 9 für PID 88 „WindowServer“ → Teil „WindowServer GPU“ 9, kein „heat“);
7 `testClaudeGPU` (GPU 30 auf Claude-Helper-PID → `claudeGPU 30`; keine Raten → nil); 8 `testRateFromTwoSamples`
(0 → 0,5e9 ns in 1 s → 50); 9 `testFirstSampleNoRate`; 10 `testCounterDropNoRate`; 11 `testNewPidNoRate`;
12 `testRateSumsClientsAndCaps` (zwei Clients einer PID 0,4e9 + 0,3e9 → 70; 3e9 in 1 s → 100); 13 `testParseCreator`
(„pid 123, Claude Helper“ → (123, „Claude Helper“); „pid x, a“, „123“, nil → nil); 14 `testSamplerLoadOnlyWhenOpen`
(Fake-`GPUClientReading` zählt Aufrufe: `keepReport: false` → 0 Aufrufe, `report == nil`; zwei offene Läufe → 2 Aufrufe,
`report?.load != nil`).
15 `testHostShareFromTicks` (`HostCPUMemory`, 2 Kerne, je Kern [user, system, idle, nice]: erster Aufruf
[0,0,0,0, 0,0,0,0] → nil; dann [10,5,35,0, 10,5,35,0] → Σ Δ 100, nicht idle 30 → 30; dieselben Ticks noch einmal → nil
(Σ Δ 0); [0,0,0,0] (andere Länge = neuer erster Stand) → nil; dann [15,10,25,0] → 25 von 50 → 50);
16 `testSystemIsHostMinusOwnOnce` (`hostCPU 40`; Claude-Chat Wurzel PID 7 mit 20 roh und Kind PID 8 `vitest` 40 roh –
das Kind gehört zu Claude **und** Chats –, `ChatGPT.app` PID 9 mit 100 roh → eigene Summe je PID einmal 2 + 4 + 10 = 16
→ `system == 24` (doppelt gezählt wäre 20); `hostCPU nil` → `system == nil`; `hostCPU 5` → `system == 0`, nie negativ);
17 `testSystemMinusFreshTopValues` (`hostCPU 40`, eigene Prozesse 100 roh = 10, `system: [WindowServer 70, kernel_task 80]`
→ `system == 40 − 10 − 7 − 8 == 15`; „WindowServer“ 7 und „heat“ 8 stehen weiter einzeln in `other`).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter AgentLoadTests` → `Executed 17 tests` (rot);
`swift test` → `Executed 217 tests`, Fehler nur in `AgentWorkTests`, `AgentSubagentTests`, `AgentLoadTests`.
**Grenzen:** keine Logik in Stubs; `IOKitGPUClients` ohne IOKit-Aufruf. **Stoppsignal:** Sollwert widerspricht E25/R2 → melden.
**Regeln:** „Für alle Karten“. **Größe:** 4 Dateien; ≤ 40 Aufrufe.

---

## K1c – Ansicht-Tests rot und Gerüst (Reihenfolge, Zeilen, Menüleiste, Pulsieren)

**Ziel:** Sollwerte für Gruppen mit Hysterese (R6), zweite Zeile, Aufklapp-Zeilen (R12), Menüleistentext (R7) und
Pulsieren (E26, R10) als Tests.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a (Felder) und K1b (`AgentLoad` für `testLoadBlockKeepsHeight`, Review 5).

**Abnahme:** `swift test 2>&1 | grep -E "error: -\["` nennt nur Tests aus dieser Liste (und K1a/K1b-Klassen).

**Dateien:** geändert `AgentsLayout.swift` (Vertrag-Teile als Stubs, `pruneExpanded` → `expanded` unverändert; alte
`AgentSort`/`sorted`/`ordered`/`plan`/`detail(_:)`/`agentsText` bleiben **bis K4a2**; `needed` bekommt nur den Parameter
`expanded` mit Vorgabe),
`MenuBarImages.swift` (`AIWorking`, drei Stubs **neben** den alten `busy:`-Funktionen), `AgentsView.swift`
(`PulseLayerView` als Stub, `apply` leer); Tests `AgentsLayoutTests.swift`, `AgentsItemTests.swift`, `AgentsViewTests.swift`.

**Vorbild:** `AgentsLayoutTests.chat(…)` (Z. 7–13), `testReserveOnlyGrowsOverThirtySeconds` (Zustandstest mit Zeit).
**Lesepaket:** diese Datei (Regeln, Vertrag, K1c); `AgentsLayout.swift` (121); `AgentsLayoutTests.swift` (184);
`AgentsItemTests.swift` (34); `AgentsViewTests.swift` (71); `MenuBarImages.swift` Z. 270–312; `AgentsView.swift` Z. 1–60;
`AgentLoad.swift` (Gerüst aus K1b, nur die Typen).

**Tests – `AgentsLayoutTests`:** löschen `testSortMemoryAndCompute`, `testDetailLine`; `testTieBreaksByLabelThenId`,
`testPlanShowsAllChats`, `testFrozenOrderHoldsWhilePointerInside` auf `rows(_:groups:expanded:frozen:)` umstellen
(`groups: [:]` = alle idle; Sollwerte gleich, ids über `.map(\.id)`). Neu (11):
1 `testGroupOrder` (busy, waitingForUser, idle, leftRunning gemischt → Gruppen in dieser Folge, innen Speicher absteigend);
2 `testHysteresis` (busy bei t0 → working; idle bei t0+9,9 → working; t0+10 → idle; wieder busy → sofort working);
3 `testToolsWithoutStatus` (Codex `activity nil` → idle; `activity .testing` → working; `runningAgents 2` bei idle-Claude → working);
4 `testDetailModelActivityAgents` (`model` Opus 5.5/high, `.testing`, `runningAgents 3` → „Opus 5.5 · high · Testing · 3 agents working“;
`runningAgents 1` → „… · 1 agent working“; ohne Modell → „Testing“; Codex nil → „—“; left running → „Left running · no chat attached“);
5 `testDetailChildLoad` (`cores 10`, `childCPUPercent 49` → kein Prozent; 50 → „Testing · 5 %“; Aktivität nil → „—“ ohne Prozent);
6 `testExpandedRowsStayUnderChat` (zwei Chats, A aufgeklappt mit 2 Agenten → [A, A/agent/x, A/agent/y, B]; mit `frozen [B, A]` → [B, A, A/agent/x, A/agent/y]);
7 `testEightAgentsThenMore` (32 Agenten → 8 Agentenzeilen + `.more(count: 24)`; zugeklappt → keine);
8 `testNeededCountsExpanded` (3 Chats, einer aufgeklappt mit 12 Agenten → rows 3 + 8 + 1 = 12; nicht aufgeklappt → 3);
9 `testAgentDetail` (Sonnet/high → „Sonnet · high · Working“; model nil → „Working“);
10 `testPruneExpanded` (Review 9: expanded {A, B, C}; A mit `runningAgents 2`, B mit 0, C fehlt in `chats` → {A};
leere Menge bleibt leer);
11 `testCollapseKeepsReserve` (Reserve wächst über `grown(to: needed(for: report, expanded: [A]))` mit A 12 Agenten +
2 weitere Chats auf 3 + 8 + 1 = 12 Zeilen; danach `grown(to: needed(for: report, expanded: []))` → bleibt 12).

**Tests – `AgentsItemTests`:** löschen `testItemText`, `testItemWidthHoldsTwoDigits`. Neu (3): `testItemTextCounts`
(nil→„AI“, (0,0)→„AI“, (1,0)→„1 agent“, (2,3)→„5 agents“, (100,20)→„99 agents“); `testItemWidthFixed` (`image(_:)` für nil,
(1,0), (99,0) gleich breit = `AIItemImage.width` ≥ Textbreite „99 agents“); `testTooltip` (nil/0 → „AI agents“; (2,3) →
„2 chats · 3 subagents working“; (1,1) → „1 chat · 1 subagent working“; (0,2) → „0 chats · 2 subagents working“).

**Tests – `AgentsViewTests`** (neu 4, `@MainActor`): `testPulseAddedOnce` (`apply(pulsing: true, …)` zweimal → genau ein
Animationsschlüssel `pulse`, dieselbe Instanz, `isRemovedOnCompletion == false`); `testReduceMotionStatic` (pulsing,
reduceMotion → keine Animation, `dot.opacity == 1`); `testPulseStops` (true → false → keine Animation);
`testLoadBlockKeepsHeight` (Review 5; Helfer `section(…)` bekommt einen Parameter `isLocal` und `load`: Höhe(lokal,
`load` gefüllt) − Höhe(nicht lokal, gleicher Report) == `AgentsLayout.loadBlockHeight` (60, Genauigkeit 0,5); dazu
Höhe(lokal, `load = nil`) == Höhe(lokal, `load` gefüllt). Vor K4c rot, weil der Block fehlt.)

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter AgentsLayoutTests` → `Executed 21 tests`;
`--filter AgentsItemTests` → `Executed 5 tests`; `--filter AgentsViewTests` → `Executed 7 tests`; `swift test` →
`Executed 231 tests`.
**Grenzen:** Ansicht und Modell nicht umbauen (K4a1/K4a2). **Stoppsignal:** Sollwert widerspricht Zielen 1–7 oder R6/R7/R12 → melden.
**Regeln:** „Für alle Karten“. **Größe:** 6 Dateien, davon 3 Gerüst; ≤ 45 Aufrufe.

---

## K2a – Leser: Modell, Stufe, Agent-Details im `TranscriptDirectory` (Risiko-Karte, Teil 1 von 2)

**Ziel:** Modellname/Stufe aus Transkript-Endstücken und `meta.json` in feste Formen bringen und Agenten billig
scannen – ohne neue Lesewege außer `agentStamp`/`agentTail` und ohne Text aus privaten Transkripten.

**Ausführer:** `umsetzer` sonnet hoch. Nach K2b folgt **Z** (`zweitblick` auf K2a+K2b).
**Hängt ab von:** K1a, K1b, K1c (alle K1 fest, damit die Testzahl stimmt).

**Abnahme:** `swift test --filter AgentWorkTests`, `--filter AgentTranscriptTests`; Diff-Stichprobe: `agentTail`
prüft slug, sessionId und id selbst; `ModelName.display` gibt nie den Rohtext zurück.

**Dateien:** `AgentWork.swift` (Inhalt), `AgentTranscript.swift` (`runningWindow = 300`, `scanSubagents`, `agentStamp`,
`agentTail`, `runningSubagents` als Hülle, Meta liest `description`/`model`/`effort`). Nicht: `AgentSampler.swift` (K2b),
Tests, Ansicht, `AgentClassifier.swift`.

**Lösung (fest):**
1. `ModelName`/`model(tail:)` genau nach Vertrag; Zeilen wie `signals` teilen und von hinten parsen, beim ersten Treffer stoppen.
2. `scanSubagents`: Ablauf von `runningSubagents` (Anker: `func runningSubagents`, Schleife mit
   `age > -5 && age < Self.runningWindow`) übernehmen; `skip` und `memory.finished` ohne lstat überspringen; `lstats` je
   lstat auf jsonl; lstat scheitert (Datei fehlt) → id in `missing` (Review 14); Alter ≥ `runningWindow` (und > −5 s) →
   `expired`; Meta-Gedächtnis nach Stempel; `SubagentMeta` mit `description` (`agentDescription`) und `model`
   (`ModelInfo(model: display(meta.model), effort: effort(meta.effort))`, beide nil → nil). `running` sortiert (type, id).
3. `agentStamp`/`agentTail`: wie `readTail` (Anker `func readTail`), Pfad `<slug>/<sessionId>/subagents/agent-<id>.jsonl`.
4. `runningSubagents` = Hülle: `scanSubagents(skip: [])`, `running.map(\.type)` sortiert wie bisher.

**Vorbild:** `readTail` und `runningSubagents` in `AgentTranscript.swift`.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1a-Testliste, K2a); `AgentWork.swift`; `AgentTranscript.swift` ganz (460);
`AgentWorkTests.swift`, `AgentSubagentTests.swift` (Tests 1–9). (~1 300 Zeilen.)

**Fertig wenn:** `swift test --filter AgentWorkTests` → `Executed 10 tests, with 0 failures`;
`swift test --filter 'AgentSubagentTests/(testScan|testWindow299And301|testSkipCostsNoLstat|testHundredAgentsCapThirtyTwo|testAgentTail|testDescriptionControlAnd500)'`
→ `Executed 9 tests, with 0 failures`; `--filter AgentTranscriptTests` grün; `swift test` → `Executed 231 tests`, rot
nur Sampler-Tests 10–17 von `AgentSubagentTests`, `AgentLoadTests` und K1c-Klassen.
**Grenzen:** keine Tests ändern; keine neuen Lesewege außer `agentStamp`/`agentTail`; kein `realpath`; Obergrenzen gleich.
**Stoppsignal:** Ein Test verlangt Text aus einem Transkript oder einen Pfad außerhalb `projects/`, oder ein
`AgentTranscriptTests`-Test scheitert an `runningWindow = 300` (trotz Alter 400 aus K1a) → nicht raten, melden.
**Regeln:** „Für alle Karten“, besonders „Private Transkripte“ und „Dateizugriff“. **Größe:** 2 Dateien; ≤ 40 Aufrufe.

---

## K2b – Sampler: Zählung (auch geschlossen), Agent-Modelle, Hauptchat-Modell (Risiko-Karte, Teil 2; danach Z)

**Ziel:** Jeder Claude-Chat bekommt die Zahl laufender Agenten (auch geschlossen, billig), offen die Agent-Details
und das Modell des Hauptchats.

**Ausführer:** `umsetzer` sonnet hoch. **Danach Z** (`zweitblick`, private Transkripte) – K3 startet erst danach;
K4a1 darf nach K2b starten.
**Hängt ab von:** K2a.

**Abnahme:** `swift test --filter AgentSubagentTests`, `--filter AgentSamplerActivityTests`; Diff-Stichprobe: bei
`keepReport == false` kein Aufruf von `readTail`/`agentTail`, kein `transcriptAccesses += …` im Zählpfad.

**Dateien:** `AgentSampler.swift` (`annotate`, `transcriptSignals`, Zählung, `measure`, `dropTranscripts`, `stop`).
Nicht: `AgentWork.swift`, `AgentTranscript.swift` (K2a fertig), Tests, Ansicht, `AgentClassifier.swift`.

**Lösung (fest):**
1. Eigener Zähl-Cache je Chat-ID (R3) `agentCountCache: [String: (slug, sessionId, folder: Date, ids: [String],
   expired: Set<String>, missing: Set<String>, memory: SubagentMemory, running: [SubagentInfo])]` – wird von
   `dropTranscripts()` **nicht** geleert, nur von `stop()` und beim Verschwinden des Chats (Filter auf lebende Chat-IDs in
   **jedem** Lauf). `subagentCache` und `runningAgents(for:slug:sessionId:)` **löschen** (Review 7).
2. Je Claude-Chat mit passender Sitzung (wie in `annotate`) **in jedem Lauf**: `subagentsStamp` (+1 `subagentAccesses`);
   Liste nur bei neuem Ordnerstempel oder ohne Cache (+1), dabei `missing = []`; `scanSubagents(skip: expired ∪ missing)`
   nur wenn Ordner neu **oder** bekannte laufende Agenten **oder** ids außerhalb `finished ∪ expired ∪ missing`;
   `expired ∪= scan.expired`; `missing ∪= scan.missing` (Review 14: ohne jsonl bei unverändertem Ordner nie neu
   scannen; ein neuer Ordnerstempel prüft sie wieder); `subagentAccesses += scan.lstats + scan.metaReads`;
   `runningAgents = running.count`. Alle Chats, nicht nur busy (E22). Die Zählung erhöht **nur** `subagentAccesses`, nie
   `transcriptAccesses` (`testNoTranscriptAccessWhileClosed` prüft `transcriptAccesses == 0` geschlossen). `annotate`
   bleibt offen-only; die Zählung läuft vor dem `if keepReport`.
3. Offen: `subagents = running`; für Chats in `expanded` je Agent ohne vollständiges Meta-Modell: `agentModelCache[id]`
   (`(stamp: FileStamp, model: ModelInfo?)`); vorhanden mit Modell → nehmen; vorhanden ohne Modell und gleicher
   `agentStamp` → nichts lesen; sonst `agentTail` (+`agentTailReads`) → `model(tail:)`. Zusammenführen:
   `ModelInfo(model: meta.model ?? tail.model, effort: meta.effort ?? tail.effort)` (R4). Cache nur für laufende ids behalten.
4. Hauptchat: `transcriptCache` bekommt `model: ModelInfo?`; beim Neulesen `model(tail:) ?? altes model` (R5); `chat.model` setzen.
5. `dropTranscripts()`: `transcriptCache`, `agentModelCache` leeren; Zähl-Cache bleibt. `agents` nicht mehr setzen.

**Vorbild:** heutiges `runningAgents(for:slug:sessionId:)` (`AgentSampler.swift`, vor dem Löschen) für Cache-Aufbau;
`annotate` für die Sitzungs-Zuordnung.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1a-Testliste, K2b); `AgentSampler.swift` ganz (309);
`AgentTranscript.swift` Z. 40–80 und Bereich `func scanSubagents`…`func agentTail`; `AgentSubagentTests.swift`;
`AgentSamplerActivityTests.swift` Z. 100–135. (~1 100 Zeilen.)

**Fertig wenn:** `swift test --filter AgentSubagentTests` → `Executed 17 tests, with 0 failures`;
`--filter AgentTranscriptTests` und `--filter AgentSamplerActivityTests` grün; `swift test` → `Executed 231 tests`, rot
nur in `AgentLoadTests` und K1c-Klassen (solange K3/K4 offen).
**Grenzen:** keine Tests ändern; keine neuen Lesewege; Takt (`AgentCadence`) gleich; `runForQuit` unverändert.
**Stoppsignal:** Ein Test verlangt geschlossen Transkript-Inhalte oder `transcriptAccesses > 0` → nicht raten, melden.
**Regeln:** „Für alle Karten“, besonders „Private Transkripte“, „Lightweight“. **Größe:** 1 Datei; ≤ 40 Aufrufe.

---

## Z – `zweitblick` auf den Diff von K2a + K2b

**Ziel:** Unabhängige Prüfung des Lesers privater Transkripte und fremder `meta.json` (Risiko-Muster), bevor K3 baut.
**Ausführer:** `zweitblick` opus hoch. **Hängt ab von:** K2b. Parallel zu K4a1.
**Abnahme:** Bericht mit Befunden (hoch/mittel/niedrig, Datei + Anker); kein Code geändert.
**Dateien:** keine Änderung. Prüfgegenstand: `git diff -- Sources/Headroom/AgentWork.swift Sources/Headroom/AgentTranscript.swift Sources/Headroom/AgentSampler.swift`.
**Lesepaket:** diese Datei (Regeln, Vertrag, K2a, K2b); der Diff; `AgentTranscript.swift` Z. 247–460.
**Prüffragen:** Kann ein Wert aus `meta.json`/Transkript den Pfad aus `projects/` führen? Wird je `description` oder
Gesprächstext geloggt, als Fehlertext ausgegeben oder außerhalb von `SubagentInfo`/`SubagentMeta` gespeichert? Liest der
Sampler bei `keepReport == false` je `readTail`/`agentTail`? Wächst ein Cache ohne Grenze (ids verschwundener Chats,
`expired`, `missing`)? Bleibt `maxMetaFiles` je Chat und Lauf? Werden `model`/`effort` nur in feste Formen übernommen?
**Fertig wenn:** Bericht liegt vor. Hoher Befund → Fix-Karte vor K3, Nutzer informieren.
**Grenzen:** Nichts ändern. **Stoppsignal:** Diff liest außerhalb `projects/`/`sessions/` oder speichert Gesprächstext → sofort hoch melden.

---

## K3 – Last: GPU-Leser (IOKit), Lastgruppen, Anbindung nur bei offenem Dashboard

**Ziel:** `report.load` und `chat.childCPUPercent` bei offenem Dashboard, aus vorhandenen Messwerten plus einem
IOKit-Lesen je Takt; geschlossen kostet es nichts.

**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** K1b, K2b, Z (ohne hohen Befund). Parallel zu K4a1/K4a2/K4b
(getrennte Dateien).
**Abnahme:** `swift test --filter AgentLoadTests`; Diff-Stichprobe `IOKitGPUClients.read` (nur zwei Schlüssel, Freigaben)
und `HostTicks.read` (`vm_deallocate`).

**Dateien:** `AgentLoad.swift` (Inhalt), `AgentSampler.swift` (`measure`: Host-Ticks jeder Lauf; offen →
`childCPUPercent`, GPU, `load`). Nicht: `SystemSamplers.swift` (`GPUSampler`, `CPUSampler` bleiben), Tests, Ansicht.

**Lösung (fest):**
1. `IOKitGPUClients.read` (R1): `IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it)`;
   je Treffer `IORegistryEntryGetChildIterator(entry, kIOServicePlane, &children)`; nur Kinder mit
   `IOObjectConformsTo(child, "AGXDeviceUserClient")`; je Kind nur `IORegistryEntryCreateCFProperty` für
   `"IOUserClientCreator"` und `"AppUsage"` (nie `…CreateCFProperties`); `AppUsage` ist Array von Wörterbüchern: alle
   `accumulatedGPUTime` (Int/UInt64, ns) summieren; Name/PID über `parseCreator`. Jede Schleife in `autoreleasepool`;
   jedes `io_object_t` mit `IOObjectRelease` freigeben (Beschleuniger hier **nicht** behalten – anders als `GPUSampler`).
2. `GPURateMemory.rates` nach Vertrag; Zeit aus `ProcessInfo.processInfo.systemUptime`. Das Gedächtnis liegt im Sampler
   und wird in `dropTranscripts()` und `stop()` geleert (erster offener Lauf ohne Wert).
3. `AgentLoadRules.load`: **Claude** = Prozesse mit Pfad-Präfix `claudeAppPrefix` + alle Mitglieder von `.chat(.claude)`-Chats;
   Teile: „window“ (= App-Prozesse) und je Claude-Chat „<Tätigkeit> (<Name>)“ mit Tätigkeit aus
   `AgentActivityRules.processActivity` der Kinder (testing → „Testing“, building → „Building“, devServer → „Dev server“,
   sonst „chat“); die zwei größten. `claudeGPU` = Summe der Raten dieser PIDs (≤ 100), keine Rate → nil.
   **Chats** = Kinder (Mitglieder ohne `rootPID`) aller Chats (alle Werkzeuge, nicht left running); Teile „<Prozessname> ·
   <Name>“, die zwei größten. **Other** = eigene Prozesse außerhalb Claude/Chats, gruppiert nach erstem `*.app`-Pfadteil
   (ohne `.app`), sonst Prozessname; dazu `system` (`kernel_task` → „heat“); PIDs nur mit GPU-Rate (nicht in Prozessen/
   System) als „<Name> GPU“ mit GPU-Wert; je Teil ≥ 2 %, die drei größten. Name eines Chats: `project?.name`, sonst
   Titel (≤ 20), sonst „chat“ – alles über `AgentText.clean`. Prozent über `Share.percent(cpuPercent:cores:)`.
4. **System** (Entscheidung 5, Review 1): `HostCPUMemory.share` nach Vertrag; `HostTicks.read` wie
   `CPUSampler` (Anker `host_processor_info(` in `SystemSamplers.swift`): ein Aufruf `PROCESSOR_CPU_LOAD_INFO`, Werte als
   `UInt32(bitPattern:)` kopieren, `vm_deallocate` im `defer`. `CPUSampler.usagePercent` **nicht** nehmen (anderer Takt,
   eigene `previousTicks`). In `load`: `system = hostCPU.map { max(0, $0 − Σ Share.percent(cpuPercent:cores:)) }` über
   die Vereinigung aller PIDs aus `processes` und `system`-Liste, **je PID einmal** (Claude- und Chats-Gruppe überlappen;
   frische `top`-Werte wie WindowServer/`kernel_task` werden so mit abgezogen und stehen weiter einzeln in `other`).
   GPU-Raten gehen nicht in `system` ein.
5. Sampler: `HostTicks.read()` in **jedem** `measure` (offen und geschlossen, gleicher 3-s-Takt wie der Prozess-Scan,
   damit das Δ zum Δ der Prozess-CPU passt) und `hostCPU.share(ticks:)` fortschreiben; den Wert nur offen an `load`
   geben. `stop()` setzt `hostCPU = HostCPUMemory()`. Offen: `childCPUPercent` je Chat; `gpu.read()` genau einmal je
   offenem Lauf; `report.load = load(…)` mit `system` aus `run` und `hostCPU`. Geschlossen: kein `gpu.read()`, `load` nil.

**Vorbild:** `GPUSampler.entries()`/`sample()` (`SystemSamplers.swift` Z. 122–215) für IOKit-Aufrufe und Kommentarstil.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1b-Testliste, K3); `AgentLoad.swift`; `AgentLoadTests.swift`;
`AgentSampler.swift` ganz; `SystemSamplers.swift` Z. 1–110 und 122–230; `AgentTranscript.swift` Z. 67–80.
**Fertig wenn:** `swift test --filter AgentLoadTests` → `Executed 17 tests, with 0 failures`; `--filter AgentSubagentTests`
und `--filter AgentSamplerActivityTests` grün.
**Grenzen:** kein `ioreg`/`Process`; kein `top`; `ProcessScanner` nicht anfassen. **Stoppsignal:** `AGXDeviceUserClient`
nicht als Kind von `IOAccelerator` erreichbar (Lesen liefert am Gerät immer `[]`) → nicht raten, melden.
**Regeln:** „Für alle Karten“, „Lightweight“. **Größe:** 2 Dateien; ≤ 45 Aufrufe.

---

## K4a1 – Layout, Modell, Menüleiste (Gruppen, zweite Zeile, „n agents“)

**Ziel:** Die Layout-Logik (Gruppen mit Hysterese, Zeilen, zweite Zeile, Reserve) steht vollständig, das Modell führt
Gruppen und `aiWorking`, die Menüleiste zeigt „n agents“ mit fester Breite.

**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** K2b (Review 3). Parallel zu Z/K3.
**Abnahme:** `swift test --filter AgentsLayoutTests`, `--filter AgentsItemTests`; Diff-Stichprobe `MenuBarController`
(nur `aiWorking`, kein Pulsieren).

**Dateien:** `AgentsLayout.swift` (neue Funktionen), `MenuBarImages.swift` (Bereich `// MARK: - AI`),
`MenuBarController.swift` (Anker `model.menuBar.$aiBusy`, `redrawAI`), `MonitorModel.swift` (Anker `aiBusy` Z. 175,
`applyAgents`, `agentsDashboardClosed`, Zeile `if menuBar.aiBusy != busy`). Nicht: `AgentsView.swift`, Tests,
`agentSort` (K4a2). Alte `AgentSort`/`sorted`/`ordered`/`plan`/`detail(_:)`/`agentsText` **bleiben** (die Ansicht nutzt
sie bis K4a2).

**Lösung (fest):**
1. Layout: `signal` = leftRunning → `.leftRunning`; busy oder `runningAgents > 0` oder (status nil und activity ≠ nil)
   → `.working`; activity `.waitingForUser`/`.asking` → `.waiting`; sonst `.idle`. `AgentGroupMemory`: id zuletzt working
   (Zeit) merken; Gruppe working, solange `now − last < 10`. `rows`: Gruppe je Chat = `chat.kind == .leftRunning ?
   .leftRunning : (groups[chat.id] ?? .idle)` (Review 10: fehlender Eintrag = idle, left running immer letzte Gruppe);
   sortiert nach (Gruppe, Speicher absteigend, Name, id); eingefroren wie bisher `ordered`.
   `detail(_:cores:)`: left running → genau „Left running · no chat attached“ (Review 11); sonst
   `[ModelName.text(model)] + [activity.text (+ " · " + Share.label(p) wenn p = Share.percent(childCPU, cores) ≥ 5) oder
   "—"] + ["n agents working"/"1 agent working" wenn runningAgents > 0]`, Trenner „ · “; Rolle wird nicht mehr gezeigt.
   `rows`, `needed(for:expanded:)`, `agentDetail` und `pruneExpanded` vollständig (K1c-Tests 1–11 grün).
2. Modell: `agentGroups` aus `AgentGroupMemory` in `applyAgents` (nur mit Report), beim Schließen leeren;
   `aiWorking = summary.map { AIWorking(chats: $0.busyCount, subagents: $0.subagentCount) }` statt `aiBusy`.
3. Menüleiste (R7): Text nach Vertrag; `width = ceil(width("99 agents")) + 2`, linksbündig; Tooltip und
   Accessibility-Label `"Headroom — " + tooltip`. Kein Pulsieren. Alte `text(busy:)`/`image(busy:)` löschen.

**Vorbild:** `AIItemImage` (`MenuBarImages.swift` Z. 274–312); `testReserveOnlyGrowsOverThirtySeconds` für Reserve-Logik.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1c-Testliste, K4a1); `AgentsLayout.swift`; `MenuBarImages.swift` Z. 270–312;
`MenuBarController.swift` Z. 215–230, 580–600; `MonitorModel.swift` Z. 170–180, 995–1135; `AgentsLayoutTests.swift`;
`AgentsItemTests.swift`. (~900 Zeilen.)
**Fertig wenn:** `swift test --filter AgentsLayoutTests` → `Executed 21 tests, with 0 failures`;
`--filter AgentsItemTests` → `Executed 5 tests, with 0 failures`; `swift build` → `Build complete!`.
**Grenzen:** `AgentsView.swift` nicht anfassen; Tests nicht ändern. **Stoppsignal:** ein K1c-Sollwert widerspricht
dieser Formel → nicht raten, melden.
**Regeln:** „Für alle Karten“. **Größe:** 4 Dateien; ≤ 40 Aufrufe.

---

## K4a2 – Ansicht: Pulsieren, Spalten, Reihenfolge in der Liste, Snapshots

**Ziel:** Zeilen zeigen, wer arbeitet (pulsierender Punkt), stehen nach Gruppen und zeigen nur Speicher.

**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** K4a1.
**Abnahme:** `swift test --filter AgentsViewTests`; Snapshots ansehen.

**Dateien:** `AgentsView.swift`, `AgentsLayout.swift` (nur alte Funktionen löschen), `MonitorModel.swift` (Anker
`agentSort` Z. 388 und Lesen Z. 559), `AgentsViewTests.swift`/`SnapshotTests.swift` (nur `sort:` streichen, Snapshots ergänzen).

**Lösung (fest):**
1. Liste über `AgentsLayout.rows(chats, groups: groups, expanded: [], frozen:)` statt `plan`; die zweite Zeile über
   `detail(chat, cores: section.cores)`. `.agent`/`.more`-Zeilen zeichnet erst K4b (hier `expanded: []`).
   `AgentsDashboard`: `sort`/`onSort` raus, `groups` rein (Wrapper unten in `AgentsView.swift` reicht `model.agentGroups`).
   Danach `AgentSort`, `sorted`, `ordered`, `plan`, `detail(_:)`, `agentsText` in `AgentsLayout.swift` löschen,
   `agentSort` (+ Lesen aus Defaults) in `MonitorModel.swift` löschen.
2. Statuspunkt (Ziel 1, E26, R10): `AgentStatusDot` (10 × 40 pt Spalte, Punkt 7 pt Durchmesser) über `PulseLayerView`:
   arbeitet (`status == .busy`, oder status nil und activity ≠ nil) → gefüllter Kreis in Werkzeugfarbe
   (`AgentToolColor`), pulsierend `CABasicAnimation(keyPath: "opacity")` 1 → 0,35, `duration 0.8`, `autoreverses`,
   `repeatCount .infinity`, `isRemovedOnCompletion = false`, nur hinzufügen, wenn `animation(forKey: "pulse") == nil`;
   wartet → gefüllt, `Nebula.body`, ruhig; idle → Ring 1 pt `Nebula.mute`; left running → Quadrat 5 × 5 `Nebula.body`.
   Reduce Motion: `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`, live über
   `NSWorkspace.shared.notificationCenter` `accessibilityDisplayOptionsDidChangeNotification` (Beobachter im `deinit`
   entfernen); `static var reduceMotionOverride: Bool?` nur für Snapshots.
3. Spalten: Compute-Spalte und Sortierknöpfe weg; Kopf zeigt rechts nur „Memory“ (11 pt, `Nebula.mute`, rechtsbündig über
   der Spalte); `AgentColumns.compute` löschen.
4. Snapshots in `testRenderAgentsDashboard`: `agents-status` (busy Claude mit Modell, waiting, idle Codex, left running),
   `agents-status-reduce-motion` (gleich, `reduceMotionOverride = true`), `ai-item-0`, `ai-item-1`, `ai-item-99`
   (`writeDots`-Helfer, dunkel). `agents-12-compute` entfällt; übrige Namen bleiben.

**Vorbild:** `MetricColumn`/`AgentChatRow` (`AgentsView.swift` Z. 147–409).
**Lesepaket:** diese Datei (Regeln, Vertrag, K1c-Tests `AgentsViewTests`, K4a2); `AgentsView.swift` (446);
`AgentsLayout.swift`; `MonitorModel.swift` Z. 380–392, 555–562; `AgentsViewTests.swift`; `SnapshotTests.swift` (200).
(~1 300 Zeilen.)
**Fertig wenn:** `swift test --filter AgentsViewTests` → `Executed 7 tests, with 1 failure` (nur
`testLoadBlockKeepsHeight`, wird in K4c grün); `--filter AgentsLayoutTests` → 21/0; dann
`HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/shots-ma1e swift test --filter SnapshotTests/testRenderAgentsDashboard`
→ 5 neue PNGs; ansehen: kein Text abgeschnitten außer Titeln, „99 agents“ passt.
**Grenzen:** Fenster-Anpassung (`fitAgentListToScreen`, `ContentWindow`) unverändert; keine SwiftUI-`repeatForever`.
**Stoppsignal:** Pulsieren nur mit SwiftUI-Animation lösbar oder Höhe ändert sich ohne Reserve → melden.
**Regeln:** „Für alle Karten“, „Kein Springen“. **Größe:** 3 Quelldateien + 2 Testdateien (nur Anpassung); ≤ 45 Aufrufe.

---

## K4b – Ansicht: Rahmen, Aufklappen, Agentenzeilen, Reserve

**Ziel:** Hauptchats mit laufenden Agenten lassen sich aufklappen; darunter stehen die Agenten mit Modell/Stufe.

**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** K4a2.
**Abnahme:** `swift test --filter AgentsLayoutTests`, `--filter AgentsViewTests`; Snapshots ansehen.
**Dateien:** `AgentsView.swift`, `MonitorModel.swift` (Abschnitt `// MARK: Agenten`, `applyAgents`), `SnapshotTests.swift`.
**Lösung (fest):**
1. Hauptchat (`role == .main`): Rahmen `RoundedRectangle(cornerRadius: 6)` `strokeBorder(Nebula.mute, style:
   StrokeStyle(lineWidth: 1, dash: [3, 2]))` über dem bisherigen Hintergrund – immer, nicht nur mit Agenten.
2. Aufklapp-Pfeil ganz links (Spalte 12 pt, alle Zeilen, damit alles fluchtet): `chevron.right`/`chevron.down`, 8 pt,
   `Nebula.body`, nur wenn `runningAgents > 0`; Klickfläche 12 × 40 pt, `onToggle(chat.id)`; keine Animation.
3. Agentenzeile (40 pt, Einzug 24 pt, Hintergrund `Color.white.opacity(0.02)`, kein Rahmen, keine Speicherspalte):
   Statuspunkt pulsierend in `AgentToolColor.claude`; Zeile 1 `type` (12 pt, `Nebula.ink`) + „ “ + `description`
   (12 pt, `Nebula.body`), eine Zeile, hinten gekürzt; Zeile 2 `agentDetail` (10 pt, `Nebula.mute`, `monospacedDigit`).
   „+ n more“: 40 pt, Einzug 24 pt, 11 pt `Nebula.mute`.
4. Modell: `expandedAgentChats` (Speicher, nicht Platte, Standard leer); `toggleAgentChat` schaltet, zieht
   `agentReserve.grown(to: AgentsLayout.needed(for: agentReport, expanded:))` sofort nach und ruft `tickAgents()`
   (Modelle lesen, R4). `tickAgents` reicht `expanded` an `run`. `applyAgents`: Reserve über `needed(for:expanded:)`;
   `expandedAgentChats = AgentsLayout.pruneExpanded(expandedAgentChats, chats: report.chats)` (R12, Review 9); Zuklappen
   schrumpft die Reserve nicht (nur `grown(to:)`).
   Schließen: `expandedAgentChats = []`.
5. Snapshots: `agents-collapsed` (Hauptchat mit 3 Agenten, zu), `agents-expanded-3`, `agents-expanded-more` (12 Agenten → 8 + „+ 4 more“).
**Vorbild:** `AgentChatRow` (`AgentsView.swift`); `quitLeftRunning` für eine Modellhandlung mit anschließendem Lauf.
**Lesepaket:** diese Datei (Regeln, Vertrag, K1c-Tests 6–11, K4b); `AgentsView.swift`; `AgentsLayout.swift`;
`MonitorModel.swift` Z. 995–1118; `SnapshotTests.swift` Z. 78–200.
**Fertig wenn:** `swift test --filter AgentsLayoutTests` → 21/0; `--filter AgentsViewTests` → `Executed 7 tests, with 1 failure`
(nur `testLoadBlockKeepsHeight`, K4c); Snapshot-Lauf wie K4a2 →
3 neue PNGs; Höhe `agents-expanded-more` = Reserve 1 + 8 + 1 Zeilen.
**Grenzen:** Zustand nicht auf Platte; keine Höhenanimation. **Stoppsignal:** Fenster springt beim Zuklappen (Reserve schrumpft) → melden.
**Regeln:** „Für alle Karten“, „Kein Springen“. **Größe:** 3 Dateien; ≤ 40 Aufrufe.

---

## K4c – Ansicht: Last-Block, Systemwerte, Aufräumen

**Ziel:** Unter „This Mac“ steht in fester Höhe, wohin die Last geht (Claude, Chats, Other).

**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** K3 und K4b.
**Abnahme:** `swift test`; Snapshots ansehen; `grep -rn "chat\.agents\|\.agents = " Sources Tests` leer (Review 12;
`\.agents\b` träfe `Metric.agents`) – sonst verlässt sich die Karte auf den Compiler.
**Dateien:** `AgentsView.swift` (Block in `AgentHostSectionView`), `MonitorModel.swift` (Anker `refreshProcesses`, `tickAgents`),
`AgentClassifier.swift` (`agents` löschen), `SnapshotTests.swift` (Helfer `chat(…)`: Parameter `agents:` und
`chat.agents = agents` streichen; neue Snapshots).
**Lösung (fest):**
1. Block nur bei `section.isLocal`, zwischen `hostHeader` und Liste, Höhe genau `AgentsLayout.loadBlockHeight` (60 =
   6 + 3 × 16 + 6), auch wenn `load == nil`. Je Zeile: Name (11 pt, `Nebula.body`, Breite 48) · Wert (11 pt,
   `Nebula.ink`, `monospacedDigit`) · Teile (10 pt, `Nebula.mute`, eine Zeile, hinten gekürzt).
   Claude: „31 % CPU · 18 % GPU“ (ohne GPU nur „31 % CPU“), Teile „window 13 % · Testing (Sprachapp) 4 %“.
   Chats: „4 %“, Teile „vitest · Sprachapp, swift-build · Shooter“. Other: ohne Wert; Teile zuerst „System 14 %“
   (aus `load.system`, wenn nicht nil – Entscheidung 5, Review 1; bleibt Teil der Other-Zeile, damit der Block bei
   3 Zeilen = 60 pt bleibt), dann `other` wie „WindowServer 7 % · heat 8 %“; beides leer → „—“. `load == nil` → Werte „—“.
2. Systemwerte (R2): in `refreshProcesses` bei `includeSystem`
   `groups.flatMap(\.processes).filter { !$0.killable }` (Review 13: `AppGroup` hat keine `pid`, `ProcessEntry` schon)
   als `SystemLoad(pid: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent)` samt Zeit merken; `tickAgents` gibt sie an `run(system:)` nur, wenn ≤ 30 s alt,
   sonst `[]`. Kein zusätzlicher `scan`/`top`.
3. `AgentChat.agents` löschen (seit K2b ungenutzt).
4. Snapshots: `agents-load` (alle drei Zeilen gefüllt, mit GPU und `system`), `agents-load-pending` (`load` nil).
**Vorbild:** `hostHeader` (`AgentsView.swift` Z. 240–272).
**Lesepaket:** diese Datei (Regeln, Vertrag, K3 Nr. 3–4, K4c); `AgentsView.swift`; `AgentLoad.swift` Z. 1–40;
`MonitorModel.swift` Z. 894–930 und 1056–1070; `SnapshotTests.swift` Z. 78–200.
**Fertig wenn:** `swift test --filter AgentsViewTests` → `Executed 7 tests, with 0 failures`; `swift test` →
`Executed 231 tests, with 4 tests skipped and 0 failures`; Snapshot-Lauf → 2 neue PNGs.
**Grenzen:** `ProcessScanner` nicht anfassen; `includeSystem`-Regel nicht ändern. **Stoppsignal:** Systemwerte nur über
Änderung an `ProcessScanner` erreichbar → melden.
**Regeln:** „Für alle Karten“. **Größe:** 4 Dateien; ≤ 35 Aufrufe.

---

## K5 – Messung und Build (braucht den Nutzer für Klicks)

**Ziel:** Belegen, dass M-A1e leicht bleibt (R8), und die App bauen.
**Ausführer:** `umsetzer` sonnet hoch. **Hängt ab von:** allen Karten. Der Chat holt den Nutzer für jeden Klick.
**Abnahme:** `docs/architektur/messung-ma1e.md` mit Tabelle; `docs/architektur/messung-ma1e/reihe.csv`.
**Dateien:** neu `docs/architektur/messung-ma1e.md`, Rohdaten unter `docs/architektur/messung-ma1e/`. Kein Code.
**Schritte (fest):**
1. **Basis (R8) vor dem Bauen**, mit der laufenden alten App (Build ≤ HEAD vor M-A1e): `PID=$(pgrep -x Headroom)`;
   Nutzer öffnet das AI-Dashboard; nach 30 s
   `scripts/measure-ml1.sh $PID docs/architektur/messung-ma1e basis-offen` und
   `top -l 31 -s 1 -pid $PID -stats pid,cpu > docs/architektur/messung-ma1e/basis-cpu.txt` (Mittel der Proben 2–31).
   Ist die laufende App schon neu gebaut: Basis entfällt, absolute Grenzen gelten.
2. `./build.sh` (Exit 0); alte Instanz `osascript -e 'quit app "Headroom"'`, neue `open Headroom.app`; neue PID.
3. Geschlossen nach 5 min: `scripts/measure-ml1.sh $PID docs/architektur/messung-ma1e zu-5min`.
4. Offen 30 s mit ≥ 3 pulsierenden Zeilen (Nutzer sorgt für arbeitende Chats/Agenten): `measure-ml1.sh … offen`;
   `top -l 31 -s 1 -pid $PID -stats pid,cpu` (Headroom) und gleichzeitig `top -l 31 -s 1 -pid $(pgrep -x WindowServer) -stats pid,cpu`;
   dazu WindowServer 30 s bei geschlossenem Dashboard als Vergleich.
5. GPU-Gegenprobe (E24): bei offenem Dashboard Summe der GPU-Raten (Last-Block „Claude … GPU“ + Other-GPU) gegen
   `Device Utilization %` aus `ioreg -r -c IOAccelerator -d 1 | grep "Device Utilization"` (einmaliger Handbefehl, nicht im Code).
**Grenzwerte (R8):** offen Footprint ≤ Basis + 3 MB (ohne Basis ≤ 30 MB); Headroom-CPU ≤ 1 % eines Kerns (Mittel 30 s);
geschlossen nach 5 min ≤ 25,4 MB; WindowServer-Delta offen − zu ≤ 2 % eines Kerns; GPU-Summe ± 15 Punkte.
**Fertig wenn:** Protokoll mit allen Werten und je Grenzwert „ok/überschritten“; `swift test` → `Executed 231 tests, with 4 tests skipped and 0 failures`.
**Grenzen:** nichts am Code ändern. **Stoppsignal:** ein Grenzwert überschritten oder GPU-Gegenprobe scheitert → nicht
nachbessern, Zahlen melden (Plan: „Zurück zum Nutzer“).
**Regeln:** „Für alle Karten“. **Größe:** 2 Dateien (Protokoll, Rohdaten); ≤ 30 Aufrufe.

---

## Offen (Entscheidungen hier getroffen, Nutzer kann umstellen)

1. Ziel 2 vs. E17: die zweite Zeile zeigt „Main chat“ nicht mehr (Ziel 2 nennt nur `Modell · Stufe · Tätigkeit`).
2. Rahmen: immer bei Hauptchats, nicht erst mit Agenten (Ziel 2 lässt beides zu).
3. Gruppe „arbeitet“ auch für einen idle-Hauptchat mit laufenden Agenten (Hintergrund-Agenten, E22); der Punkt pulsiert
   dabei nicht, nur die Agentenzeilen.
4. „Akzentfarbe“ = Werkzeugfarbe (`AgentToolColor`); keine neue Farbe.
5. R2-Folge: Bei offenem AI-Dashboard laufen keine `top`-Werte (nur bei „Show everything“ oder offener CPU-Liste) –
   „heat“ und WindowServer-CPU erscheinen also selten; WindowServer kommt meist nur als „WindowServer GPU“.
6. Ziel 6 zeigt „ChatGPT 1 %“, E25 verlangt > 2 %: Grenze 2 % gilt.
7. R3: abgelaufene Agent-ids werden nie wieder geprüft – ein Agent, der nach > 300 s Stille weiterschreibt, zählt nicht mehr.

## Entscheidungen Hauptchat (2026-11-16) zu den Fragen 1–7
1. „Main chat“ entfällt in der zweiten Zeile – so.
2. Gestrichelter Rahmen an **jedem** Hauptchat – so.
3. Idle-Hauptchat mit laufenden Agenten: Gruppe „arbeitet“, Punkt pulsiert nicht – so.
4. Akzentfarbe = Werkzeugfarbe `AgentToolColor` – so.
5. **Geändert:** kein zusätzlicher `top`-Lauf. „Other“ bekommt zusätzlich eine Zeile **System** = Gesamt-CPU des Rechners (`host_processor_info`/`host_statistics` Δ-Ticks, im Prozess, kein Prozessstart) minus Summe aller eigenen gemessenen Prozesse, auf ≥ 0 begrenzt; Text `System 14 %` (WindowServer, Kernel, Wärme). Einzelnamen WindowServer/heat nur, wenn frische `top`-Werte (≤ 30 s) vorliegen (R2). Test mit synthetischen Ticks in K1b, Umsetzung in K3.
6. 2-%-Grenze gilt; Beispiel in Ziel 6 ist nur illustrativ.
7. Abgelaufene ids nie wieder prüfen – hingenommen.

Review eingearbeitet: 1–15 (`ai-dashboard-ma1e-review.md`, 2026-11-16).
