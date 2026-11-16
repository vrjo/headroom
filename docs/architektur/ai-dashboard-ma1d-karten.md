# M-A1d – Karten: Alle Chats, zweite Zeile „Rolle · Tätigkeit“

Quelle: `docs/architektur/ai-dashboard.md` §3 (Invarianten), §4 „M-A1d“ (E12–E19, Tätigkeiten, Abnahme,
Kartenhinweise), §5; `docs/CONCEPT-AI-DASHBOARD.md` §2.2, §2.3. Stand des Codes: Commit `4e20ad3`
(M-A1c drin: `AgentsLayout.swift`, `AgentsView.swift` mit Spalten und Werkzeug-Pille, Quit an „left running“).

## Reihenfolge

```
K1a (Transkript-Tests + Gerüst) ──► K2 (Leser + Abbildung, Risiko) ──► Z (zweitblick auf K2) ──┐
K1a ──► K1b (Sampler- + Layout-Tests, Gerüst dazu) ─────────────────────────────────────────────┴──► K3 (Sampler-Anbindung) ──► K4b (Bildschirmdeckel)
K1b ──► K4a (Layout + Ansicht + Snapshots)   parallel zu K2/Z/K3 möglich (getrennte Dateien) ─────────────────────────► K4b
```
- **Nacheinander:** K1a → K1b; K1a → K2 → Z → K3; K1b → K3. K2 braucht das Gerüst und die Tests aus K1a; K3 braucht
  die Funktionen aus K2, die Tests aus K1b und darf erst nach Z starten (ein hoher Befund in Z ändert womöglich die
  Leser-Schnittstelle).
- **Parallel möglich:** K2 (und danach Z) parallel zu K1b – getrennte Dateien (K2: `AgentTranscript.swift`,
  `AgentSessions.swift`; K1b: `AgentSampler.swift`, `AgentsLayout.swift`, zwei Testdateien). K4a erst nach **K1b**
  (braucht dessen `AgentsLayoutTests` und den `slots`-Stub), dann parallel zu K2/Z/K3 (Dateien `AgentsLayout.swift`,
  `AgentsView.swift`, `AgentsViewTests.swift`, `SnapshotTests.swift` – keine davon fassen K2/K3 an). K4b erst nach K4a
  **und** K3 (`AgentsView.swift` mit K4a, `MonitorModel.swift` mit K3).
- **Rechenlast:** alle Karten bauen im selben `.build` (SwiftPM sperrt). Nie zwei `swift build`/`swift test`
  gleichzeitig. Scheitert ein Build an einer Datei **außerhalb** der eigenen Karte (paralleler Kollege mitten in
  der Arbeit): diese Datei nicht anfassen, 2 Minuten warten, neu bauen; nach dem dritten Mal melden.
- **Schnitt-Abweichung vom Plan:** K4 ist in **K4a** (Zeilen, zweite Zeile, Scrollen mit festem Deckel-Parameter,
  Snapshots) und **K4b** (Deckel aus dem Bildschirm: Modellwert + zwei Fenster) geteilt – K4 hätte 7 Dateien
  berührt, davon 3 im heiklen Fenster-Anpassungsweg (`fitToContent`, Absturzgeschichte in `SharedViews.swift`
  `ContentWindow`). Getrennt bleibt jede Karte bei ≤ 5 Dateien.
- **Schnitt K1:** K1 ist in **K1a** (Gerüst `AgentTranscript.swift`, Felder in `AgentChat`/`SessionFile`,
  `AgentTranscriptTests`) und **K1b** (Gerüst in `AgentSampler.swift`/`AgentsLayout.swift`, `AgentSamplerActivityTests`,
  `AgentsLayoutTests`) geteilt – je 4 Dateien, je ein Durchgang.
- **Zwischenstände (gewollt):** nach K1a ist `swift test` rot nur in `AgentTranscriptTests`; nach K1b zusätzlich in
  `AgentSamplerActivityTests` und sechs `AgentsLayoutTests` (Liste in K1b; `AgentTranscriptTests` ist dann rot oder,
  falls K2 schon fertig ist, grün). Nach K2
  zeigt die App noch nichts Neues. Nach K4a vor K3 zeigt die App die zweite Zeile mit `—`/`Main chat · —` (noch
  keine Tätigkeit). Nach K4a vor K4b scrollt die Liste in der App nicht (Deckel unendlich), sie wächst wie bisher.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Nicht anfassen:** `Sources/Headroom/ProcessScanner.swift`, `Notifier.swift`, `LeftRunningQuit.swift`, der
  Abschnitt `// MARK: Beenden` in `MonitorModel.swift`, `AgentClassifier.classify` (Regeln), `Codex Image *.png`,
  `docs/`. Nichts committen. Plan §5: Will eine Karte `ProcessScanner` oder den Beenden-Pfad ändern → anhalten, melden.
- **Tests aus K1a/K1b sind fest.** Spätere Karten ändern `AgentTranscriptTests.swift`, `AgentSamplerActivityTests.swift`
  und die in K1b geänderten Tests in `AgentsLayoutTests.swift` **nicht**. Hält eine Karte einen K1a/K1b-Test für falsch:
  nicht ändern, melden (Test, Sollwert, Begründung).
- **Private Transkripte (E12):** Aus Transkripten werden nur Strukturfelder gelesen (`type`, `isSidechain`,
  `permissionMode`, `message.stop_reason`, `message.content[].type`, `tool_use.id`/`name`, `tool_use.input.command`,
  `tool_result.tool_use_id`) und sofort auf Enum-Werte abgebildet. Kein Gesprächs- oder Kommandotext wird
  gespeichert (kein Feld, kein Cache, keine Rückgabe als `String`), geloggt (`print`, `os_log`, `NSLog`) oder
  angezeigt. Fehlermeldungen von Tests nennen keine Dateiinhalte.
- **Nur synthetische Daten:** Tests bauen Transkripte, `meta.json` und Sitzungsdateien selbst in einem
  Temp-Ordner (`FileManager.default.temporaryDirectory`, `addTeardownBlock` löscht). **Nie** Dateien unter
  `~/.claude` öffnen, kopieren oder auflisten – weder im Test noch beim Ausprobieren. Texte in Fixtures: `"synthetic"`.
- **Dateizugriff (E13, Plan §3):** nur `open(… O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstat` (reguläre Datei) bzw.
  `lstat` (kein Symlink); Pfadteile aus fremden Dateien nur nach `TranscriptDirectory.isSafeID`; jede öffentliche
  Methode von `TranscriptDirectory` prüft ihre Pfadteile (slug, sessionId, jede id) **selbst**, auch wenn der Aufrufer
  schon geprüft hat; Lesen ganzer Dateien höchstens Grenze + 1 Byte, mehr → nil; Obergrenzen aus
  dem Vertrag nie erhöhen. Vorbild ist `SessionDirectory.read(pid:)` in `AgentSessions.swift:105–124` (Lesegrenze Z. 116–122).
- **E4 Namensgleichheit:** In Dateien mit `import ProcessCore` heißt der ProcessCore-Typ immer
  `ProcessCore.ProcessIdentity`; den Headroom-Typ dort nicht beim Namen nennen.
- **Texte aus fremden Quellen** (Titel, Projektname, Pfade, Prozessnamen, `agentType`) nur über `AgentText.clean`.
- **Kein Springen (PROJECT-STATE §3, DASH §2.3):** Höhe hängt nur an Modellzuständen in **beiden** Watch-Listen
  (`TransientPanel.watchContentSize`, `FloatingWindow.watchContentSize`); keine Animation bei Höhenänderung;
  Zahlen `monospacedDigit`; Reihenfolge eingefroren, solange der Zeiger in der Liste ist.
- **Farben:** Menge = Weiß abgestuft (`Nebula.ink/body/mute`), Werkzeugfarben aus `AgentToolColor`. Keine neuen
  Farben, keine Icons in Zeilen.
- App-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*).
- Swift 5.9-Sprachmodus: keine nachgestellten Kommas in Argumentlisten, kein `if`/`switch` als Ausdruck, keine
  Swift-6-Mittel. Tests nie mit `UserDefaults.standard`, nie `MonitorModel.shared` (außer Snapshot-Tests).
- Testlauf im Repo-Wurzelordner, Pfad in Anführungszeichen: `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && …`.

## Vertrag (gilt für K1a–K4b – Namen und Signaturen genau so)

**`Sources/Headroom/AgentTranscript.swift`** (neu, nur `import Foundation`; Gerüst K1a, Inhalt K2):
```swift
/// Tätigkeit eines Chats (E12): fester Wert, der Text kommt aus dem Code, nie aus dem Transkript.
enum AgentActivity: String, Equatable, CaseIterable {
    case waitingForUser, asking, delegating, testing, building, git, running,
         editing, reading, researching, planning, working, idle
    /// K1a vollständig: "Waiting for you", "Asks you", "Delegating", "Testing", "Building", "Git",
    /// "Running command", "Editing", "Reading", "Researching", "Planning", "Working", "Idle".
    var text: String { get }
}

/// Rolle (E17). Nur „Hauptchat“ ist belegt unterscheidbar.
enum AgentRole: String, Equatable {
    case main
    var text: String { get }          // K1a vollständig: "Main chat"
}

/// Prozess-Tätigkeit (E18) aus den Namen der Mitgliedsprozesse.
enum ProcessActivity: Equatable { case testing, building, devServer }

/// Was das Transkript-Ende hergibt – nur Strukturwerte, kein Text (E12). Genau diese drei Felder.
struct TranscriptSignals: Equatable {
    var endedTurn = false             // letzte verwertbare Zeile: assistant mit stop_reason "end_turn"
    var tool: AgentActivity? = nil    // Abbildung des letzten tool_use im laufenden Zug
    var planMode = false              // letzte user-Zeile mit permissionMode hat "plan"
}

/// Cache-Schlüssel (E15).
struct FileStamp: Equatable { let modified: Date; let size: Int64 }

/// Ergebnis eines Tail-Lesens. fromFileStart = Lesebeginn bei Offset 0 (erste Zeile ist vollständig).
struct TranscriptTail: Equatable { let data: Data; let fromFileStart: Bool }

/// Gelesene meta.json eines laufenden (nicht beendeten) Subagenten; stamp = lstat (mtime, Größe) der meta.json.
struct SubagentMeta: Equatable { let stamp: FileStamp; let name: String }   // name = agentName(agentType)

/// Gedächtnis je Chat über Läufe hinweg (Sampler hält es in subagentCache, E15/E16). Kein Transkript-Text.
struct SubagentMemory: Equatable {
    var finished: Set<String> = []            // ids mit finished == true: nie wieder lstat, nie wieder lesen
    var metas: [String: SubagentMeta] = [:]   // id → zuletzt gelesene meta.json (nur nicht beendete)
}

/// Reine Abbildungen (E12, E14, E18). Kein Dateizugriff.
enum AgentActivityRules {
    static let testProcesses: Set<String>     // xctest, swiftpm-testing-helper, vitest, jest, pytest
    static let buildProcesses: Set<String>    // swift-build, swiftc, swift-frontend, clang, xcodebuild, tsc, cargo, make
    static let devServerProcesses: Set<String> // vite, next, webpack
    static func processActivity(names: [String]) -> ProcessActivity?
    static func bashActivity(_ command: String) -> AgentActivity            // .testing/.building/.git/.running
    static func toolActivity(name: String, command: String?, open: Bool) -> AgentActivity?
    /// nil = keine einzige verwertbare user/assistant-Zeile → Tätigkeit unbekannt (kein Nachlesen).
    static func signals(tail data: Data, fromFileStart: Bool) -> TranscriptSignals?
    static func combine(status: AgentStatus?, transcript: TranscriptSignals?, process: ProcessActivity?) -> AgentActivity?
    /// AgentText.clean, dann höchstens 20 Zeichen, getrimmt; nil/leer → "agent".
    static func agentName(_ raw: String?) -> String
}

/// Zugriff auf ~/.claude/projects (E13, E14, E16). Injiziert wie SessionDirectory (E2).
struct TranscriptDirectory {
    static let tailBytes = 65_536
    static let maxMetaFiles = 32          // meta.json-Lesevorgänge je Chat und Aufruf (Cache-Treffer zählen nicht)
    static let maxMetaBytes = 65_536      // gelesen werden höchstens maxMetaBytes + 1 Bytes; mehr → nicht laufend
    static let maxSubagentListing = 16_384 // reiner Sicherheitsdeckel der Ordnerliste (echt ≤ ~600 je Chat)
    static let runningWindow: TimeInterval = 120
    let url: URL                          // …/.claude/projects (selbst nicht geprüft: Temp-Ordner liegen unter /var → /private/var)
    /// [A-Za-z0-9_-]{1,64}, nur ASCII.
    static func isSafeID(_ text: String) -> Bool
    /// nicht leer, ≤ 255 Zeichen, nur ASCII [A-Za-z0-9-] (so baut ProjectResolver.slug).
    static func isSafeSlug(_ text: String) -> Bool
    /// Jede Methode unten prüft slug (isSafeSlug), sessionId und jede id (isSafeID) selbst; unsicher → nil bzw. [].
    /// url/<slug>/<sessionId>.jsonl; nil, wenn slug oder sessionId nicht sicher.
    func transcriptURL(slug: String, sessionId: String) -> URL?
    /// lstat: <slug> echter Ordner (kein Symlink), Datei regulär (kein Symlink) → (mtime, Größe); sonst nil.
    func stamp(slug: String, sessionId: String) -> FileStamp?
    /// open O_NOFOLLOW|O_NONBLOCK, fstat regulär, pread der letzten tailBytes (Offset max(0, size − tailBytes)).
    func readTail(slug: String, sessionId: String) -> TranscriptTail?
    /// lstat url/<slug>/<sessionId>/subagents: alle drei Ebenen echte Ordner → mtime; sonst nil.
    func subagentsStamp(slug: String, sessionId: String) -> Date?
    /// Namen "agent-<id>.meta.json" im subagents-Ordner, id sicher; aufsteigend sortiert, höchstens
    /// maxSubagentListing (kein fachlicher Deckel – der liegt hinter dem Frische-Filter in runningSubagents).
    func subagentIDs(slug: String, sessionId: String) -> [String]
    /// Läuft = agent-<id>.jsonl regulär (lstat, kein Symlink) mit now − mtime < runningWindow UND meta.json
    /// regulär ohne finished == true. Ablauf: ids aus memory.finished überspringen (kein lstat); übrige per lstat
    /// auf frische jsonl filtern; frische nach jsonl-mtime absteigend, bei Gleichstand id aufsteigend; je frischer id
    /// lstat meta.json → Stempel; gleich memory.metas[id].stamp → Name aus dem Gedächtnis (kein Lesen); sonst lesen,
    /// höchstens maxMetaFiles Lesevorgänge je Aufruf. finished == true → in memory.finished, aus metas entfernen.
    /// Rückgabe: Namen der laufenden Agenten, sortiert mit `<`.
    func runningSubagents(slug: String, sessionId: String, ids: [String], now: Date,
                          memory: inout SubagentMemory) -> [String]
}
```

**`Sources/Headroom/AgentClassifier.swift`** `struct AgentChat` (K1a, hinter `cpuPercent`, Z. 27):
```swift
    /// M-A1d, gesetzt vom Sampler nur bei offenem Dashboard. Enum/sortierte Namen, keine Zeitstempel:
    /// AgentChat ist Equatable und treibt das Neuzeichnen – nichts darf je Lauf flackern.
    var activity: AgentActivity? = nil
    var role: AgentRole? = nil
    var agents: [String] = []      // laufende Subagenten (agentType, bereinigt), sortiert
```

**`Sources/Headroom/AgentSessions.swift`** `struct SessionFile` (K1a Feld, K2 Lesen):
```swift
    /// Nur wenn TranscriptDirectory.isSafeID – sonst nil. Wird nie angezeigt.
    var sessionId: String? = nil
```

**`Sources/Headroom/AgentSampler.swift`** (K1b Gerüst, K3 Inhalt):
```swift
    private(set) var transcriptReads = 0      // Aufrufe von readTail
    private(set) var transcriptAccesses = 0   // jeder Aufruf einer TranscriptDirectory-Methode
    /// Transkript- und Subagenten-Cache leeren (Dashboard zu, E15).
    func dropTranscripts()
```
Init bleibt unverändert: `TranscriptDirectory(url: projectsDirectory)` (Tests injizieren `projectsDirectory` schon).

**`Sources/Headroom/AgentsLayout.swift`** (K1b Gerüst, K4a Inhalt):
```swift
struct AgentRowsPlan: Equatable { let rows: [AgentChat] }      // K4a: `more` und `AgentMore` entfallen
enum AgentsLayout {
    static let rowHeight: Double = 40                           // K1b setzt 28 als Gerüst, K4a 40; maxRows entfällt (K4a)
    /// Zeilen-Plätze einer Rechner-Liste: max(reserve.rows, used, 1). Einzige Quelle für Ansicht (K4a) und
    /// Modell-Deckel (K4b) – rechnen beide verschieden, pendelt das Fenster.
    static func slots(reserve: AgentsReserve, used: Int) -> Int
    static func plan(_ chats: [AgentChat], by sort: AgentSort, frozen: [String]?) -> AgentRowsPlan  // alle Chats
    static func needed(for report: AgentReport?) -> AgentsReserve   // rows = max(1, chats.count)
    /// Zweite Zeile (E19, Plan „Aufbau der Zeile“).
    static func detail(_ chat: AgentChat) -> String
    /// "1 agent: a" · "2 agents: a, b" · "4 agents: a, b +2"; leer → nil. Namen über AgentText.clean.
    static func agentsText(_ names: [String]) -> String?
    /// min(max(slots, 1) · rowHeight, max(ceiling, 3 · rowHeight))
    static func listHeight(slots: Int, ceiling: Double) -> Double
}
```

**`Sources/Headroom/AgentsView.swift`** (K4a): `AgentsDashboard` bekommt `var listCeiling: Double = .greatestFiniteMagnitude`
(hinter `armedID`), reicht ihn an `AgentHostSectionView` weiter. (K4b): `AgentsView` übergibt `model.agentListCeiling`.

**`Sources/Headroom/MonitorModel.swift`** (K4b):
```swift
    @Published private(set) var agentListCeiling: Double = .greatestFiniteMagnitude
    func fitAgentListToScreen()    // Höhe über AgentsLayout.slots(reserve: agentReserve, used: agentReport?.chats.count ?? 0)
```

---

## K1a – Transkript-Tests rot und Gerüst (Leser, Abbildung, Angriffsfälle, Subagenten)

**Ziel:** Alle Sollwerte für Leser, Abbildung und Angriffsfälle als Tests, bevor eine Zeile Logik steht
(Risiko-Muster: fremde Pfade, private Transkripte). Das Gerüst aus dem Vertrag sorgt dafür, dass alles baut, die
neuen Tests **rot** und die alten grün laufen.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts.

**Abnahme:** `swift build` → `Build complete!`; `swift test 2>&1 | grep -E "error: -\[|failed \("` nennt nur
Tests aus `AgentTranscriptTests`; Stichprobe: `AgentTranscript.swift` hat keine Logik (nur Stubs), Fixtures sind
synthetisch (`grep -c synthetic`), kein Pfad unter `~/.claude` in den Tests (`grep -n '\.claude' Tests/HeadroomTests/AgentTranscriptTests.swift`
zeigt nur Teilstrings in konstruierten Temp-Pfaden oder nichts).

**Dateien:**
- neu `Sources/Headroom/AgentTranscript.swift` – Gerüst laut Vertrag: alle Typen (auch `SubagentMeta`,
  `SubagentMemory`); `AgentActivity.text` und `AgentRole.text` **vollständig**; die drei Process-Sets vollständig
  (Namen aus dem Vertrag); alle Konstanten mit Vertragswert; alle Funktionen als Stubs: `isSafeID`/`isSafeSlug` →
  `false`, `transcriptURL`/`stamp`/`readTail`/`subagentsStamp` → `nil`, `subagentIDs`/`runningSubagents` → `[]`
  (`memory` unberührt), `processActivity`/`toolActivity`/`signals`/`combine` → `nil`, `bashActivity` → `.running`,
  `agentName` → `""`. Kopfkommentar: „Gerüst aus K1a, Inhalt in K2 (M-A1d)“.
- geändert `Sources/Headroom/AgentClassifier.swift`: nur die drei Felder in `struct AgentChat` (Z. 8–33, hinter
  `cpuPercent`), sonst nichts.
- geändert `Sources/Headroom/AgentSessions.swift`: nur `var sessionId: String? = nil` als letztes Feld von
  `SessionFile` (hinter `title`, Z. 35). `parse` bleibt unverändert (K2).
- neu `Tests/HeadroomTests/AgentTranscriptTests.swift` (37 Tests).
- nicht anfassen: `AgentSampler.swift`, `AgentsLayout.swift` (K1b), übrige Quellen und Tests,
  `Tests/HeadroomTests/Fixtures/` (echte Sitzungs-Fixtures bleiben).

**Vorbild:** `AgentSessionTests.swift` (`makeTempDirectory`, `testSymlinkAndFifoAreNotRead` Z. 65–81 mit `mkfifo`
und Zeitgrenze); mtime per `FileManager.default.setAttributes([.modificationDate: …])` wie `AgentSamplerTests.swift` Z. 81–113.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1a); `AgentSessions.swift` ganz (125); `AgentClassifier.swift`
Z. 1–55; `AgentSessionTests.swift` Z. 1–20, 60–90; `AgentSamplerTests.swift` Z. 81–113.

**Zeilen-Bausteine für Fixtures** (private Helfer in `AgentTranscriptTests`, per `JSONSerialization` gebaut, eine
Zeile je Aufruf, `"\n"` am Ende; K1b kopiert dieselben Helfer nach `AgentSamplerActivityTests`):
- `prompt(mode: String? = nil)` → `{"type":"user","permissionMode":<mode, nur wenn gesetzt>,"message":{"role":"user","content":"synthetic"}}`
- `result(_ id: String, mode: String? = nil)` → `{"type":"user",…,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":id,"content":"synthetic"}]}}`
- `use(_ id: String, _ name: String, command: String? = nil, sidechain: Bool = false)` → `{"type":"assistant","isSidechain":sidechain,"message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":id,"name":name,"input":{"command":command}}]}}` (ohne `command` leeres `input`)
- `text(stop: String?)` → assistant mit `content` `[{"type":"text","text":"synthetic"}]`, `stop_reason` = stop oder JSON-null
- `thinking()` → assistant, `stop_reason` `"tool_use"`, `content` `[{"type":"thinking","thinking":"synthetic"}]`
- `noise(_ type: String)` → `{"type":type}`; `blob()` → `{"type":"api-request-blob","message":<das `message`-Objekt aus `use("b1","Bash",command:"swift build")`>}`
  (nur das innere `message`-Objekt, nicht die ganze Zeile)
- `sig(_ lines: [String], start: Bool = true)` → `AgentActivityRules.signals(tail: Data(lines.joined().utf8), fromFileStart: start)`

**Tests zuerst – `AgentTranscriptTests`** (37 Tests; `runningSubagents` immer mit `memory: &m`, `var m = SubagentMemory()`
frisch je Aufruf, wenn nicht anders gesagt; Ordner `projects` = Temp-Ordner, Slug `"-Users-test-p"`, Sitzung `"s1"`):
1. `testSafeIDPattern`: true für `"a1B2_-"`, `"0478d35d-0ea1-4937-a376-3202657455cc"`, 64×`"a"`; false für 65×`"a"`, `""`,
   `"../x"`, `"a/b"`, `"a.b"`, `"a b"`, `"ä"`, `"a\u{0}"`, `".."`.
2. `testSafeSlug`: true `"-Users-test-p"`, 255×`"a"`; false `""`, `"a/b"`, `".."`, `"a.b"`, 256×`"a"`.
3. `testTranscriptURLStaysUnderProjects`: `("-Users-test-p","s1")` → `projects/-Users-test-p/s1.jsonl` (Vergleich `.path`);
   nil für `("-Users-test-p","../x")`, `("..","s1")`, `("-Users-test-p","")`, `("a/b","s1")`.
4. `testSessionIdParsed`: `SessionFile.parse` mit `{"pid":7,"procStart":"Sat Nov 14 20:49:20 2026","name":"T","sessionId":X}`,
   `expectedPID: 7`: X=`"abc-123"` → `"abc-123"`; X=`"../evil"`, `"a/b"`, `""`, 65×`"a"`, Zahl `5` → `sessionId == nil`,
   aber `title == "T"` (Datei bleibt gültig); ohne Feld → nil.
5. `testReadsWholeSmallFile`: Datei = `text(stop:"end_turn")` allein → `readTail` liefert `data.count` == Dateigröße,
   `fromFileStart == true`; `signals` → `endedTurn == true`.
6. `testExactly64KBAndOneByteMore`: erste Zeile `use("t1","Edit")`, zweite `{"type":"attachment","pad":"xxx…"}`,
   `pad` so lang, dass die Datei **genau 65 536 Bytes** hat → `fromFileStart == true`, `data.count == 65_536`,
   `signals?.tool == .editing`. Dann `pad` + 1 Zeichen (65 537 Bytes) → `fromFileStart == false`, `data.count == 65_536`,
   `signals == nil` (erste Zeile angeschnitten und verworfen, Rest Rauschen).
7. `testEmptyFile`: leere Datei → `readTail?.data.isEmpty == true`; `signals(tail: Data(), fromFileStart: true) == nil`.
8. `testOversizedSingleLineIsUnknown`: eine Zeile `use("t1","Bash",command: 70 000×"x")` + `"\n"` → `readTail` liefert
   65 536 Bytes, `fromFileStart == false`; `signals == nil`.
9. `testSymlinkTranscriptRefused`: `s1.jsonl` als Symlink auf eine gültige Datei im Temp-Ordner → `stamp == nil`, `readTail == nil`.
10. `testDirectoryInsteadOfFileRefused`: `s1.jsonl` ist ein Ordner → `stamp == nil`, `readTail == nil`.
11. `testSymlinkedProjectFolderRefused`: `projects/-Users-test-p` ist Symlink auf einen Ordner mit gültiger `s1.jsonl` → beide nil.
12. `testFifoDoesNotBlock`: `mkfifo` an `s1.jsonl` → `stamp == nil`, `readTail == nil`, Dauer < 2 s.
13. `testStampChangesWithSize`: zweimal `stamp` ohne Änderung gleich; nach Anhängen einer Zeile `size` größer, Stempel ≠.
14. `testEndTurn`: `[prompt(), text(stop:"end_turn")]` → `endedTurn == true`, `tool == nil`.
15. `testNoiseAtEndSkipped`: `[text(stop:"end_turn"), noise("attachment"), noise("system"), noise("last-prompt"),
    noise("agent-name"), noise("api-request"), blob(), noise("file-history-snapshot"), noise("mode"),
    use("t9","Edit",sidechain:true)]` → `endedTurn == true`, `tool == nil`.
16. `testOpenAskIsAsking`: `[use("t1","AskUserQuestion")]` → `.asking`.
17. `testAnsweredAskIsNotAsking`: `[use("t1","AskUserQuestion"), result("t1")]` → `tool == nil`, `endedTurn == false`.
18. `testOpenAgentIsDelegating`: `[use("t2","Agent")]` → `.delegating`; `[use("t2","Task")]` → `.delegating`;
    `[use("t2","Agent"), result("t2")]` → `tool == nil`.
19. `testToolMapping` (je eine offene Zeile `use("t1", name)`): Edit, Write, MultiEdit, NotebookEdit → `.editing`;
    Read, Grep, Glob → `.reading`; WebSearch, WebFetch → `.researching`; ExitPlanMode, `mcp__ccd_turn__update_plan` →
    `.planning`; TodoWrite, `mcp__other__thing` → `nil`. Geschlossen `[use("t1","Edit"), result("t1")]` → `.editing`.
20. `testLastToolUseCounts`: `[use("t1","Read"), result("t1"), thinking(), use("t2","Edit")]` → `.editing`;
    `[thinking(), text(stop: nil), use("t3","Bash",command:"git status")]` → `.git`.
21. `testTurnBoundary`: `[use("t1","Edit"), result("t1"), text(stop:"end_turn"), prompt()]` → `tool == nil`, `endedTurn == false`;
    `[use("t1","Edit"), result("t1"), prompt()]` → `tool == nil`.
22. `testPlanMode`: `[prompt(mode:"plan")]` → `planMode == true`; `[prompt(mode:"auto")]` → false;
    `[prompt(mode:"plan"), prompt(mode:"auto")]` → false; `[prompt(mode:"auto"), use("t1","Read"), result("t1", mode:"plan")]` → true.
23. `testBrokenJSONSkipped`: `[use("t1","Edit"), "{not json\n", "garbage\n"]` → `.editing`; nur Kaputtes → `nil`.
24. `testCutFirstLineDropped`: `[use("t1","Edit"), noise("attachment")]` mit `start: false` → `nil`; mit `start: true` → `.editing`.
25. `testPartialLastLineSkipped`: `text(stop:"end_turn")` + `"{\"type\":\"assis"` (ohne Zeilenende) → `endedTurn == true`.
26. `testSignalsHoldNoText`: `Mirror(reflecting: TranscriptSignals()).children.map(\.label)` == `["endedTurn","tool","planMode"]`.
27. `testBashMapping` (Tabelle `bashActivity`): `.testing` für `"swift test"`, `"swift test --filter X"`, `"cd /tmp/x && swift test"`,
    `"FOO=1 BAR=2 swift test"`, `"xcodebuild test -scheme A"`, `"pytest -q"`, `"npm test"`, `"pnpm test"`, `"yarn test"`,
    `"npm run test"`, `"vitest run"`, `"jest"`, `"cargo test"`, `"swift build && swift test"`, `"swift test | tail -5"`,
    `"swift test || true"`, `"cd x\nswift test"`; `.building` für `"swift build"`, `"xcodebuild -scheme A build"`, `"make"`,
    `"make -j8 all"`, `"./build.sh"`, `"./scripts/build.sh release"`, `"npm run build"`, `"cargo build --release"`, `"tsc -p ."`,
    `"git add . && swift build"`, `"swift build 2>&1 | tail"`; `.git` für `"git status"`, `"gh pr view"`, `"/usr/bin/git log"`,
    `"swift test; git status"`, `"git"`; `.running` für `"ls -la"`, `""`, `"cd /tmp"`, `"echo hi | grep h"`, `"swift --version"`.
28. `testBashToolUsesCommand`: `toolActivity(name:"Bash", command:"swift test", open:true) == .testing`;
    `command: nil` → `.running`; `toolActivity(name:"AskUserQuestion", command:nil, open:false) == nil`.
29. `testCombinePriority` (Tabelle `(status, signals, process) → Soll`; `S(...)` = `TranscriptSignals(...)`):
    `(.idle, S(endedTurn:true), nil)` → waitingForUser · `(.idle, S(endedTurn:true), .testing)` → waitingForUser ·
    `(.busy, S(tool:.asking), .building)` → asking · `(.idle, S(tool:.asking), nil)` → asking ·
    `(.busy, S(tool:.editing), .testing)` → testing · `(.busy, S(tool:.editing), .building)` → building ·
    `(.busy, S(tool:.editing), nil)` → editing · `(.busy, S(tool:.delegating), nil)` → delegating ·
    `(.busy, S(planMode:true), nil)` → planning · `(.busy, S(tool:.editing, planMode:true), nil)` → editing ·
    `(.busy, S(), .devServer)` → running · `(.busy, S(tool:.reading), .devServer)` → reading ·
    `(.busy, nil, nil)` → working · `(.idle, nil, nil)` → idle · `(.idle, S(tool:.editing), nil)` → idle ·
    `(.idle, nil, .devServer)` → running · `(nil, nil, .testing)` → testing · `(nil, nil, nil)` → nil ·
    `(nil, nil, .devServer)` → running · `(nil, S(tool:.git), nil)` → git · `(.busy, S(endedTurn:true), nil)` → working.
30. `testProcessActivity`: `["claude","node","xctest"]` → testing; `["swift-build","swiftpm-testing-helper"]` → testing;
    `["swiftc"]` → building; `["clang","make"]` → building; `["vite"]` → devServer; `["vite","swift-build"]` → building;
    `["node","zsh"]` → nil; `[]` → nil; `["Xctest"]` → nil.
31. `testAgentName`: `"umsetzer"` → `"umsetzer"`; `"a\u{1B}[31mb\u{202E}c"` → `"a[31mbc"`; 500×`"y"` → 20×`"y"`;
    `"\u{1B}" + 500×"y"` → 20×`"y"`; `nil`, `""`, `"   "` → `"agent"`.
32. `testRunningSubagents`: Ordner `projects/-Users-test-p/s1/subagents/` mit (mtime per `setAttributes`, `now = Date()`):
    `aaa` meta `{"agentType":"umsetzer"}`, jsonl now−10 → läuft · `bbb` meta `{"agentType":"zweitblick","finished":false}`,
    jsonl now−5 → läuft · `ccc` meta `{"agentType":"x","finished":true}`, jsonl now−5 → nein · `ddd` meta
    `{"agentType":"alt"}`, jsonl now−300 → nein · `eee` nur meta → nein · `fff` meta als Symlink auf gültige Datei,
    jsonl frisch → nein · `ggg` meta > 64 KB (Feld `pad`), jsonl frisch → nein · `hhh` meta `{"agentType":"h"}`,
    `agent-hhh.jsonl` als **Symlink** auf eine frische reguläre Datei im Temp-Ordner → nein · `iii` jsonl frisch,
    `agent-iii.meta.json` ist ein **FIFO** (`mkfifo`) → nein · Datei `agent-a.b.meta.json` → nicht in den ids.
    Soll: `subagentIDs` == `["aaa","bbb","ccc","ddd","eee","fff","ggg","hhh","iii"]`; `runningSubagents(…, ids:, now:, memory: &m)`
    == `["umsetzer","zweitblick"]`; der Aufruf dauert < 2 s (FIFO blockiert nicht); danach `m.finished == ["ccc"]`.
33. `testSubagentCap`: 100 Agenten `t000`…`t099`, je meta `{"agentType":"t<nnn>"}`, jsonl alle mit **derselben** mtime
    now−5 (per `setAttributes`) → `runningSubagents` (frisches Gedächtnis) hat 32 Einträge, == `t000`…`t031`
    (Gleichstand der mtime → id aufsteigend).
34. `testSubagentFolderMustBeRealDirectory`: `subagents` als Symlink auf einen echten Ordner mit Agenten →
    `subagentsStamp == nil`, `subagentIDs == []`; ebenso `s1` (Sitzungsordner) als Symlink.
35. `testAllAccessorsRejectUnsafeParts`: gültiger Aufbau `projects/-Users-test-p/s1.jsonl` und
    `projects/-Users-test-p/s1/subagents/` vorhanden. Für slug `".."` und `"a/b"` (sessionId `"s1"`) sowie sessionId
    `"../x"` (slug `"-Users-test-p"`): `stamp == nil`, `readTail == nil`, `subagentsStamp == nil`, `subagentIDs == []`,
    `runningSubagents(…, ids: ["ok1"], …) == []`. Unsichere id: im `subagents`-Ordner ein Ordner `agent-..` sowie
    `subagents/s1.jsonl` (frisch) und `subagents/s1.meta.json` `{"agentType":"evil"}` – der Pfad
    `agent-../../s1.{jsonl,meta.json}` träfe genau diese → `runningSubagents(…, ids: ["../../s1"], …) == []`.
    Gegenprobe (macht den Test im Gerüst rot): `agent-ok1.jsonl` frisch, `agent-ok1.meta.json` `{"agentType":"umsetzer"}` →
    `runningSubagents(slug:"-Users-test-p", sessionId:"s1", ids: ["ok1"], …) == ["umsetzer"]`.
36. `testRunningAgentFoundBeyondThousandIDs`: 1 100 Agenten `u0000`…`u1099`, je meta `{"agentType":"old"}`; jsonl von
    `u0000`…`u1098` now−300, von `u1099` now−5, meta `{"agentType":"neu"}` → `subagentIDs.count == 1_100`, letzte id
    `"u1099"`; `runningSubagents(…, ids: subagentIDs, …) == ["neu"]`.
37. `testSubagentMemory`: `a1` meta `{"agentType":"x","finished":true}`, `b1` meta `{"agentType":"y"}`, beide jsonl frisch;
    ein `var m = SubagentMemory()` über alle Aufrufe: ① → `["y"]`, `m.finished == ["a1"]`, `m.metas["b1"]?.name == "y"`.
    ② `a1`-meta durch `{"agentType":"z"}` ersetzen (ohne `finished`) → `["y"]` (beendete id wird nie wieder gelesen).
    ③ `b1`-meta per `setAttributes([.posixPermissions: 0o000])` unlesbar machen (mtime und Größe bleiben) → `["y"]`
    (Gedächtnis, kein Öffnen). ④ Rechte zurück auf `0o644`, Inhalt `{"agentType":"yy"}` (andere Größe) → `["yy"]`.
    Teardown setzt Rechte vor dem Löschen zurück.

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter AgentTranscriptTests` → `Executed 37 tests`
mit Fehlschlägen; `swift test 2>&1 | grep -E "error: -\[|failed \("` nennt **nur** Tests aus `AgentTranscriptTests`
(rot erwartet u. a. `testSafeIDPattern`, `testSafeSlug`, `testTranscriptURLStaysUnderProjects`, `testSessionIdParsed`,
`testReadsWholeSmallFile`, `testEndTurn`, `testBashMapping`, `testCombinePriority`, `testRunningSubagents`,
`testAllAccessorsRejectUnsafeParts`, `testRunningAgentFoundBeyondThousandIDs`, `testSubagentMemory`); alle übrigen Klassen grün.

**Grenzen:** Keine Logik in den Stubs (sonst ist „rot“ kein Beleg). Keine echten Dateien unter `~/.claude`.
**Stoppsignal:** Ein Sollwert aus dieser Karte widerspricht einem anderen oder dem Plan E12–E19 → nicht raten, melden.
Das Gerüst zwingt Änderungen an bestehenden Aufrufern von `AgentChat(…)`/`SessionFile(…)` → melden (die Felder
haben Vorgaben, das darf nicht nötig sein).

**Regeln:** „Für alle Karten“, besonders „Nur synthetische Daten“ und „Private Transkripte“.

**Größe:** 4 Dateien, davon 2 mit ≤ 6 Zeilen Gerüst; ≤ 50 Aufrufe.

---

## K1b – Sampler- und Layout-Tests rot und Gerüst dazu

**Ziel:** Die Sollwerte für Sampler-Anbindung (E15–E18) und Layout (alle Zeilen, 40 pt, zweite Zeile, Plätze) als
Tests, bevor K3/K4a Logik schreiben; das Gerüst in Sampler und Layout sorgt dafür, dass alles baut.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a (Typen aus `AgentTranscript.swift`, Felder in `AgentChat`/`SessionFile`). Parallel zu K2/Z möglich.

**Abnahme:** `swift build` → `Build complete!`; `swift test 2>&1 | grep -E "error: -\[|failed \("` nennt nur Tests aus
`AgentSamplerActivityTests`, den sechs unten markierten `AgentsLayoutTests` und (falls K2 noch nicht fertig)
`AgentTranscriptTests`; Stichprobe: Sampler- und Layout-Gerüst ohne Logik; `grep -n '\.claude' Tests/HeadroomTests/AgentSamplerActivityTests.swift`
zeigt nur Teilstrings konstruierter Temp-Pfade oder nichts.

**Dateien:**
- geändert `Sources/Headroom/AgentSampler.swift`: nach `sessionFileReads` (Z. 65) die zwei Zähler; nach `stop()`
  (Z. 152–159) `func dropTranscripts() {}` mit Kommentar „K3“. Sonst nichts.
- geändert `Sources/Headroom/AgentsLayout.swift`: in `enum AgentsLayout` `static let rowHeight: Double = 28`
  (Kommentar „K4a: 40“), Stubs `slots` → `0`, `detail` → `""`, `agentsText` → `nil`, `listHeight` → `0`. `maxRows`,
  `more`, `AgentMore` bleiben (K4a entfernt sie).
- neu `Tests/HeadroomTests/AgentSamplerActivityTests.swift` (8 Tests); geändert `Tests/HeadroomTests/AgentsLayoutTests.swift`
  (7 Tests geändert/neu, davon 6 rot).
- nicht anfassen: `AgentTranscript.swift`, `AgentTranscriptTests.swift`, `AgentClassifier.swift`, `AgentSessions.swift`
  (K1a/K2), übrige Quellen und Tests.

**Vorbild:** `AgentSamplerTests.swift` Z. 1–36 (`process(…)`, `sampler(…)` mit injiziertem `projectsDirectory`,
`currentDirectory`), Z. 81–113 (Zähler `sessionFileReads`, mtime per `setAttributes`); Fixture-Helfer aus
`AgentTranscriptTests.swift` (K1a) kopieren.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1a nur „Zeilen-Bausteine“, K1b); `AgentSampler.swift`
Z. 44–90, 150–160; `AgentsLayout.swift` ganz (108); `AgentsLayoutTests.swift` ganz (125); `AgentSamplerTests.swift`
Z. 1–36, 81–113; `AgentTranscriptTests.swift` nur die Fixture-Helfer (`grep -n "private func"`, dann diesen Bereich);
`AgentTranscript.swift` nur Signaturen (`grep -n "func \|static let\|struct \|enum \|case "`).

**Tests zuerst – `AgentSamplerActivityTests`** (8 Tests; Aufbau wie `AgentSamplerTests`: Temp-`sessions` und
Temp-`projects`, `ProjectResolver(uid: 501, fileExists: { _ in false })`; Claude-Wurzel pid 7000, ppid 1,
`/usr/local/bin/claude`, Start = `SessionFile.procStartSeconds("Sat Nov 14 20:49:20 2026")! * 1_000_000`;
`currentDirectory` liefert für 7000 `"/Users/test/Shooter"` → Slug `"-Users-test-Shooter"`; Sitzungsdatei
`7000.json` = `{"pid":7000,"procStart":"Sat Nov 14 20:49:20 2026","status":<S>,"name":"Chat A","sessionId":"s-001"}`;
Transkript `projects/-Users-test-Shooter/s-001.jsonl`):
1. `testNoTranscriptAccessWhileClosed`: busy, Transkript `[prompt(), use("t1","Edit")]`. Zweimal `run(keepReport: false)` →
   `transcriptAccesses == 0`, `transcriptReads == 0`. Dann `run(keepReport: true)` → Chat: `activity == .editing`,
   `role == .main`; `transcriptReads == 1`.
2. `testUnchangedTranscriptNotReread`: dreimal `run(keepReport: true)` → `transcriptReads == 1`. Zeile
   `use("t2","Bash",command:"git status")` anhängen → `run` → `transcriptReads == 2`, `activity == .git`.
3. `testDropTranscriptsReleasesCache`: `run(true)` → 1; `dropTranscripts()`; `run(true)` → 2; `run(false)`; `run(true)` → 3.
4. `testIdleAfterEndTurnIsWaiting`: idle, `[prompt(), text(stop:"end_turn")]` → `.waitingForUser`, `role == .main`, `agents == []`.
5. `testSubagentsOnlyForBusyChats`: busy, `[prompt(), use("t1","Agent")]`, Ordner `s-001/subagents` mit `a1`
   (`umsetzer`) und `b2` (`zweitblick`), beide frisch → `agents == ["umsetzer","zweitblick"]`, `activity == .delegating`.
   Zweiter Sampler, gleiche Ordner, Sitzung idle → `agents == []`.
6. `testUnsafeSessionIdIsNeverUsed`: `"sessionId":"../s-001"`, gültige Datei `projects/s-001.jsonl` vorhanden →
   `transcriptAccesses == 0`, `activity == .working`, `role == .main`.
7. `testReusedPidGetsNoRoleAndNoTranscript`: Prozessstart `1_000_000` (passt nicht zu `procStart`) → `role == nil`,
   `activity == nil`, `transcriptAccesses == 0`.
8. `testProcessActivityForAllTools`: Prozesse Codex-Wurzel 7100 (`codex`, `/usr/local/bin/codex`, ppid 1) mit Kind 7101
   `xctest`; Claude-Wurzel 7200 ohne Sitzungsdatei mit Kind 7201 `swift-build` → `run(true)`: Codex-Chat
   `activity == .testing`, `role == nil`; Claude-Chat 7200 `activity == .building`, `role == nil`.

**Tests – `AgentsLayoutTests`** (Helfer `chat(…)` bleibt; Felder per `var c = chat(…); c.activity = …` setzen):
- ersetzen `testPlanCapsAtEightWithMore` → `testPlanShowsAllChats`: 12 Chats → `rows.count == 12`, ids `(1...12).reversed()`;
  **ohne** `.more` zu nennen.
- ändern `testNeededRows`: zwölf → `rows == 12`; 30 Chats → 30 (Rest bleibt).
- ändern `testReserveOnlyGrowsOverThirtySeconds`: Soll `[3, 5, 5, 12, 12, 12, 12, 12, 12, 12]`.
- neu `testDetailLine`: Claude `role .main`, `.testing`, agents `["umsetzer","zweitblick"]` → `"Main chat · Testing · 2 agents: umsetzer, zweitblick"`;
  agents `["a","b","c","d"]`, `.working` → `"Main chat · Working · 4 agents: a, b +2"`; `["umsetzer"]`, `.building` →
  `"Main chat · Building · 1 agent: umsetzer"`; `role .main`, activity nil → `"Main chat · —"`; Codex `.testing` → `"Testing"`;
  Codex nil → `"—"`; Claude ohne Rolle, nil → `"—"`; Claude ohne Rolle `.building` → `"Building"`; `.leftRunning` mit
  `activity = .testing` → `"Left running · no chat attached"`.
- neu `testListHeight`: `rowHeight == 40`; `listHeight(slots: 12, ceiling: .greatestFiniteMagnitude) == 480`;
  `(12, 200) == 200`; `(2, 200) == 80`; `(12, 50) == 120`; `(1, ∞) == 40`; `(0, ∞) == 40`.
- neu `testActivityTexts`: alle 13 Texte aus dem Vertrag, `AgentRole.main.text == "Main chat"` (grün ab K1a).
- neu `testSlots`: `slots(reserve: AgentsReserve(rows: 5, appsLine: false), used: 3) == 5`; `(rows: 3, used: 7) == 7`;
  `(rows: 0, used: 0) == 1`; `(rows: 1, used: 0) == 1`.

Zusammen 7 Tests geändert/neu, davon 6 rot (`testActivityTexts` ist schon grün, weil die Texte im Gerüst vollständig sind).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter AgentSamplerActivityTests` → `Executed 8 tests`
mit Fehlschlägen; `swift test --filter AgentsLayoutTests` → `Executed 12 tests, with 6 failures` – genau
`testPlanShowsAllChats`, `testNeededRows`, `testReserveOnlyGrowsOverThirtySeconds`, `testDetailLine`, `testListHeight`,
`testSlots`; `testActivityTexts` grün. Rot erwartet in `AgentSamplerActivityTests` u. a. `testNoTranscriptAccessWhileClosed`,
`testUnchangedTranscriptNotReread`, `testIdleAfterEndTurnIsWaiting`, `testSubagentsOnlyForBusyChats`,
`testProcessActivityForAllTools`. Alle übrigen Klassen grün, außer `AgentTranscriptTests` (rot, solange K2 nicht fertig).

**Grenzen:** Keine Logik in den Stubs (sonst ist „rot“ kein Beleg). Keine echten Dateien unter `~/.claude`.
`AgentTranscriptTests.swift` nicht ändern (K1a, fest). **Stoppsignal:** Ein Sollwert widerspricht einem anderen oder
dem Plan E12–E19, oder der Build scheitert an einem Typ aus K1a → nicht raten, melden.

**Regeln:** „Für alle Karten“, besonders „Nur synthetische Daten“.

**Größe:** 4 Dateien, davon 2 mit ≤ 6 Zeilen Gerüst; ≤ 45 Aufrufe.

---

## K2 – Transkript-Leser und Abbildung (Risiko-Karte: danach `zweitblick`)

**Ziel:** `AgentTranscript.swift` füllen: sichere Pfade, Tail-Lesen, Signale, Tätigkeits-Abbildung, Subagenten-Leser;
dazu `sessionId` in `SessionFile.parse`. Alles reine Funktionen bzw. über den injizierten Ordner (E2) – der Sampler
kommt erst in K3.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a (nicht von K1b; parallel zu K1b möglich).

**Abnahme:** `swift test --filter AgentTranscriptTests`; Diff-Stichprobe: jede öffentliche Methode von
`TranscriptDirectory` beginnt mit der Prüfung ihrer Pfadteile; `open(` nur mit `O_NOFOLLOW | O_NONBLOCK`,
kein `String(contentsOf`/`Data(contentsOf` in `AgentTranscript.swift`; `grep -n "print\|os_log\|NSLog\|Logger" Sources/Headroom/AgentTranscript.swift` leer;
`TranscriptSignals` hat nur die drei Vertragsfelder.

**Dateien:**
- geändert `Sources/Headroom/AgentTranscript.swift` (Stubs → Logik, Signaturen unverändert).
- geändert `Sources/Headroom/AgentSessions.swift`: nur `SessionFile.parse` (Z. 48–60): `sessionId` =
  `(object["sessionId"] as? String)`, nur wenn `TranscriptDirectory.isSafeID`, sonst nil. `SessionDirectory` und
  die 64-KB-Grenze bleiben unverändert.
- nicht anfassen: alle Tests, `AgentSampler.swift`, `AgentsLayout.swift`, `AgentsView.swift`.

**Schritte (fest):**
1. `isSafeID`: 1–64 Zeichen, jedes `unicodeScalars`-Element ASCII-Buchstabe/-Ziffer, `_` oder `-`. `isSafeSlug`: 1–255,
   ASCII-Buchstabe/-Ziffer oder `-`.
2. Pfade: `url/<slug>/<sessionId>.jsonl` bzw. `url/<slug>/<sessionId>/subagents/agent-<id>.{jsonl,meta.json}`, nur
   nach Prüfung. **Jede** öffentliche Methode (`transcriptURL`, `stamp`, `readTail`, `subagentsStamp`, `subagentIDs`,
   `runningSubagents`) prüft selbst `isSafeSlug(slug)` und `isSafeID(sessionId)` als erste Zeile (unsicher → nil bzw. []);
   `runningSubagents` prüft zusätzlich jede id mit `isSafeID` und überspringt unsichere. Keine Methode verlässt sich
   auf die Prüfung des Aufrufers oder einer anderen Methode. `isDirectory: false/true` richtig setzen. Hilfsfunktion `realDirectory(_ path:) -> Bool` per `lstat`
   (`S_IFDIR`, also kein Symlink) für `<slug>`, `<sessionId>`, `subagents`.
3. `stamp`: `realDirectory(<slug>)`, dann `lstat` der Datei, `S_IFREG` → `FileStamp(modified: st_mtimespec, size: st_size)`.
4. `readTail`: wie `SessionDirectory.read` öffnen (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK`), `fstat` `S_IFREG`;
   `offset = max(0, size − tailBytes)`; `pread` in Schleife bis `size − offset` Bytes oder 0/Fehler; Fehler → nil;
   `TranscriptTail(data:, fromFileStart: offset == 0)`. `realDirectory(<slug>)` vorher prüfen.
5. `signals(tail:fromFileStart:)`: an `"\n"` (Byte 10) teilen; bei `fromFileStart == false` erstes Stück verwerfen.
   Von hinten: `JSONSerialization` je Zeile, kein Objekt → überspringen; `isSidechain == true` → überspringen; `type`
   nicht `"user"`/`"assistant"` → überspringen (deckt `attachment`, `system`, `last-prompt`, `agent-name`,
   `api-request*`, `file-history-*`, `mode` u. a. ab). Die **erste** verwertbare Zeile von hinten setzt
   `endedTurn = (assistant && message.stop_reason == "end_turn")`. Jede verwertbare Zeile – **auch diese erste** –
   durchläuft danach, von hinten nach vorn:
   - `user`: Liegt noch keine Entscheidung zu `planMode` vor und `permissionMode` ist `String` → `planMode = (== "plan")`,
     entschieden. `content` Array: alle `tool_result.tool_use_id` in `resolved` sammeln. Ist `content` ein `String`
     oder enthält einen Block mit `type != "tool_result"` → Zuggrenze (Werkzeugsuche endet).
   - `assistant` vor Zuggrenze, solange kein Werkzeug gefunden: `stop_reason == "end_turn"` → Zuggrenze. Sonst
     Blöcke von hinten: erster `tool_use` → `tool = toolActivity(name, command: input["command"] as? String,
     open: !resolved.contains(id))`, Werkzeug gefunden (auch wenn das `nil` ergibt – das letzte zählt).
   - **Früh abbrechen:** Sobald die Werkzeugsuche entschieden ist (Werkzeug gefunden oder Zuggrenze erreicht)
     **und** `planMode` entschieden ist, die Schleife verlassen – ältere Zeilen nicht mehr parsen. Ist nur die
     Werkzeugsuche entschieden, weiter nur nach `permissionMode` suchen.
   - Keine einzige verwertbare Zeile → `nil`. Der Kommandotext lebt nur als lokale Variable bis `bashActivity`.
6. `toolActivity`: `AskUserQuestion` → open ? `.asking` : nil; `Agent`/`Task` → open ? `.delegating` : nil; `Bash` →
   `bashActivity(command ?? "")`; Edit/Write/MultiEdit/NotebookEdit → `.editing`; Read/Grep/Glob → `.reading`;
   WebSearch/WebFetch → `.researching`; ExitPlanMode/`mcp__ccd_turn__update_plan` → `.planning`; sonst nil.
7. `bashActivity`: an den Zeichen `;`, `|`, `&`, `\n` teilen. Je Segment Wörter an Leerraum; führende Wörter der Form
   `NAME=…` (`[A-Za-z_][A-Za-z0-9_]*=`) weglassen; leer oder erstes Wort `cd` → kein Treffer. `w` = letzter Pfadteil
   des ersten Worts, `a1`/`a2` = folgende Wörter: `swift` + `test`/`build`; `xcodebuild` → `test` unter den übrigen
   Wörtern ? testing : building; `pytest`/`vitest`/`jest` → testing; `npm`/`pnpm`/`yarn` + `test` oder `run test` →
   testing, + `run build` → building, `pnpm`/`yarn` + `build` → building; `cargo` + `test`/`build`; `make`, `tsc`,
   `w == "build.sh"` → building; `git`, `gh` → git. **Letzter** Treffer zählt, keiner → `.running`.
8. `processActivity`: testing vor building vor devServer; exakter Namensvergleich.
9. `combine` (Reihenfolge fest): ① `transcript?.tool == .asking` → asking · ② `status == .idle && endedTurn` →
   waitingForUser · ③ process testing/building → das · ④ `status != .idle`, `transcript?.tool != nil` → tool ·
   ⑤ `status != .idle`, `planMode` → planning · ⑥ process devServer → running · ⑦ busy → working, idle → idle · ⑧ nil.
10. `agentName`: `AgentText.clean`, `prefix(20)`, trimmen; leer → `"agent"`.
11. `subagentIDs`: Pfadteile prüfen; `contentsOfDirectory` nur nach `subagentsStamp != nil`; Namen mit Präfix
    `agent-` und Endung `.meta.json`, Mitte `isSafeID`; sortiert, `prefix(maxSubagentListing)` (Sicherheitsdeckel,
    kein fachlicher Schnitt – Kommentar).
12. `runningSubagents(…, memory:)`: Pfadteile prüfen, `realDirectory` für `<slug>`, `<sessionId>`, `subagents`.
    a) ids filtern: unsichere und `memory.finished` überspringen (für diese **kein** `lstat`).
    b) übrige: `lstat` `agent-<id>.jsonl` – nur `S_IFREG` (Symlink zählt nicht) und `now − mtime < runningWindow` →
       frisch; frische nach mtime absteigend, bei Gleichstand id aufsteigend.
    c) je frischer id: `lstat` `agent-<id>.meta.json`, nicht `S_IFREG` (Symlink, FIFO, Ordner) → nicht laufend;
       `FileStamp` aus mtime/Größe; `memory.metas[id]?.stamp == stamp` → Name aus dem Gedächtnis, laufend, **kein**
       Öffnen. Sonst, solange `reads < maxMetaFiles`: `reads += 1`, öffnen wie Schritt 4 (`O_RDONLY | O_NOFOLLOW |
       O_NONBLOCK`, `fstat` `S_IFREG`, `st_size ≤ maxMetaBytes`), lesen wie `SessionDirectory.read`
       (`AgentSessions.swift:116–122`): Schleife mit `read`, höchstens `maxMetaBytes + 1` Bytes, mehr → nicht laufend.
       `JSONSerialization`; `finished as? Bool == true` → `memory.finished.insert(id)`, `memory.metas[id] = nil`, nicht
       laufend; sonst `memory.metas[id] = SubagentMeta(stamp:, name: agentName(agentType as? String))`, laufend. Kein
       JSON → nicht laufend, nichts merken. Ist `reads` erschöpft → übrige frische ohne Gedächtnistreffer nicht laufend.
    d) `memory.metas` und `memory.finished` auf die ids aus `ids` beschränken (Gedächtnis wächst nicht über die Ordnerliste).
    Ergebnis: Namen `sorted()`.
13. Kommentare (Deutsch) an `signals` und `readTail`: *warum* nur Strukturfelder (E12) und nur 64 KB (E14).

**Vorbild:** `SessionDirectory.read(pid:)` (`AgentSessions.swift:105–124`) für Öffnen/`fstat`/Lesegrenze;
`SessionFile.parse` für `JSONSerialization` mit `as?`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K2); `AgentTranscript.swift` (Gerüst); `AgentTranscriptTests.swift`
ganz; `AgentSessions.swift` ganz (125).

**Fertig wenn:** `swift test --filter AgentTranscriptTests` → `Executed 37 tests, with 0 failures`; `swift test --filter AgentSessionTests`
grün; `swift build` → `Build complete!`. (`AgentSamplerActivityTests` und sechs `AgentsLayoutTests` aus K1b dürfen rot bleiben.)

**Grenzen:** Keine Tests ändern; Obergrenzen nicht ändern; kein `realpath`/`resolvingSymlinksInPath` als Ersatz für
`lstat`; das Gedächtnis hält nur ids, Stempel und bereinigte Namen. **Stoppsignal:** Ein K1a-Test lässt sich nur durch Lockern einer Sicherheitsregel (Symlink, Grenze, Muster)
grün machen, oder ein Test braucht Textinhalt aus dem Transkript → nicht raten, melden.

**Regeln:** „Für alle Karten“, besonders „Private Transkripte“ und „Dateizugriff“.

**Größe:** 2 Dateien (+ Tests lesen); ≤ 55 Aufrufe.

---

## Z – `zweitblick` auf den Diff von K2

**Ziel:** Unabhängige Prüfung des Lesers fremder Dateien, bevor der Sampler ihn aufruft (Risiko-Muster).

**Ausführer:** `zweitblick` opus hoch
**Hängt ab von:** K2.

**Abnahme:** Bericht mit Befunden (hoch/mittel/niedrig, je Datei + Anker); kein Code geändert.

**Dateien:** keine Änderung. Prüfgegenstand: `git diff` von `AgentTranscript.swift`, `AgentSessions.swift` und die
K1a-Tests `AgentTranscriptTests.swift`.

**Lesepaket:** diese Datei (Vertrag, K1a, K2); der Diff; `AgentSessions.swift` Z. 80–125.

**Prüffragen:** Kann ein Wert aus einer Sitzungs- oder `meta.json`-Datei den Pfad aus `projects/` hinausführen
(`..`, `/`, Unicode, Länge, Symlink auf Zwischenebene)? Kann eine Datei den Hauptfaden blockieren (FIFO, Gerät,
riesige Zeile, viele Dateien) oder mehr als 64 KB je Datei lesen lassen? Bleibt Gesprächs- oder Kommandotext irgendwo
über den Funktionsaufruf hinaus erhalten (Rückgabe, Cache, Log, Fehlertext)? Stimmen Zuggrenze, „offen“ und
Rangfolge mit Plan E14/E18 überein? Prüft jede öffentliche Methode ihre Pfadteile selbst? Kann `SubagentMemory`
unbegrenzt wachsen oder einen laufenden Agenten dauerhaft verstecken (falscher `finished`-Eintrag, Stempel-Treffer
nach Inhaltswechsel gleicher Größe)? Testen die Tests Grenzen und Angriffe wirklich (nicht nur den Erfolgsweg)?

**Fertig wenn:** Bericht liegt vor. Hoher Befund → Fix-Karte vor K3, Nutzer informieren.

**Grenzen:** Nichts ändern. **Stoppsignal:** Diff liest Dateien außerhalb `projects/`/`sessions/` oder speichert Text → sofort hoch melden.

---

## K3 – Sampler-Anbindung (Cache, nur bei offenem Dashboard, Subagenten, Prozess-Tätigkeit)

**Ziel:** Bei offenem Dashboard bekommt jeder Chat `activity`, `role` und `agents`; Transkripte werden nur bei
geänderter Datei gelesen, bei geschlossenem Dashboard gar nicht, beim Schließen wird der Cache frei (E15, E16, E18).

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1b, K2 und Z (ohne hohen Befund).

**Abnahme:** `swift test --filter AgentSamplerActivityTests`; Diff-Stichprobe `measure(keepReport:)`: Transkript-Zugriff
nur im Zweig `keepReport == true`; `MonitorModel.swift`-Diff genau eine Zeile in `agentsDashboardClosed()`;
`grep -n "print\|os_log\|NSLog\|Logger" Sources/Headroom/AgentSampler.swift` leer; beide Caches halten keinen Transkript-Text
(Strings nur slug, sessionId, ids und die bereinigten Agentennamen in `SubagentMemory`).

**Dateien:**
- geändert `Sources/Headroom/AgentSampler.swift`:
  - neue Eigenschaften nach `slugCache` (Z. 63): `private let transcripts: TranscriptDirectory` (im `init` aus
    `projectsDirectory`), `private var transcriptCache: [String: (slug: String, sessionId: String, stamp: FileStamp, signals: TranscriptSignals?)]`,
    `private var subagentCache: [String: (slug: String, sessionId: String, stamp: Date, ids: [String], memory: SubagentMemory)]`
    (Schlüssel `AgentChat.id`; `memory` hält die beendeten ids und die gelesenen meta.json, E16).
  - `measure(keepReport:)` (Z. 92–149): `let report` (Z. 134–139) → `var report`; danach
    `if keepReport { annotate(&report, processes: processes, sessions: sessionFiles) } else { dropTranscripts() }`;
    beim Aufräumen (Z. 141–146) beide Caches auf die ids von `report.chats` beschränken.
  - neu `private func annotate(_ report: inout AgentReport, processes: [ProcessSnapshot], sessions: [pid_t: SessionFile])`
    unter `// MARK: Tätigkeit`: `name` je pid einmal als Wörterbuch; je Chat (Index-Schleife, `report.chats[i].… =`):
    `process = AgentActivityRules.processActivity(names:)` über `memberPIDs`; nur `kind == .chat(.claude)`: Sitzung
    `sessions[rootPID]` mit `matches(startedAtMicroseconds: rootStartMicroseconds)` → `role = .main`; dann, wenn
    `sessionId` da und Wurzel-cwd (`processes`, pid == rootPID, `cwd`) vorhanden: `slug = ProjectResolver.slug(cwd)`,
    nur wenn `TranscriptDirectory.isSafeSlug(slug)`; `signals` über Cache (`stamp`; gleich und gleiche slug/sessionId →
    alter Wert; sonst `readTail` + `signals`, `transcriptReads += 1`); Subagenten nur bei `status == .busy`:
    `subagentsStamp`; nil → `[]` (Cache-Eintrag des Chats entfernen); Stempel gleich und gleiche slug/sessionId → ids aus
    dem Cache, sonst `subagentIDs` (bei gleicher slug/sessionId das alte `memory` behalten, sonst `SubagentMemory()`);
    dann `var memory = …; agents = runningSubagents(…, ids:, now: Date(), memory: &memory)` und `memory` samt ids und
    Stempel zurück in `subagentCache` schreiben. Nicht-busy-Chats: `agents = []`, Cache-Eintrag bleibt (kurze
    idle-Phasen lösen kein Neulesen aus; Aufräumen nur über `report.chats` und `dropTranscripts`).
    `activity = combine(status: chat.status, transcript: signals, process: process)` für **alle** Chats außer
    `.leftRunning` (die bleiben `nil`/`[]`). Jeder Aufruf einer `transcripts.`-Methode: `transcriptAccesses += 1`.
  - `dropTranscripts()`: beide Caches leeren; `stop()` (Z. 152) ruft es auf.
- geändert `Sources/Headroom/MonitorModel.swift`: in `agentsDashboardClosed()` (Z. 1002–1010) nach
  `agentsDashboardOpen = false` die Zeile `agentSampler?.dropTranscripts()` mit Kommentar („E15: Transkript-Cache nur bei offenem Dashboard“).
- nicht anfassen: `AgentTranscript.swift`, `AgentClassifier.swift`, alle Tests, `// MARK: Beenden`.

**Vorbild:** `readSessions(for:)` (`AgentSampler.swift:163–181`, Cache nach mtime, Zähler) und `projectSlugs()` (Z. 184–195,
Ordner-mtime).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K3); `AgentSampler.swift` ganz (196); `AgentTranscript.swift`
nur Signaturen und Kommentare (`grep -n "func \|static let\|struct \|enum \|case "`); `AgentSamplerActivityTests.swift` ganz;
`AgentClassifier.swift` Z. 1–55; `AgentProjects.swift` Z. 40–55; `MonitorModel.swift` Z. 990–1012.

**Fertig wenn:** `swift test --filter AgentSamplerActivityTests` → `Executed 8 tests, with 0 failures`;
`swift test --filter AgentSamplerTests` und `--filter AgentTranscriptTests` grün; `swift build` → `Build complete!`.

**Grenzen:** Keine neuen Lesewege (nur `TranscriptDirectory`); Takt und `AgentCadence` unverändert; `AgentSummary`
unverändert (busy-Zahl kommt weiter nur aus `status`). **Stoppsignal:** Ein Test verlangt Transkript-Zugriff bei
geschlossenem Dashboard oder ein Feld mit Zeitstempel in `AgentChat` → nicht raten, melden.

**Regeln:** „Für alle Karten“; „lightweight“: kein Lesen ohne Stempeländerung, Subagenten nur für busy-Chats,
beendete Subagenten nie wieder prüfen (Gedächtnis aus dem Cache weiterreichen, nie je Lauf neu anlegen).

**Größe:** 2 Dateien; ≤ 40 Aufrufe.

---

## K4a – Layout und Ansicht: alle Zeilen, 40 pt, zweite Zeile, Scrollen, Snapshots

**Ziel:** Jede Chat-Zeile ist 40 pt hoch und zeigt unter dem Titel `Rolle · Tätigkeit · Agenten`; alle Chats stehen
in der Liste, die ab einem Deckel scrollt. Kein „+ n more“ mehr.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1b (nicht von K2/K3: die Ansicht liest nur Felder und Texte aus dem Gerüst).

**Abnahme:** `swift test --filter AgentsLayoutTests` und `--filter AgentsViewTests`; Snapshots `agents-3.png`,
`agents-12-ceiling.png`, `agents-left-running.png` ansehen (zweite Zeile gedimmt, eine Zeile, hinten gekürzt; 7
sichtbare Zeilen im Deckel-Bild); `grep -n "more\|maxRows\|AgentMore" Sources/Headroom/AgentsView.swift Sources/Headroom/AgentsLayout.swift` leer;
`grep -n "max(reserve.rows" Sources/Headroom/AgentsView.swift` leer, `AgentsLayout.slots(` dort genau einmal.

**Dateien:**
- geändert `Sources/Headroom/AgentsLayout.swift`: `AgentMore` (Z. 7–12) und `more` (Z. 14–17) entfernen; `maxRows` (Z. 35)
  entfernen; `rowHeight = 40`; `plan` (Z. 62–71) = `AgentRowsPlan(rows: ordered(…))`; `needed` (Z. 73–79): rows =
  `max(1, report.chats.count)`; `slots` = `max(reserve.rows, used, 1)` (Kommentar aus `AgentHostSectionView.body`
  Z. 196–197 hierher übernehmen: warum `max`); `detail`, `agentsText`, `listHeight` laut Vertrag; Kommentar an `AgentsReserve.rows`
  (Z. 22) auf „Zeilen-Plätze à `rowHeight`“.
  - `detail`: `.leftRunning` → `"Left running · no chat attached"`; sonst Teile `[role?.text] + [activity?.text ?? "—"] + [agentsText?]`, Trenner `" · "`.
  - `agentsText`: n = count; `"\(n) agent" + (n == 1 ? "" : "s") + ": "` + erste zwei (bereinigt) mit `", "` + (n > 2 ? `" +\(n − 2)"` : "").
- geändert `Sources/Headroom/AgentsView.swift`:
  - `AgentsDashboard` (Z. 24–57): `var listCeiling: Double = .greatestFiniteMagnitude` hinter `armedID`; an
    `AgentHostSectionView` weiterreichen.
  - `AgentHostSectionView` (Z. 178–220): `rowHeight` (Z. 187) → `CGFloat(AgentsLayout.rowHeight)`; `used = plan.rows.count`;
    `let slots = AgentsLayout.slots(reserve: reserve, used: used)` statt `max(reserve.rows, used, 1)` (Z. 198);
    Zeilen-`VStack` (Z. 202–216, ohne `moreRow`) in `ScrollView(.vertical) { … }` legen, `.scrollIndicators(.never)`
    (wie Programmliste, Kommentar dort), `.frame(height: CGFloat(AgentsLayout.listHeight(slots: slots, ceiling: listCeiling)))`;
    `.onHover` (Z. 217) an die `ScrollView`. `moreRow` (Z. 270–289) löschen. „No agents running“ und Leerzeilen 40 pt.
  - `AgentChatRow.body` (ab Z. 382, `var body: some View` in `AgentChatRow`): der Titel-`Group` wird ein `VStack(alignment: .leading, spacing: 2)` aus Zeile 1
    (unverändert: Titel bzw. „Click again to quit …“, 12 pt, `Nebula.ink`) und Zeile 2
    `Text(AgentsLayout.detail(chat))` `.font(.system(size: 10).monospacedDigit())`, `.foregroundStyle(Nebula.mute)`,
    `.lineLimit(1)`, `.truncationMode(.tail)`; der Block `.frame(maxWidth: .infinity, alignment: .leading)`. Marker, Pille,
    Quit-Knopf und Zahlenspalten bleiben im `HStack`, senkrecht mittig. Zeilenhöhe `.frame(height: CGFloat(AgentsLayout.rowHeight))` (Z. 411).
  - Kommentar an `AgentColumns` (Z. 119) ohne „+ n more“.
- geändert `Tests/HeadroomTests/AgentsViewTests.swift` (zuerst, rot): Helfer `height(_:rows:ceiling:)` mit
  `ceiling: Double = .greatestFiniteMagnitude`; `testHeightDependsOnlyOnReserve`: `rows: 9` → `rows: 12` (alle Zeilen
  sichtbar, sonst wäre 12 > 9 Plätze); neu `testRowIsFortyPoints`: `height(3 Chats, rows: 4) − height(3 Chats, rows: 3)` == 40 ± 0.5;
  neu `testListStopsAtCeiling`: `height(12 Chats, rows: 12, ceiling: 200)` == `height(3 Chats, rows: 5)` ± 0.5 und
  < `height(12 Chats, rows: 12)`.
- geändert `Tests/HeadroomTests/SnapshotTests.swift` `testRenderAgentsDashboard` (Z. 78–136): Helfer `chat(…)` um
  `activity: AgentActivity? = nil, role: AgentRole? = nil, agents: [String] = []` erweitern (per `var` setzen);
  `three`: a `role .main`, `.testing`, `["umsetzer","zweitblick"]`; b (Codex) `.building`; c (agy) nil; `twelve`:
  Claude-Zeilen `role .main`, Tätigkeit reihum `[.editing, .waitingForUser, .reading, .git]`, Codex `.testing`, agy nil;
  `dashboard(…)` bekommt `listCeiling: Double = .greatestFiniteMagnitude`; Bilder: `agents-12-memory` und
  `agents-12-compute` mit `rows: 12`; neu `agents-12-ceiling` (`rows: 12`, `listCeiling: 280`); übrige wie bisher.
- nicht anfassen: `AgentsLayoutTests.swift` (K1b), `MonitorModel.swift`, `TransientPanel.swift`, `FloatingWindow.swift`.

**Vorbild:** Programmliste `NebulaView.swift` Z. 1158–1195 (`ScrollView`, `.scrollIndicators(.never)`, feste Höhe,
`onHover`-Einfrieren); bestehende Zeile `AgentChatRow`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K4a); `AgentsLayout.swift` ganz; `AgentsView.swift` ganz (456);
`AgentsLayoutTests.swift` ganz; `AgentsViewTests.swift` ganz; `SnapshotTests.swift` Z. 78–140; `NebulaView.swift` Z. 1158–1195;
`AgentTranscript.swift` nur `AgentActivity`/`AgentRole`.

**Fertig wenn:** `swift test --filter AgentsLayoutTests` → `Executed 12 tests, with 0 failures`; `swift test --filter AgentsViewTests`
→ `Executed 3 tests, with 0 failures`; `HEADROOM_SNAPSHOTS=/tmp/headroom-ma1d-shots swift test --filter SnapshotTests/testRenderAgentsDashboard`
→ `0 failures`, Bilder `agents-3.png`, `agents-12-ceiling.png`, `agents-left-running.png` liegen vor und wurden angesehen.

**Grenzen:** Spaltenbreiten, Farben, Kopf/Fuß, Sortierung, Quit-Weg unverändert. Kein Bildschirmdeckel aus dem Modell
(K4b). **Stoppsignal:** Die Höhe hängt im Test von der Chat-Zahl statt von der Reserve ab, oder `ScrollView` bricht
`frozenOrder`/die Hover-Erkennung → nicht raten, melden.

**Regeln:** „Für alle Karten“; Gestaltung fest wie oben (2. Zeile 10 pt, `Nebula.mute`, Abstand 2 pt).

**Größe:** 4 Dateien; ≤ 45 Aufrufe.

---

## K4b – Bildschirmdeckel der Chat-Liste

**Ziel:** Die Chat-Liste scrollt, sobald das Fenster sonst über den unteren Bildschirmrand wüchse (DASH §2.3 „Deckel“).
Eigener Wert `agentListCeiling` statt `screenListCeiling`, weil jener aus der Höhe der **Programmliste** rechnet und
nur bei `programsExpanded` nachgeführt wird; dieselbe Rechnung (`ContentWindow.listCeiling`) mit der Höhe der Chat-Liste.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K4a und K3.

**Abnahme:** `swift test` gesamt grün; Diff-Stichprobe `TransientPanel.swift`/`FloatingWindow.swift`: je eine neue Zeile
in der Watch-Liste und ein Aufruf `fitAgentListToScreen()` direkt nach `fitListToScreen()`.

**Dateien:**
- geändert `Sources/Headroom/MonitorModel.swift`: nach `agentReserve` (Z. 240) `@Published private(set) var agentListCeiling: Double = .greatestFiniteMagnitude`
  (Kommentar: warum eigener Wert; bleibt über Öffnen/Schließen stehen, damit beim Öffnen nichts springt); in `// MARK: Agenten`
  `func fitAgentListToScreen()`: `guard agentsDashboardOpen, let ceiling = ContentWindow.listCeiling(currentListHeight:
  AgentsLayout.listHeight(slots: AgentsLayout.slots(reserve: agentReserve, used: agentReport?.chats.count ?? 0),
  ceiling: agentListCeiling)) else { return }`;
  `if abs(ceiling − agentListCeiling) > 1 { agentListCeiling = ceiling }` (Vorbild `fitListToScreen`, Z. 1280–1285).
  **Plätze nur über `AgentsLayout.slots`** (aus K4a, dieselbe Funktion wie die Ansicht) – eine eigene Rechnung wie
  `max(agentReserve.rows, 1)` wiche ab, sobald `used > reserve.rows`, und das Fenster pendelte.
- geändert `Sources/Headroom/TransientPanel.swift`: `watchContentSize` (Z. 200–214) `model.$agentListCeiling…`;
  `fitToContent` nach `MonitorModel.shared.fitListToScreen()` (Z. 253) `MonitorModel.shared.fitAgentListToScreen()`.
- geändert `Sources/Headroom/FloatingWindow.swift`: dasselbe (Z. 157–170, Z. 195).
- geändert `Sources/Headroom/AgentsView.swift`: `AgentsView.body` (Z. 422–440) `listCeiling: model.agentListCeiling`.
- nicht anfassen: `SharedViews.swift` (`ContentWindow` nur aufrufen), `fitListToScreen`, `screenListCeiling`, Tests.

**Vorbild:** `screenListCeiling` (`MonitorModel.swift:1274`) und `fitListToScreen` (Z. 1280–1285), `ContentWindow.listCeiling`
(`SharedViews.swift:199–210`, Kommentar zum Absturz lesen).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K4b); `MonitorModel.swift` Z. 236–242, 990–1012, 1262–1290;
`TransientPanel.swift` Z. 195–256; `FloatingWindow.swift` Z. 150–200; `SharedViews.swift` Z. 188–212; `AgentsView.swift` Z. 420–456;
`AgentsLayout.swift` nur `slots` und `listHeight` (`grep -n "static func" Sources/Headroom/AgentsLayout.swift`).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test` → `with 0 failures` (Snapshot-Tests übersprungen);
`./build.sh` baut die App. Danach Gerätetest durch den Nutzer (siehe Abdeckung).

**Grenzen:** Keine Änderung an der Rechnung in `ContentWindow` und an `fitListToScreen`. **Stoppsignal:** Fenster
pendelt (Größe ändert sich in Folge ohne Inhaltsänderung) oder `agentListCeiling` müsste beim Öffnen zurückgesetzt
werden, damit es stimmt → nicht raten, melden.

**Regeln:** „Für alle Karten“, „Kein Springen“.

**Größe:** 4 Dateien, je 1–12 Zeilen; ≤ 25 Aufrufe.

---

## Abdeckung M-A1d (Plan §4)

| Punkt | Karte |
|---|---|
| Alle Chats als Zeilen, kein „+ n more“, Reserve wächst nur | K1b `testPlanShowsAllChats`, `testNeededRows`, `testReserveOnlyGrows…` → K4a |
| Scrollen ab Deckel, Kopf/Rechner-Kopf/Apps bleiben | K4a (`listCeiling`, `testListStopsAtCeiling`), K4b (Deckel aus Bildschirm) |
| Kein Pendeln: Ansicht und Modell-Deckel rechnen dieselben Plätze | K1b `testSlots` → K4a (Funktion, Ansicht) → K4b (Modell) |
| Zeile 40 pt, zweite Zeile gedimmt, eine Zeile, hinten gekürzt | K4a `testRowIsFortyPoints`, Snapshots |
| E12 nur Strukturfelder, kein Text gespeichert | K1a Test 26, K2 (früher Abbruch Schritt 5), Z |
| E13 sessionId-Muster, Slug aus Prozess-cwd, kein Symlink, Pfad unter `projects/`, jede Methode prüft selbst | K1a Tests 1–4, 9–12, 34, 35; K1b/K3 Tests 6–7 |
| E14 64 KB, angeschnittene erste Zeile, Rauschen, leer, genau 64 KB, übergroße Zeile, kaputtes JSON | K1a Tests 5–8, 15, 23–25 |
| E15 Cache nach (mtime, Größe), Dashboard zu → 0 Zugriffe, Freigabe beim Schließen | K1b/K3 Tests 1–3 |
| E16 Subagenten als Zusatz, 120 s, `finished`, Deckel 32, `agentType` bereinigt ≤ 20; beendete nie wieder prüfen, meta nach Stempel, Deckel nach Frische-Filter, meta ≤ 64 KB + 1 Byte gelesen, Symlink-jsonl/FIFO-meta | K1a Tests 31–33, 36, 37; K1b/K3 Test 5, `testDetailLine` |
| E17 Rolle `Main chat` nur mit passender Sitzungsdatei | K1b/K3 Tests 1, 6, 7 |
| E18 Prozess-Tätigkeit, Rangfolge | K1a Tests 29–30, K1b/K3 Test 8 |
| E19 „left running“ gleiche Höhe, feste zweite Zeile | K1b `testDetailLine`, Snapshot `agents-left-running` |
| Texte der Tätigkeiten | K1b `testActivityTexts` |
| Kein Log von Transkript-Inhalten | K2-Abnahme (Grep `AgentTranscript.swift`), K3-Abnahme (Grep `AgentSampler.swift`) |
| **Am Gerät (Nutzer, nach K4b):** dieser Chat zeigt beim Bauen „Building“, bei Agentenlauf „n agents: …“, nach der Antwort „Waiting for you“; 30 s offen ohne Sprung; viele Chats → Liste scrollt, Fenster bleibt auf dem Bildschirm | Chat baut `./build.sh`, Nutzer prüft (computer-use findet die Menüleisten-App nicht) |
| Zurück zum Nutzer: Footprint offen > +3 MB gegenüber M-A1c, messbare CPU-Last durch Lesen | M-L1 misst; bis dahin Hinweis im Bericht nach K4b |

## Offenes

Entscheidungen, die ich getroffen habe, wo der Plan schweigt (in den Karten fest, hier zur Kenntnis):
- **Dev-Server** (E18 nennt `vite`, `next`, `webpack`, die Tätigkeitenliste hat keinen Text dafür): abgebildet auf
  `running` „Running command“, Rang **unter** dem Transkript-Werkzeug (sonst zeigte ein Chat mit laufendem Dev-Server
  dauerhaft „Running command“ statt „Editing“). Vorschlag zur Frage unten.
- **Geschlossenes Werkzeug zählt** im laufenden Zug (nach `Edit` + Ergebnis steht „Editing“, bis das nächste Werkzeug
  kommt); nur `AskUserQuestion` und `Agent`/`Task` zählen allein offen. Zuggrenze = Nutzer-Prompt oder `end_turn`.
- **Nur `user`/`assistant`-Zeilen sind verwertbar**, jeder andere `type` gilt als Rauschen (Obermenge der Plan-Liste;
  echte Transkripte enthalten auch `mode`, `custom-title`, `bridge-session`, `atis-latch`). Zeilen mit `isSidechain` zählen nicht.
- **Einzahl** „1 agent: x“; Agentennamen alphabetisch (stabil, kein Flackern), nicht nach Startzeit.
- **`npm run test`, `cargo test`** zählen als Test, `pnpm|yarn build` als Build (Plan-Liste sinngemäß ergänzt).
- **Deckel:** `agentListCeiling` neben `screenListCeiling` (Begründung in K4b); Konzept §2.3 nennt `screenListCeiling`.
- **Prozessnamen JS-basierter Werkzeuge** (`vite`, `vitest`, `jest`, `tsc`, `next`) heißen im Prozessbaum meist `node`;
  E18 trifft sie dann nicht. Für Claude deckt das Bash-Kommando im Transkript es ab, für Codex/agy bleibt `—`.

Fragen an den Nutzer (keine blockiert eine Karte):
- Dev-Server-Tätigkeit: bleibt „Running command“ (auch bei idle-Chat ohne beendeten Zug) oder eigener Text
  „Dev server“? Vorschlag: eigener Text „Dev server“ als Nachtrag nach dem Gerätetest, Rang wie jetzt.

## Review 2026-11-16 eingearbeitet

1. (mittel, Subagenten-Last/Deckel) Vertrag: neue Typen `SubagentMeta`, `SubagentMemory`; `runningSubagents` bekommt
   `memory: inout SubagentMemory` (beendete ids nie wieder `lstat`/lesen, meta.json je id nach (mtime, Größe) gemerkt);
   `maxSubagentIDs` entfällt, ersetzt durch reinen Sicherheitsdeckel `maxSubagentListing = 16_384`; fachlich zählt nur
   noch `maxMetaFiles` **nach** dem Frische-Filter, Reihenfolge jsonl-mtime absteigend. K2 Schritte 11–12 neu, K3
   `subagentCache` trägt `memory`. Neue Tests K1a 36 `testRunningAgentFoundBeyondThousandIDs` (1 100 ids, laufende hat
   die höchste id) und 37 `testSubagentMemory`; Test 33 mit gleicher mtime (Gleichstand → id aufsteigend).
2. (mittel, Angriffstests) Neuer Test K1a 35 `testAllAccessorsRejectUnsafeParts` (slug `..`/`a/b`, sessionId `../x`,
   id `../../s1` mit präparierter Zieldatei, Gegenprobe `ok1`); K2 Schritt 2: jede öffentliche Methode prüft slug,
   sessionId und jede id selbst; dieselbe Regel in „Für alle Karten / Dateizugriff“ und im Vertrag.
3. (mittel, meta.json ganz lesen) K2 Schritt 12c: höchstens `maxMetaBytes + 1` Bytes per `read`-Schleife wie
   `AgentSessions.swift:116–122`, mehr → nicht laufend; Vertragskommentar an `maxMetaBytes`; Regel „Dateizugriff“ ergänzt.
4. (niedrig, Test 32) `hhh` (jsonl als Symlink auf frische Datei) und `iii` (meta.json als FIFO, Dauer < 2 s) ergänzt;
   Soll-ids und `m.finished == ["ccc"]` angepasst.
5. (niedrig, Log-Grep) K3-Abnahme: `grep -n "print\|os_log\|NSLog\|Logger" Sources/Headroom/AgentSampler.swift` leer;
   Abdeckung um Zeile „Kein Log“ ergänzt.
6. (niedrig, Parsen) K2 Schritt 5: „Früh abbrechen“, sobald Werkzeugsuche (Werkzeug oder Zuggrenze) und `planMode`
   entschieden sind.
7. (niedrig, Pendeln) Vertrag: `AgentsLayout.slots(reserve:used:)` = `max(reserve.rows, used, 1)`; Stub und Test
   `testSlots` in K1b, Logik und Einsatz in der Ansicht in K4a (statt `AgentsView.swift:198`), K4b rechnet
   `fitAgentListToScreen` damit (`used = agentReport?.chats.count ?? 0`). Folge: `AgentsLayoutTests` 12 Tests.
8. (niedrig, Zählung) „5 Tests“ ersetzt: K1b nennt 7 geänderte/neue Layout-Tests, davon 6 rot (die von Befund 8
   genannten 6/5 plus `testSlots` aus Befund 7); K2 „sechs `AgentsLayoutTests`“.
9. (niedrig, `blob()`) Baustein nimmt nur das innere `message`-Objekt aus `use("b1","Bash",command:"swift build")`.
10. (niedrig, Anker) `AgentChatRow.body` ab `AgentsView.swift:382`; `fitListToScreen` `MonitorModel.swift:1280–1285`
    (K4b Dateien und Vorbild); Programmliste `ScrollView` ab `NebulaView.swift:1158` (K4a Vorbild und Lesepaket).

Zusätzlich auf Auftrag: K1 geteilt in **K1a** (Gerüst `AgentTranscript.swift`, `AgentChat`/`SessionFile`-Felder,
`AgentTranscriptTests`, 4 Dateien, ≤ 50 Aufrufe) und **K1b** (Gerüst Sampler/Layout, `AgentSamplerActivityTests`,
`AgentsLayoutTests`, 4 Dateien, ≤ 45 Aufrufe), je mit eigenem „Fertig wenn“ samt roter Testliste; Reihenfolge
K1a → K1b → K4a, K1a → K2 → Z → K3 (K3 auch nach K1b), K2 parallel zu K1b; Abdeckung auf K1a/K1b umgestellt;
Größen K2 ≤ 55, K3 ≤ 40 Aufrufe.
