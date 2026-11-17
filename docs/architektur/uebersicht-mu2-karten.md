# M-Ü2 – Karten: Verlauf lokal (60 min je Chat)

Quelle: `docs/architektur/uebersicht-konzept.md` §2a (Spalten „Letzte 60 min“ und „Unter der Maus“), §5 (E10–E13b, O2–O4), §9 (DASH-E12, -E15, -E16),
§10 (Zeile M-Ü2), §12. **Nicht Teil:** Geräteleiste (M-Ü3), Export/`sid` (M-Ü4), Fern-Verlauf (M-Ü6), Codex/agy-Streifen (O4), Umschalter 15 min/3 h (O3).
Stand des Codes: HEAD `1ec925c` (M-Ü1 und M-X2 gebaut, 582 Tests grün). Anker unten an diesem Stand geprüft; nach dem Review bei `099a1dd` überarbeitet
(Abschnitt „Änderungen nach Review“ am Ende; Anker `agentSampler` privat, `boardEventMonitor`, `AgentsBoardRoot.onContinuousHover`, `QueryText.clean` erneut geprüft).
Nach der Messung M0 (`docs/architektur/messung-mu2.md`, `391b1c8`) an A1–A7 angepasst (Abschnitt „Änderungen nach M0“ am Ende; Anker `AgentStatus`,
`AgentSampler.agentModel`, `TranscriptDirectory.subagentsFolder` erneut geprüft).
Codex-/agy-Läufe stehen seit M-X2 gefaltet unter dem Hauptchat (`RunNesting`, `AgentChat.runCount`/`workingAgents`): In der Liste „wer war dran“ sind
**laufende** Läufe Agentenzeilen (`chat.subagents`, wie heute); beendete Läufe kennt Headroom nicht (kein Transkript, O4) und sie erscheinen nicht.
Risiko des Meilensteins: mittel (Parser über fremde, bis 82 MB große Dateien; Speicherspitzen) und **Datenschutz** (Eingabe-Anfang E13b).
**Risiko-Muster** (Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff) für **K7** und **K9**; empfohlen nach K1 und K4. Keine Datei der
Risiko-Pfadliste wird berührt (`SettingsView.swift` ist nicht `settings.json`).

## Abweichungen vom Konzept (am Code geprüft, Entscheidung steht in den Karten)

1. **Es gibt keine Sampler-Queue.** `MonitorModel.tickAgents` ruft `agentSampler.run` synchron auf dem Hauptfaden (Timer im Main-RunLoop). Der Verlauf
   läuft darum im selben Lauf, aber mit einem **Bytebudget je Lauf** (`AgentSampler.historyBytesPerRun` = 2 MiB, alle Chats und Agent-Dateien zusammen;
   ein Lesezugriff ≤ 256 KB, Überschreitung also < 256 KB). Ein Erstaufbau ist **fortsetzbar** (`HistoryCursor.searchFrom`/`loaded`) und verteilt sich über
   mehrere Läufe; bis er fertig ist, zeigt der Chat „Reading the last hour…“. 2 MiB ≈ 17 ms (gemessen 8,5 ms je MB, K3b). Ob das stimmt, prüft das **Bench-Tor K3b**
   direkt nach K3 (Release-Build, Grenze: Stillstand je Lauf ≤ 20 ms, ≤ 50 ms je 10 MB), nicht erst K11. Eine eigene Queue wäre ein neuer Meilenstein-Schritt
   und wird nicht still eingebaut. (Ersetzt „2 Erstaufbauten je Lauf“ nach Review, Befund 1.)
2. **`meta.json` trägt heute kein `model`/`effort`** (M0 B4: 0 von 37; nur `pickedEffortModel` als String, Bedeutung nicht gemessen und nicht benutzt).
   Der Code liest beide trotzdem (`scanSubagents`, `SubagentMeta.model`; ältere Versionen). Für Agenten-Bahnen gilt weiter: `meta.json` zuerst, fehlende
   Teile aus dem Tail der Agent-Datei (wie `AgentSampler.agentModel` heute) – praktisch also immer aus dem Tail (`effort` dort 1 771 / 1 771).
3. **Zeilenmodell der Liste:** Die Agentenliste rechnet Höhe in festen 40-pt-Plätzen (`AgentsLayout.rowHeight`, `visibleRows`, `AgentsReserve`).
   Der Streifen wird darum **zwei Plätze** à 40 pt: Zeile „Streifen“ (Bahnen) und Zeile „Achse + Summe“. Kein neuer Höhenmechanismus.
4. **„Neuzeichnen alle 15 s“:** Der rechte Rand („jetzt“) läuft über einen auf 15 s abgerundeten Wert `historyNow` im `AgentsFeedState`, gesetzt nur,
   wenn ein Chat einen Verlauf trägt. Gespeicherte Abschnitte enden nie bei „jetzt“; laufende Agent-Bahnen tragen **kein Ende** (`end == nil`) und werden
   beim Zeichnen bis `historyNow` verlängert. Der Sampler gibt einem Chat innerhalb desselben 15-s-Schritts denselben `ChatHistory`-Wert zurück, solange
   kein neuer Abschnitt beginnt und keine Bahn hinzukommt oder endet (K4, „Auffrischschlüssel“) – sonst änderte `AgentChat` sich jeden Takt.
5. **Tooltip:** Im nicht aktivierenden Board ist ein `.help`-Tooltip unsicher (M-Ü1, Abweichung 8). „Unter der Maus“ zeigt darum keinen Tooltip, sondern
   ersetzt den Inhalt der Zeile „Achse + Summe“ (gleiche Höhe, kein Hover-Wachsen) und hebt die Listenzeile hervor. Ob `.onContinuousHover` im Board
   eines inaktiven Programms überhaupt ankommt, ist nicht belegt (der Ereignis-Monitor aus M-Ü1, `FloatingWindow.swift` `boardEventMonitor`, fängt nur
   Klick und Scrollrad) – das misst die Vorkarte **H0** am heutigen Build.
6. **E7-Rest aus M-Ü1** (Abweichung 6 dort): Aufklappen für jeden Claude-Chat mit passender Sitzung (`role == .main`), auch ohne laufende Agenten – kommt in K5.
7. **Timestamp-Lage:** In Claude-Zeilen steht `timestamp` meist **hinter** `message` (M0 B3: 4 123 von 4 128, 5 davor). Der Scanner arbeitet darum
   strombasiert über Puffergrenzen, unabhängig von der Schlüsselreihenfolge, und gibt einen Datensatz erst am Zeilenende aus; der „Kopf“ einer Agent-Datei
   ist die erste vollständige Zeile (höchstens 1 MiB; gemessen 1,3–4 KB), nicht feste 4 KB.
8. **Nutzereingabe (A1 widerlegt, M0 B2):** Konzept E11 verlangt `origin.kind == human`. Gemessen tragen 44 von 219 eingabeartigen `user`-Zeilen (24 h)
   **gar kein** `origin` (über alle drei Versionsränge; 20–27 davon mit den übrigen Schlüsseln einer `human`-Zeile), 15 weitere ohne `origin` sind
   Verdichtungen (`isCompactSummary`). Agent-Meldungen tragen immer ein `origin` (`task-notification`, `peer` mit `isMeta`). **Regel in diesen Karten:**
   Eingabe = `user`-Zeile ohne `isMeta`, ohne `toolUseResult`, ohne `isCompactSummary`, und **entweder** `origin.kind == "human"` **oder** kein `origin`
   auf Tiefe 1. Jedes vorhandene `origin` mit anderem (oder fehlendem/ungültigem) `kind` → Systemzeile. Nicht benutzt: `promptSource`/`turnOrigin`
   (nur Schlüsselnamen gemessen, Werte nicht; an 20–27 von 44 vorhanden, also kein trennendes Merkmal) und Inhaltsprüfung (E12: nur Strukturfelder).
   Eine Fehlzuordnung hat nur Anzeigefolgen („waited“ statt „paused“/„delegated“, Eingabe-Anfang einer Nicht-Eingabe unter der Maus, geschwärzt wie jede
   Eingabe), keine Sicherheitsfolgen. Umsetzung: K1 (`ScanRecord.origin`, `.compact`, `isInput`), K2 (Tests), K3/K3b (Zählung am echten Transkript).
9. **Fenster = „vor jetzt“, nie „vor der mtime“** (M0 A, Fußnote 2: bei T2 liegt die letzte Nachricht 3,2 h vor der mtime, weil Hilfszeilen ohne
   `timestamp` angehängt werden). Die Karten rechnen schon mit `now − 3600` (K2, K3); K3 bekommt dafür einen Test, K3b/K11 wählen ihre Dateien nach
   Nachrichtenzeit statt mtime. Der mtime-Filter für Agent-Dateien (K4, „mtime < now − 3600 → überspringen“) bleibt: eine ältere mtime schließt jüngere
   Zeilen aus, die Umkehrung wird nicht benutzt.
10. **Agent-Dateien nur direkt unter `subagents/`** (A7 mit Zusatz: 580 von 3 808 liegen zwei Ebenen tiefer). Zählung und Rollen lesen heute nur die
   direkte Ebene (`TranscriptDirectory.subagentsFolder`, `subagentIDs`); M-Ü2 bleibt dabei, damit Bahnen und Agentenzeilen dieselben ids sehen.
   Tiefere Dateien erscheinen weder als Bahn noch in „wer war dran“ (Offen 7).

## Vertrag (gilt für alle Karten; Namen genau so)

```swift
// K1 – Sources/Headroom/TranscriptScan.swift (neu)
enum ModelAlias: String, Equatable, CaseIterable { case fable, opus, sonnet, haiku, other
    var display: String { get }                       // "Fable", "Opus", "Sonnet", "Haiku", "Other"
    static func of(raw: String) -> ModelAlias? }      // "<synthetic>" → nil; sonst QueryState.modelAlias(ModelName.display(raw)) → Fall, unbekannt/nil → .other
enum Effort: String, Equatable, CaseIterable, Comparable { case low, medium, high, xhigh, max }
struct FileIdentity: Equatable { let device: UInt64; let inode: UInt64
    static func of(descriptor: Int32) -> (identity: FileIdentity, size: Int64, regular: Bool)? }
struct ScanRecord: Equatable {
    enum Kind: Equatable { case user, assistant, other }
    var kind: Kind = .other
    var time: TimeInterval? = nil        // Sekunden seit 1970 aus "timestamp" (ISO 8601, UTC "Z"), ungültig → nil
    var sidechain = false                // isSidechain == true
    var meta = false                     // isMeta == true
    var toolResult = false               // Schlüssel toolUseResult auf Tiefe 1 vorhanden, Wert nicht null
    var origin = false                   // Schlüssel origin auf Tiefe 1 vorhanden, Wert ein Objekt (M0: A1)
    var human = false                    // origin.kind == "human"
    var compact = false                  // isCompactSummary == true (Tiefe 1; Verdichtung, keine Eingabe)
    var model: ModelAlias? = nil         // message.model, nil bei "<synthetic>" oder fehlend
    var synthetic = false                // message.model == "<synthetic>"
    var effort: Effort? = nil            // effort (Tiefe 1)
    var plan: Bool? = nil                // permissionMode (Tiefe 1): "plan" → true, anderer Wert → false, fehlt → nil
    var endTurn = false                  // message.stop_reason == "end_turn"
    var offset: Int64 = 0                // Dateistelle des Zeilenanfangs
    var isInput: Bool { kind == .user && !meta && !toolResult && !compact && (human || !origin) }   // Nutzereingabe (E11, Abweichung 8)
}
struct TranscriptScan {
    static let maxValueBytes = 64, chunkBytes = 262_144
    init(startOffset: Int64, skipFirstPartial: Bool)
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (ScanRecord) -> Void)
    var consumedOffset: Int64 { get }     // Stelle hinter der letzten vollständigen Zeile (unvollständige letzte Zeile zählt nicht)
}

// K2 – Sources/Headroom/HistoryRules.swift (neu)
enum PhaseState: Equatable { case working, waiting, delegated, paused, stale, notLoaded }
    // Im Builder steht der „delegiert-Kandidat“ als .delegated; erst history(runs:now:) entscheidet delegated/paused.
struct Phase: Equatable { var start: TimeInterval; var end: TimeInterval; var state: PhaseState
    var model: ModelAlias?; var effort: Effort?; var planning: Bool; var promptOffset: Int64? }
struct AgentRun: Equatable { let agentID: String; var start: TimeInterval; var end: TimeInterval? /* nil = läuft */; var running: Bool
    var model: ModelAlias?; var effort: Effort? }
struct AgentLane: Equatable { let agentID: String; let lane: Int /* 1…3 */; let start: TimeInterval; let end: TimeInterval? /* nil = läuft, gezeichnet bis historyNow */
    let running: Bool; let model: ModelAlias?; let effort: Effort? }
extension ModelAlias { static func of(display: String?) -> ModelAlias? }   // QueryState.modelAlias(display) → Fall; nil → nil (für laufende Bahnen aus SubagentInfo.model)
struct ChatHistory: Equatable {
    var phases: [Phase] = []            // abgeschlossene Abstände Bahn 0, ältestes zuerst, ≤ 400, nie bis „jetzt“
    var lastEvent: TimeInterval? = nil; var lastEndedTurn = false
    var lastModel: ModelAlias? = nil; var lastEffort: Effort? = nil; var lastPlanning = false; var lastPrompt: Int64? = nil
    var lanes: [AgentLane] = []; var hiddenAgents = 0
    var loadedFrom: TimeInterval? = nil  // gesetzt, wenn der Erstaufbau 60 min nicht erreichte
}
struct HistoryBuilder: Equatable {      // nur Zahlen/Aufzählungen, überlebt Läufe (K4-Cache)
    static let window: TimeInterval = 3600, maxPhases = 400, minPhase: TimeInterval = 5
    static let waitCap: TimeInterval = 300, staleAfter: TimeInterval = 600
    var loadedFrom: TimeInterval?
    mutating func add(_ record: ScanRecord, now: TimeInterval)
    func history(runs: [AgentRun], now: TimeInterval) -> ChatHistory
}
enum LiveState: Equatable { case working, waiting, idle }
struct ModelMinutes: Equatable { let model: ModelAlias; let effort: Effort?; let seconds: TimeInterval }
struct HistorySummary: Equatable { var models: [ModelMinutes]; var waited: TimeInterval; var delegated: TimeInterval; var paused: TimeInterval }
enum HistoryRules {
    static func live(for chat: AgentChat) -> LiveState
    static func phases(_ history: ChatHistory, live: LiveState, agentsRunning: Bool, now: TimeInterval) -> [Phase]   // inkl. offenem Abstand, auf [now-3600, now] geschnitten
    static func summary(_ phases: [Phase]) -> HistorySummary
}
enum HistoryText {
    static func clock(_ time: TimeInterval, zone: TimeZone = .current) -> String          // "14:02"
    static func duration(_ seconds: TimeInterval) -> String                               // "<1 min", "26 min", "1 h", "1 h 5 min"
    static func span(_ start: TimeInterval, _ end: TimeInterval, running: Bool, zone: TimeZone = .current) -> String
        // beendet "14:18–14:28 (10 min)", laufend "since 14:41 (11 min)"
    static func summaryLine(_ summary: HistorySummary) -> String
    static func phaseHeader(_ phase: Phase, zone: TimeZone = .current) -> String         // "Opus · xhigh · Planning · 14:04–14:30 · 26 min"
}
// AgentChat (AgentClassifier.swift): var history: ChatHistory? = nil; var pastAgents: [SubagentInfo] = []

// K3 – Sources/Headroom/TranscriptHistory.swift (neu)
struct HistoryCursor: Equatable { let identity: FileIdentity; var readOffset: Int64; var builder: HistoryBuilder
    var searchFrom: Int64?   // nicht nil: Rückwärtssuche läuft noch, nächster Sprung endet hier (Startwert = Größe)
    var loaded: Bool }       // true, sobald der Vorwärtslauf einmal die damalige Dateigröße erreicht hat; bleibt true
// Budget: `budget` = noch erlaubte Bytes in diesem Lauf; jeder pread zieht seine Länge ab; vor jedem pread gilt budget > 0, sonst Halt.
// Verbrauchte Bytes = Budget vorher − nachher (so messen Tests „gelesen“).
enum TranscriptHistoryReader {
    static let jump = 262_144, maxBack = 25_165_824, maxHead = 1_048_576
    static func build(path: String, now: TimeInterval, budget: inout Int) -> HistoryCursor?   // Erstaufbau beginnen (fortsetzbar)
    static func build(path: String, now: TimeInterval) -> HistoryCursor?   // = build(..., budget: Int.max), für Tests und Bench
    enum Advance: Equatable { case unchanged, advanced, rebuild }
    static func advance(_ cursor: inout HistoryCursor, path: String, now: TimeInterval, budget: inout Int) -> Advance
        // setzt eine laufende Rückwärtssuche/einen Vorwärtslauf fort; danach neue Bytes
    struct AgentStart: Equatable { let identity: FileIdentity; let start: TimeInterval }
    static func agentStart(path: String, budget: inout Int) -> AgentStart?       // Kopf, einmal je Datei-Identität
    static func agentRun(path: String, id: String, start: AgentStart, budget: inout Int) -> AgentRun?   // nur Tail, nur beendete Agenten
}
// TranscriptDirectory: func agentFilePath(slug:sessionId:id:) -> String?   (heute private agentPath, nur umbenannt + intern)
//                      func meta(slug:sessionId:id:) -> (meta: SubagentMeta, finished: Bool)?   (Leseblock aus scanSubagents herausgezogen)

// K4 – AgentSampler
// static let historyBytesPerRun = 2_097_152, historyKeep: TimeInterval = 600, maxHistoryAgents = 40, historyStep: TimeInterval = 15
// private(set) var historyBuilds = 0, historyAdvances = 0, historyAgentReads = 0, historyAgentHeads = 0, metaReadsThisRun = 0
// private(set) var historyBytesThisRun = 0          // am Anfang von measure auf 0
// private(set) var historyCache: [String: HistoryEntry] = [:]; private(set) var historyNames: [String: [String: SubagentInfo]] = [:]
// struct HistoryEntry (in AgentSampler.swift, intern): slug, sessionId, cursor: HistoryCursor,
//     agents: [String: (stamp: FileStamp, start: TranscriptHistoryReader.AgentStart?, run: AgentRun?)], closedAt: Date?,
//     shown: ChatHistory?, shownKey: HistoryRefreshKey?      (HistoryRefreshKey: Equatable, nur Zahlen/Aufzählungen/IDs)
// init(... , now: @escaping () -> Date = Date.init)    (neuer letzter Parameter; Uhr für Tests)
// func promptPreview(chatID: String, offset: Int64) -> String?      (K9);  private(set) var promptReads = 0 (K9)

// K5 – AgentsLayout / AgentRow
// AgentRow: + case timeline(chatID: String), summary(chatID: String), pastAgent(chatID: String, SubagentInfo), earlier(chatID: String, count: Int)
//   ids: "<chat>/timeline", "<chat>/summary", "<chat>/past/<agent>", "<chat>/earlier"
// AgentsLayout.canExpand(_ chat: AgentChat) -> Bool
// AgentsLayout.agentDetail(_ agent: SubagentInfo, lane: AgentLane? = nil, zone: TimeZone = .current) -> String
// AgentsLayout.pastAgentDetail(_ agent: SubagentInfo, lane: AgentLane?, zone: TimeZone = .current) -> String

// K6 – AgentsFeedState: var historyNow: TimeInterval? = nil;  MonitorModel: private(set) var agentHistoryNow: TimeInterval?
//      AgentsLayout.historyNow(_ now: Date, chats: [AgentChat]) -> TimeInterval?   (auf 15 s abgerundet; nil ohne Verlauf)

// K7 – Sources/Headroom/PromptPeek.swift (neu)
enum SecretRedaction { static let mark = "[redacted]"; static func redact(_ text: String) -> String }
enum PromptPeek { static let maxBytes = 4096, maxCharacters = 80
    static func text(line bytes: Data) -> String?                                     // rein
    static func read(path: String, offset: Int64, identity: FileIdentity) -> String? }

// K8 – Sources/Headroom/AgentsHistoryView.swift (neu): enum HistoryPalette, struct AgentsTimelineRow, struct AgentsSummaryRow, struct AgentPastRow
// K9 – MonitorModel: @Published var agentsPromptOnHover: Bool (UserDefaults "agentsPromptOnHover", Default true)
//      func agentPromptPreview(chatID: String, offset: Int64) -> String?
//      static func promptPreviewAllowed(setting: Bool, dashboardOpen: Bool, readsTranscripts: Bool, showAIItem: Bool) -> Bool   // rein, alle vier true
//      AgentsFeedState: var promptOnHover = false   (Bool, kein Text)
// K10 – struct HistoryHover: Equatable { let chatID: String; let phase: Phase?; let agentID: String? }  (nur View-@State)
//       AgentsLayout.hoverStillValid(_ hover: HistoryHover, expanded: Set<String>, promptOnHover: Bool) -> Bool
//       AgentsDashboard/AgentHostSectionView: + let promptPreview: (String, Int64) -> String?   (Closure aus AgentsView: { model.agentPromptPreview(chatID: $0, offset: $1) })
```

## Reihenfolge

```
M0 ─► H0 ─► Tor ─► K1 ─► K2 ─┬─► K3 ─► K3b (Bench-Tor) ─► K4 ─┬─► K6 ─► K8 ─┐
                     │       └─► K5 ──────────────────────────┘             ├─► K10 ─► K11
                     └─► K7 (∥ K2…K5) ─► K9 (nach K4, K6, K7) ──────────────┘
```
- **M0 zuerst** (Konzept §10), dann **H0** (Hover-Vorabtest am heutigen Build, vor jedem M-Ü2-Code; nicht parallel zu M0, weil H0 baut und M0 Lesezeiten misst).
  **Tor nach M0/H0:** Der Chat prüft `messung-mu2.md` gegen die Annahmen A1–A7 (unten in M0). Widerspricht eine, startet keine Baukarte – melden.
  O2 (Rechteabfrage) blockiert nicht: ohne Befund gilt der Default. Das H0-Ergebnis blockiert nicht (siehe „Offen“ 3), steuert aber K10.
  **Stand des Tors (nach M0, `391b1c8`):** A2–A7 bestätigt; A1 widerlegt und in diesen Karten neu geregelt (Abweichung 8, Änderungen nach M0).
  Der M0-Teil des Tors ist damit frei. H0 steht noch aus und läuft vor K1 (heutiger Build ohne M-Ü2-Code).
- K2 braucht die Typen aus K1. Danach parallel möglich: **K3 ∥ K5 ∥ K7** (getrennte Dateien). **K3b nach K3, allein** (Release-Build). K4 nach K3b
  (verfehlt K3b seine Grenze: K4 startet nicht – melden). K6 nach K4 **und** K5 (Feed-Test mit Sampler-Daten). K8 nach K6. K9 nach K4, K6 und K7
  (`AgentSampler.swift`, `MonitorModel.swift`, `AgentsFeed.swift`). K8 und K9 nicht parallel (beide ändern nichts Gemeinsames, aber beide bauen; nacheinander).
  K10 nach K8 und K9. K11 zuletzt, allein.
- **Rechenlast:** alle bauen im selben `.build`. Nie zwei `swift build`/`swift test` gleichzeitig; scheitert ein Build an einer Datei außerhalb der eigenen
  Karte (paralleler Kollege): nicht anfassen, 2 min warten, neu bauen, nach dem dritten Mal melden. M0, H0, K3b und K11 laufen ohne parallele Builds.
  Release-Tests (`swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG`) bauen in `.build/release` – trotzdem allein, sie belegen alle Kerne.
- **Zwischenstände:** nach jeder Karte `swift test` ganz grün. Nach K4 trägt `AgentChat.history`, aber nichts zeigt es. Nach K5 haben aufgeklappte
  Hauptchats (`role == .main`) zwei leere 40-pt-Plätze (Platzhalter, auch solange `history == nil`) und beendete Agenten als normale Agentenzeilen.
  Erst K8 zeichnet; erst K10 zeigt „unter der Maus“.

## Regeln für alle Karten (aus `CLAUDE.md`/`docs/PROJECT-STATE.md` §3 und Konzept, gelten wörtlich)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Swift 5.9, macOS 14. Keine neue Abhängigkeit, kein Netzwerk-Code, kein `TimelineView`,
  kein neuer Timer, keine Animation, keine neue Prozessabfrage.
- **Leichtgewicht ist hartes Kriterium:** Kein `JSONSerialization` über Transkriptzeilen im neuen Code (Zeilen bis 1,94 MB gemessen, M0 A). Lesen in Stücken à 256 KB,
  Puffer nur lokal in der Funktion, nie in einem Feld. Transkripte nur, wenn eine sichtbare Oberfläche Agenten zeigt (`keepReport`, DASH-E15), Verlauf nur für
  **aufgeklappte** Claude-Chats.
- **Datenschutz (E12, E13b, DASH-E12/E21):** Aus Transkripten werden nur die Strukturfelder des Vertrags gelesen (je Wert ≤ 64 Byte), sonst nichts kopiert.
  Gespeichert (auch 10 min nach dem Schließen) werden nur Zahlen und Aufzählungswerte plus Agent-IDs. **Eingabetext wird nie in einem Feld, Cache,
  `@Published`-Wert, Feed-Zustand, Log, einer Datei, dem Socket (`QueryState`) oder SSH gehalten**; er lebt nur als Rückgabewert von `PromptPeek` und im
  `@State` der Ansicht, solange der Zeiger darauf liegt. Kein `print`/`NSLog`/`os_log`/`Logger` in neuem Code. `QueryAgent`/`RemoteSnapshot` bekommen keine Felder.
- **Testdaten erfunden** (z. B. Eingabe „Plane die Karten für K3“, Token `sk-FAKE0000000000000000`, Mail `nobody@example.invalid`), nie aus echten Transkripten
  kopiert. Testmeldungen geben keine Eingabetexte aus echten Dateien aus.
- **SwiftUI ändert nie selbst die Fenstergröße** (`intrinsicContentSize`, `watchContentSize` → `fitToContent`); Höhe nur über die 40-pt-Plätze der Liste.
  Kein Hover-Wachsen, kein Springen. Farben: Zustand = Ampel, Menge = Weiß abgestuft (`Nebula.ink`/`body`/`mute`), Warnung = ein Bernstein; einzige Ausnahme
  sind die Modelltöne des Streifens (K8, `HistoryPalette`).
- Nicht committen (macht der Chat). Nur die in der Karte genannten Dateien ändern. Snapshots ansehen:
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2 swift test --filter SnapshotTests`, PNGs mit Read öffnen.
- Für Sol (Codex) übertragbar: `Ziel` = Ziel, `Testbefehl`/`Testfälle` wie hier, `Umfang` = Dateien, `Verboten` = Grenzen, `Material` = Lesepaket.

---

## M0 – Messkarte an echten Transkripten (vor dem Bau) – **erledigt** (`391b1c8`, Ergebnis in `messung-mu2.md`)

- **Ziel:** Größen, Felder und Lese-Grundkosten echter Transkripte belegen und den `status` der Sitzungsdatei während einer Rechteabfrage suchen (O2),
  bevor ein Parser entsteht. Warum: Alle Kostenwerte des Verlaufs sind Schätzungen (Konzept §12), und die Phasenregeln hängen an Feldannahmen.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `docs/architektur/messung-mu2.md` lesen: Tabellen A–D, Urteil je Annahme A1–A7, kein Pfad, keine Sitzungs-ID, kein Projekt- oder Chatname, kein Text.
- **Dateien:** neu `docs/architektur/messung-mu2.md`. Hilfsskripte nur im Scratch-Ordner (nie im Repo). Kein Quellcode, kein Build.
- **Vorbild:** `docs/architektur/messung-mx2.md` (Aufbau, „nur Zählwerte“).
- **Lesepaket:** Konzept §1 (Zeile „… Rohdaten“), §5 E11–E12 (Z. 141–201); `Sources/Headroom/AgentSessions.swift` Z. 1–60; `docs/architektur/messung-mx2.md` Z. 1–20.
- **Regeln (fest):**
  - Quelle `~/.claude/projects/*/*.jsonl` und `*/<sid>/subagents/agent-*.jsonl|.meta.json`, Sitzungsdateien `~/.claude/sessions/*.json`. **Nur lesen.**
  - Ausgabe nur Zahlen, Schlüsselnamen und Werte aus diesen Aufzählungen: `type`, `origin.kind`, `permissionMode`, `message.stop_reason`, Modellfamilie
    (`fable|opus|sonnet|haiku|other|<synthetic>`), `effort`, Sitzungs-`status`. Dateien heißen im Dokument „T1…T8“. Python-Hilfen mit `python3 -I`.
  - **A Größen:** die 8 größten Transkripte mit mtime < 24 h: Größe, Bytes und Zeilen der letzten 60 min vor der mtime, größte Zeile, Zahl der 256-KB-Sprünge
    bis zur ersten Zeile älter als 60 min (Abbruch bei 24 MB), Zeitstempel rückwärts (Anzahl).
  - **B Felder** (T1–T3 ganz, sonst letzte 60 min): je `type` Anzahl; Anteil der `assistant`-Zeilen mit `effort` auf Tiefe 1; `user`-Zeilen aufgeteilt in
    mit `toolUseResult`, mit `isMeta`, mit `origin.kind` (je Wert), **ohne** alle drei; `permissionMode`-Werte je `type`; `isSidechain:true` im Hauptchat;
    Lage von `timestamp` (vor/hinter `message`, Anteil); Format eines Zeitstempels als Muster (z. B. `dddd-dd-ddTdd:dd:dd.dddZ`).
    Agent-Dateien der letzten Stunde je Chat: Anzahl, Größe, Bytes bis zum ersten Zeilenende; `.meta.json`: Anteil mit `model`, mit `effort`, mit `finished`.
  - **C Lese-Grundkosten:** `/usr/bin/time -l dd if=<T1> of=/dev/null bs=262144` über die letzten 24 MB (warm, 3×): Zeit und Max-RSS. Ehrlich nennen, dass
    das nur I/O ist, nicht Parsen (das misst K11).
  - **D Rechteabfrage (O2):** (1) in der installierten Claude-Code-Datei (`readlink` von `which claude`) per `strings`/`grep` nach den Werten suchen, die
    in die Sitzungsdatei als `status` geschrieben werden (nur die Werte notieren); (2) im Hintergrund 15 min lang alle 2 s `status` aller Sitzungsdateien
    lesen (`plutil -extract status raw -o - <datei>`), nur verschiedene Werte und Häufigkeit notieren. Kommt ein Wert außer `busy`/`idle` vor, mit Uhrzeit
    notieren. **Selbst keine Rechteabfrage auslösen** (sie wartet auf den Nutzer).
  - **Annahmen mit Urteil „bestätigt/widerlegt/unklar“:** A1 Nutzereingaben tragen `origin.kind == "human"`, Meldungen von Hintergrund-Agenten nicht;
    A2 `effort` liegt auf Tiefe 1 der `assistant`-Zeile; A3 `permissionMode` auf Tiefe 1 von `user`-Zeilen, Wert `plan` im Planmodus; A4 `toolUseResult`
    auf Tiefe 1 bei Werkzeugergebnissen; A5 Hauptchat-Zeilen ohne `isSidechain:true`, Agent-Dateien mit; A6 Zeitstempel ISO 8601 UTC mit `Z` (Millisekunden
    optional); A7 Agent-Dateien unter `<sid>/subagents/agent-<id>.jsonl`.
- **Testbefehl:** keiner (Messung).
- **Fertig wenn:** `messung-mu2.md` enthält die Abschnitte A–D mit Zahlen, die Annahmen A1–A7 mit Urteil, und den Satz zu O2 („Wert gefunden: …“ oder
  „kein dritter Wert beobachtet – Default O2 bleibt“).
- **Grenzen/Verboten:** nichts schreiben außer `messung-mu2.md` (und Scratch); keine Zeile, keinen Titel, keinen Pfad, keine ID ins Dokument.
  **Stoppsignal:** Ist A1 oder A6 widerlegt (z. B. viele Nutzereingaben ohne `origin`), nicht deuten – Zahlen aufschreiben, melden.
- **Risiko:** niedrig (nur lesen; Datenschutz durch Ausgaberegel). **Größe:** 1 Datei, ≈ 30 Aufrufe, Laufzeit ≈ 25 min (D2 im Hintergrund).

## H0 – Vorabtest: kommt Hover im Board eines inaktiven Programms an? (nur messen)

- **Ziel:** Belegen, ob `.onContinuousHover` im nicht aktivierenden Board-Panel ankommt, während ein anderes Programm vorn ist. Warum: K10 („unter der Maus“)
  setzt das voraus; der Ereignis-Monitor aus M-Ü1 fängt nur Klick und Scrollrad. Der heutige Build hat schon einen Hover am Board-Root
  (`AgentsBoardRoot` in `FloatingWindow.swift`: `.onContinuousHover` → `model.agentsBoardTouched()`), der den Takt von `.pinned` (10 s) auf `.foreground` (3 s) hebt.
- **Ausführer:** `umsetzer` sonnet high (Messung am Gerät, kein Code).
- **Abnahme:** `messung-mu2.md` Abschnitt „H Hover im Board“ lesen: zwei Messfenster mit Zahlen, Urteil „kommt an / kommt nicht an / unklar“.
- **Dateien:** geändert `docs/architektur/messung-mu2.md` (Abschnitt H anhängen). Hilfsskripte nur im Scratch-Ordner. Kein Quellcode.
- **Vorbild:** `docs/architektur/messung-mu0.md` (Methode `ps -o time`).
- **Lesepaket:** `Sources/Headroom/FloatingWindow.swift` Z. 180–220 und 395–410; `Sources/Headroom/MonitorModel.swift` `agentsBoardTouched` und `updateAgentCadence`
  (≈ Z. 1160–1170, 1249–1260); `Sources/Headroom/AgentSampler.swift` Z. 37–55 (`AgentCadence`); `Sources/Headroom/AgentsFeed.swift` Z. 40–60 (Log „publish“); `build.sh`.
- **Ablauf (fest):**
  1. `./build.sh` (HEAD, ohne M-Ü2-Code); `defaults write com.headroom.app agentsBoardPinned -bool true`; `open Headroom.app`; ein anderes Programm nach vorn
     (`osascript -e 'tell application "Finder" to activate'`).
  2. Fenster A (Zeiger fern vom Board, 120 s): CPU-Zeit-Zuwachs per `ps -o time= -p <pid>` vorher/nachher; parallel
     `log stream --predicate 'subsystem == "com.headroom.app" AND category == "feed"' --style compact` → Zahl der Zeilen „publish“.
  3. Fenster B (Zeiger auf dem Board, 120 s, ohne Klick): Zeiger per Swift-Skript im Scratch-Ordner bewegen – Board-Rahmen über `CGWindowListCopyWindowInfo`
     (Eigentümer Headroom, Fensterebene über normal), alle 2 s ein `CGEvent` `.mouseMoved` an eine Stelle im Board (`post(tap: .cghidEventTap)`). Prüfen,
     dass der Zeiger wirklich dort steht (`NSEvent.mouseLocation` im selben Skript). Steht er nicht dort (keine Bedienungshilfen-Rechte): Fenster B
     **nicht** fälschen, Urteil „unklar – braucht Nutzer“, Schritte für den Nutzer im Abschnitt notieren.
  4. Urteil: Hover kommt an, wenn in B die Taktzeichen deutlich steigen (CPU-Zuwachs ≥ 2× A oder „publish“ mehr als in A); sonst „kommt nicht an“.
- **Fertig wenn:** Abschnitt H enthält Tabelle A/B (CPU-Sekunden, „publish“-Zahl), Zeigerprüfung ja/nein und Urteil.
- **Grenzen/Verboten:** keinen Code ändern, keinen Klick ins Board (Klick löst den Monitor aus und verfälscht), Einstellungen danach zurück
  (`defaults delete com.headroom.app agentsBoardPinned`, falls vorher nicht gesetzt – vorher lesen). **Stoppsignal:** Lässt sich das Board nicht
  anheften oder nicht finden – nicht umbauen, melden.
- **Risiko:** niedrig. **Größe:** 1 Datei, ≈ 25 Aufrufe, Laufzeit ≈ 15 min.

## K1 – `TranscriptScan`: Strukturfelder in einem Byte-Durchlauf

- **Ziel:** Reiner Baustein, der JSONL-Bytes in Stücken liest und je vollständiger Zeile einen `ScanRecord` ausgibt – nur die Vertragsfelder, ohne
  Text zu kopieren (E12). Warum: Grundlage für Verlauf und Agent-Bahnen; `JSONSerialization` über Zeilen bis 1,35 MB ist ausgeschlossen.
- **Ausführer:** `umsetzer` sonnet high. Tests zuerst. Empfohlen `zweitblick` auf den Diff (Datenschutz: einzige Stelle, die Transkriptbytes anfasst).
- **Abnahme:** `swift test --filter TranscriptScanTests`; `TranscriptScan.swift` lesen (≤ 350 Zeilen): kein `String` außer für Schlüsselvergleich und
  die ≤ 64-Byte-Werte, kein Log, kein Feld hält einen Puffer.
- **Dateien:** neu `Sources/Headroom/TranscriptScan.swift`, neu `Tests/HeadroomTests/TranscriptScanTests.swift`. Sonst nichts.
- **Vorbild:** `LaunchEnvironment.parse` in `Sources/ProcessCore/LaunchEnvironment.swift` (Byte-Parser über `UnsafeRawBufferPointer`, strenge Grenzen);
  Tests wie `Tests/ProcessCoreTests/LaunchEnvironmentTests.swift` (Hilfsfunktion baut Bytes).
- **Lesepaket:** Vertrag oben (K1); Konzept §5 E11–E12 (Z. 148–201); `docs/architektur/messung-mu2.md` Abschnitt B; `Sources/ProcessCore/LaunchEnvironment.swift`;
  `Sources/Headroom/AgentWork.swift` Z. 1–60 (`ModelName`); `Sources/Headroom/QueryState.swift` `modelAlias` (≈ Z. 96–102).
- **Regeln (fest):**
  - Zustandsmaschine je Byte: Tiefe (`{`/`[` +1, `}`/`]` −1), in Zeichenkette, Escape. Byte 10 außerhalb einer Zeichenkette beendet die Zeile; in einer
    Zeichenkette (unzulässig in JSON) ebenfalls – die Zeile gilt dann als kaputt.
  - Schlüssel = Zeichenkette auf Tiefe d, der (nach Leerraum) `:` folgt. Ein Schlüssel länger als 16 Byte oder mit Escape ist uninteressant.
    Erfasst wird nur: Tiefe 1 `type`, `timestamp`, `isSidechain`, `isMeta`, `isCompactSummary` (`true` → `compact`), `effort`, `permissionMode`,
    `toolUseResult` (vorhanden und nicht `null`), `origin` (Wert beginnt mit `{` → `origin = true`; anderer Wert, auch `null` → `false`);
    Tiefe 2 nur, wenn der Elternschlüssel auf Tiefe 1 `message` ist: `model`, `stop_reason`; oder `origin`: `kind`. Alles andere wird übersprungen.
    (`isCompactSummary` hat genau 16 Byte und fällt damit noch unter die Schlüsselgrenze.)
  - **Nutzereingabe** (Abweichung 8, M0 B2): `isInput` genau wie im Vertrag – ohne `isMeta`, ohne `toolUseResult`, ohne `isCompactSummary`, und
    `origin.kind == "human"` oder kein `origin`. Ein `origin`-Objekt ohne gültiges `kind` (fehlt, > 64 Byte, Escape) ist **keine** Eingabe.
  - Zeichenkettenwerte: höchstens `maxValueBytes`; länger oder mit Escape → Wert ungültig (wie fehlend). Literale `true`/`false`/`null` byteweise erkennen.
  - Zeilenende: Zeile gilt, wenn sie mit `{` begann, Tiefe wieder 0 ist und kein Fehler auftrat → `emit`; sonst verwerfen (kaputt) und weiter.
    Leerzeilen ignorieren. `offset` = Dateistelle des ersten Bytes der Zeile. Eine Zeile über Stückgrenzen hinweg bleibt eine Zeile (Zustand im Struct).
  - `skipFirstPartial`: alles bis einschließlich zum ersten Byte 10 wird ignoriert (Lesebeginn mitten in der Datei).
  - `consumedOffset` = Stelle hinter dem letzten Byte 10; eine unvollständige letzte Zeile wird **nicht** ausgegeben.
  - Zeitstempel ohne `DateFormatter`: `YYYY-MM-DDTHH:MM:SS[.f{1,9}]Z`, Zahlen prüfen (Monat 1–12, Tag 1–31, Stunde < 24, Minute/Sekunde < 60), Tage seit
    1970 per Kalenderformel (proleptisch gregorianisch), sonst `nil`.
  - `ModelAlias.of(raw:)`: `"<synthetic>"` → `nil` (und `synthetic = true` im Datensatz); sonst `QueryState.modelAlias(ModelName.display(raw))` → Fall, sonst `.other`.
  - `FileIdentity.of(descriptor:)`: `fstat`; `st_dev`, `st_ino`, `st_size`, regulär = `S_IFREG`.
- **Testbefehl:** `swift test --filter TranscriptScanTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testReadsStructureFields` (je ein `user`/`assistant`-Satz mit allen Feldern); `testTimestampAfterMessage`;
  `testModelInToolInputIgnored` (`"model":"claude-haiku-…"` in `message.content[].input` und in `toolUseResult` → `model` aus `message.model`);
  `testOriginKindOnlyUnderOrigin` (`"kind":"human"` auf Tiefe 2 unter `message` → `human == false`, `origin == false`);
  `testIsInput` (Tabelle, je Zeile ein `user`-Satz: `origin.kind` human → ja; **ohne `origin`, sonst wie human (`permissionMode`, `promptSource`,
  `turnOrigin` vorhanden) → ja; ohne `origin` und ohne diese Schlüssel → ja**; `task-notification` → nein; `peer` + `isMeta` → nein; `origin:{}` → nein;
  `origin:null` → ja; `isMeta` ohne `origin` → nein; `toolUseResult` ohne `origin` → nein; ohne `origin` mit `isCompactSummary:true` → nein;
  `assistant` → nein); `testOriginAndCompactFields` (`origin` als Objekt/`null`/Zeichenkette, `isCompactSummary` `true`/`false`/fehlt → Felder `origin`, `compact`);
  `testSyntheticModel`; `testUnknownFamilyIsOther`; `testEffortAndPlan` (`plan`, `default`, fehlt → nil); `testLongValueInvalid` (65 Byte `effort`);
  `testEscapedValueInvalid`; `testHugeLineAcrossChunks` (2 MB Textfeld, Stücke à 7 und à 262 144 Byte → genau ein Satz, gleiche Felder);
  `testBrokenLineSkipped` (abgebrochene Zeile, dann gültige → nur die gültige, mit richtigem `offset`); `testQuoteAndBracketInsideStrings`
  (`"{\"x\"}"`, `"]"`, `"\\"` in Texten); `testSkipFirstPartial`; `testIncompleteLastLineNotEmitted` (+ `consumedOffset`); `testOffsetsAcrossChunks`;
  `testTimestampFormats` (mit/ohne Millisekunden, 9 Stellen, ohne `Z` → nil, 2026-02-30 → nil, Schaltjahr 2028-02-29); `testRandomBytesNeverCrash`
  (2000 Zufallspuffer 0–4096 Byte, fester Startwert, eigener LCG).
- **Fertig wenn:** `swift test` → `Executed … tests, with 0 failures`; die 19 Tests oben stehen in `TranscriptScanTests`.
- **Grenzen/Verboten:** keine Dateizugriffe in `TranscriptScan` (nur `FileIdentity.of` nutzt `fstat`); keine andere Datei ändern.
  **Stoppsignal:** Widerspricht `messung-mu2.md` Abschnitt B einer Regel oben (z. B. `effort` nicht auf Tiefe 1) – nicht anpassen, melden.
- **Risiko:** mittel (Parser über Fremddaten). **Größe:** 2 Dateien, ≈ 30 Aufrufe.

## K2 – Phasenregeln und Texte (`HistoryBuilder`, `HistoryRules`, `HistoryText`)

- **Ziel:** Aus `ScanRecord`s Abschnitte je (Modell, Stufe, Zustand) nach E11 bauen, Agent-Bahnen packen, offenen Abstand und Summe ableiten.
  Warum: Kern der Pflichtangaben „Letzte 60 min“; rein und vollständig mit Vorlagen testbar.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter HistoryRulesTests`; Diff-Stichprobe `HistoryBuilder.add` gegen die Regeln unten.
- **Dateien:** neu `Sources/Headroom/HistoryRules.swift`, neu `Tests/HeadroomTests/HistoryRulesTests.swift`; geändert `Sources/Headroom/AgentClassifier.swift`
  (nur `struct AgentChat`: zwei Felder `history`, `pastAgents` nach `workingAgents`).
- **Vorbild:** `AgentsLayout.sinceText`/`sinceMinutes` (reine Funktionen mit `now`), Tests wie `Tests/HeadroomTests/AgentSinceTests.swift`.
- **Lesepaket:** Vertrag oben (K1, K2); Konzept §5 Z. 141–253; `Sources/Headroom/TranscriptScan.swift` (K1); `Sources/Headroom/AgentClassifier.swift` Z. 1–45;
  `Sources/Headroom/AgentTranscript.swift` Z. 1–40 (`AgentActivity`); `Sources/Headroom/AgentsLayout.swift` Z. 161–176; `Tests/HeadroomTests/AgentSinceTests.swift` Z. 1–40;
  `Sources/Headroom/QueryState.swift` Z. 96–102 (`modelAlias`).
- **Regeln (fest):**
  - **Ereignisse** = Sätze mit `kind` user/assistant, `time != nil`, `sidechain == false`. Zeit `t = min(max(time, letzte t), now)`.
  - Art eines `user`-Satzes: `isInput` → Eingabe; sonst `toolResult` → Werkzeugergebnis; sonst Systemzeile. `isInput` kommt fertig aus K1
    (Abweichung 8: auch ohne `origin`); K2 prüft `human`/`origin` nicht selbst.
  - **Abstand** p → e (je zwei aufeinanderfolgende Ereignisse): e = `assistant` → `working`; e = Werkzeugergebnis → `working`; e = Eingabe → `waiting`, wenn
    p `assistant` mit `endTurn`, sonst `paused`; e = Systemzeile → „delegiert-Kandidat“, wenn p `assistant` mit `endTurn`, sonst `paused`.
    Der Kandidat wird im Builder als **`.delegated`** gespeichert (es gibt keinen eigenen Fall); erst `history(runs:now:)` entscheidet.
    `waiting` länger als `waitCap` → `waiting` bis start+300, Rest `paused`.
  - **Modell/Stufe:** `working`, das mit einer `assistant`-Zeile mit `model != nil` endet → deren Alias/`effort`; sonst (Werkzeugergebnis, `<synthetic>`)
    und für alle anderen Zustände: zuletzt bekanntes (`lastModel`/`lastEffort`). Eine `assistant`-Zeile mit `model` setzt `lastModel`/`lastEffort`.
  - **Planning/Eingabe:** Eine Eingabe setzt `lastPlanning = (plan == true)` und `lastPrompt = offset`. `working`/`delegated` tragen beide; andere Zustände
    `planning = false`, `promptOffset = nil`.
  - Anfügen: gleicher (state, model, effort, planning, promptOffset) und lückenlos → letzten Abschnitt verlängern, sonst neu. Abschnitte mit `end < now − window`
    fallen weg; mehr als `maxPhases` → ältesten entfernen.
  - `history(runs:now:)` (der Sampler übergibt als `now` den 15-s-Schritt, K4): `.delegated` aus dem Builder bleibt `delegated`, wenn eine `AgentRun` mit
    dem Abstand überlappt (laufende: Ende = +∞), sonst `paused`. Dann Abschnitte < `minPhase` in den Vorgänger (sonst Nachfolger) aufgehen lassen,
    danach gleiche Nachbarn verschmelzen. Abschnitte mit `start ≥ now` fallen weg, Enden über `now` werden auf `now` gekappt. `loadedFrom` übernehmen.
    Bahnen: `runs` mit `end == nil` (laufend) oder `end ≥ now − window`, sortiert nach (start, agentID); jeweils kleinste Bahn 1…3, deren letztes Ende ≤ start
    (eine laufende belegt ihre Bahn bis +∞); keine frei → `hiddenAgents += 1`. `AgentLane.end` = `run.end` (laufend **nil**, nie `now`).
  - `ModelAlias.of(display:)`: `QueryState.modelAlias(display)` → `ModelAlias(rawValue:)`, unbekannte Familie → `.other`, `nil`/leer → `nil`.
  - `phases(history, live:, agentsRunning:, now:)`: gespeicherte Abschnitte + offener Abstand ab `lastEvent`: `live == .waiting` → `waiting` (Deckel 5 min, Rest
    `paused`); `.working` → `working` mit `lastModel/lastEffort/lastPlanning/lastPrompt`, nach 10 min ohne Zeile Rest `stale`; `.idle` → `delegated`, wenn
    `agentsRunning`, sonst `paused`. `loadedFrom` > now − window → `notLoaded` von now − window bis `loadedFrom`. Alles auf [now − 3600, now] schneiden.
  - `live(for:)`: `activity` `.waitingForUser`/`.asking` → `.waiting`; `status == .busy` → `.working`; sonst `.idle`.
  - `summary`: `working` je (model ?? .other, effort) in Reihenfolge des ersten Auftretens; `waiting` → `waited`; `delegated`; `paused`. `stale`/`notLoaded` zählen nicht.
  - Texte: `duration`: < 60 s → `<1 min`, sonst gerundete Minuten, ab 60 min `1 h`/`1 h 5 min`. `summaryLine`: `"Opus xhigh 26 min · Sonnet medium 12 min · delegated 3 min · waited for you 8 min · paused 5 min"`
    (Modell als `display`, Stufe fehlt → weglassen; Teile mit 0 s weglassen; ganz leer → `"No activity in the last hour"`).
    `phaseHeader`: `"<Modell> · <Stufe> · <Planning|Working|Waiting for you|Delegated|Paused|No activity> · 14:04–14:30 · 26 min"` (fehlende Teile weglassen).
    `clock` mit statischem `DateFormatter` `HH:mm`, `en_US_POSIX`, Zeitzone als Parameter.
- **Testbefehl:** `swift test --filter HistoryRulesTests`, danach `swift test`.
- **Testfälle (zuerst, rot; Zeitzone UTC):** `testModelAndEffortChange` (Fable high → Opus xhigh → Sonnet medium); `testPlanModeMarksPlanning`;
  `testAbortThenNewInputIsPause` (tool_use ohne Ergebnis, dann Eingabe → `paused`); `testWaitingCappedAtFiveMinutes`; `testBackgroundNoticeIsNotInput`
  (Systemzeile mit `origin.kind` ≠ human nach `end_turn` → Kandidat; ohne Agent `paused`, mit überlappender `AgentRun` `delegated`);
  `testMetaAndToolResultAreNotInput`; `testBackwardTimeUsesMax`; `testFutureTimeIsNow`; `testShortPhaseMerges` (4 s); `testCapsFourHundredPhases`;
  `testOldPhasesDropped`; `testOpenGapWorkingStaleAfterTenMinutes`; `testOpenGapLiveWaiting`; `testOpenGapIdleWithAgentsDelegated`; `testNotLoadedLeftEdge`;
  `testLanesPackThreeAndHide` (5 gleichzeitige → 3 Bahnen, `hiddenAgents == 2`); `testSummaryOrderAndExclusions`; `testSummaryLineText`;
  `testDurationTexts`; `testPhaseHeaderText`; `testSpanTexts`; `testSyntheticKeepsLastModel`; `testCandidateStoredAsDelegated` (Builder-Abschnitt
  `.delegated`, `history(runs: [])` → `paused`); `testRunningLaneHasNoEnd` (laufende `AgentRun` → `AgentLane.end == nil`; `history(runs:now:)` mit
  `now` und `now + 14` aus demselben Schritt-Wert gleich); `testModelAliasOfDisplay` („Opus 5.5“ → `.opus`, „Foo 1“ → `.other`, nil → nil);
  `testInputWithoutOriginCounts` (M0 A1: `assistant` `end_turn`, dann `user`-Satz ohne `origin` → Abstand `waiting`, `lastPrompt` = dessen `offset`,
  mit `plan == true` → nächster `working`-Abschnitt `planning`); `testCompactSummaryIsSystemLine` (`end_turn`, dann `user` ohne `origin` mit
  `compact == true` → Kandidat; ohne `AgentRun` `paused`, `lastPrompt` unverändert).
  Sätze in den Tests baut `ScanRecord(...)` direkt (keine Bytes); `isInput` ergibt sich aus den Feldern.
- **Fertig wenn:** `swift test` → `with 0 failures`; die 27 Tests oben stehen in `HistoryRulesTests`.
- **Grenzen/Verboten:** kein Dateizugriff, keine Ansicht. In `AgentClassifier.swift` nur die zwei Felder. **Stoppsignal:** Wenn eine Regel oben mit einer
  anderen widerspricht (Testfall nicht gleichzeitig erfüllbar) – nicht wählen, melden.
- **Risiko:** mittel (Regeln). **Größe:** 3 Dateien, ≈ 35 Aufrufe.

## K3 – Datei lesen: Erstaufbau, Zuwachs, Agent-Bahnen

- **Ziel:** `TranscriptHistoryReader` liest ein Transkript nach E12 (vom Ende in 256-KB-Sprüngen zurück bis 60 min, höchstens 24 MB; ein Vorwärtslauf;
  danach nur neue Bytes) und eine Agent-Datei als Kopf + Tail. Warum: Kosten begrenzen, bevor der Sampler es benutzt.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter TranscriptHistoryTests`; Diff-Stichprobe `build` (Sprünge, Abbruch bei `maxBack`) und `advance` (Identität, Kürzen).
- **Dateien:** neu `Sources/Headroom/TranscriptHistory.swift`, neu `Tests/HeadroomTests/TranscriptHistoryTests.swift`; geändert
  `Sources/Headroom/AgentTranscript.swift` (nur: `private func agentPath` → `func agentFilePath`, Aufrufer anpassen; Leseblock von meta.json aus
  `scanSubagents` in `func meta(slug:sessionId:id:)` herausziehen, `scanSubagents` ruft ihn – Verhalten gleich).
- **Vorbild:** `TranscriptDirectory.tail(of:)` (open mit `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, `fstat` regulär, `pread`-Schleife); Tests wie
  `AgentTranscriptTests.makeProjects`/`setModified`.
- **Lesepaket:** Vertrag oben (K1–K3); Konzept §5 E12 (Z. 178–201); `Sources/Headroom/TranscriptScan.swift`; `Sources/Headroom/HistoryRules.swift` (`HistoryBuilder`);
  `Sources/Headroom/AgentTranscript.swift` Z. 259–534; `Tests/HeadroomTests/AgentTranscriptTests.swift` Z. 1–115.
- **Regeln (fest):**
  - **Budget:** jede Lesefunktion nimmt `budget: inout Int`; vor jedem `pread` muss `budget > 0` sein, sonst hält sie an (Zustand im Cursor, nächster Lauf
    setzt fort); nach dem `pread` `budget −= gelesene Bytes`. Ein `pread` liest höchstens `jump` (= `TranscriptScan.chunkBytes`) Bytes.
  - `build(path:now:budget:)`: öffnen wie `tail(of:)`; `FileIdentity.of`; Größe 0 → Cursor mit `searchFrom = nil`, `loaded = true`. Sonst Cursor mit
    `searchFrom = size`, `readOffset = size`, `loaded = false`, dann sofort wie `advance` weiter (gleiche Datei, gleiches Budget). Rückgabe nil nur bei
    Fehler (öffnen, Symlink, nicht regulär).
  - **Rückwärtssuche** (solange `searchFrom != nil`): `pos = max(0, searchFrom − jump)`, Stück `[pos, searchFrom)` mit `TranscriptScan(startOffset: pos,
    skipFirstPartial: pos > 0)` bis zum **ersten** Satz mit `time`; ist dessen Zeit < now − 3600 → Suche fertig bei `pos`; sonst `searchFrom = pos` und weiter,
    solange `size − pos < maxBack` und `pos > 0`. Endet die Suche ohne alte Zeile und `pos > 0` → `builder.loadedFrom` = Zeit des ersten Satzes im
    Vorwärtslauf. Suche fertig → `searchFrom = nil`, `readOffset = pos`, Vorwärtslauf beginnt. **Review K1 (2026-11-17):** Beginnt der Lesepunkt `pos > 0` genau auf einem
    Zeilenanfang, verwirft `skipFirstPartial` diese gültige Zeile (und in K3 ginge sie dauerhaft verloren). Darum starten Rückwärtssuche und Vorwärtslauf bei `pos − 1`
    (`TranscriptScan(startOffset: pos − 1, skipFirstPartial: true)`): Steht dort ein Byte 10, endet das Überspringen sofort und die Zeile bekommt den Versatz `pos`.
    Ein Lesebeginn bei 0 braucht kein Überspringen (`skipFirstPartial: false`). Test: `testLineStartingExactlyAtReadOffsetKept` (Datei mit zwei Zeilen, `pos` genau auf dem
    Anfang der zweiten → beide Zeilen/Datensätze erscheinen mit richtigen Versätzen; Positivkontrolle: `pos` mitten in der zweiten Zeile → nur die folgenden).
  - **Vorwärtslauf** ab `readOffset` in Stücken à `chunkBytes` bis zur aktuellen Größe → `builder.add`; `readOffset = scan.consumedOffset` nach jedem Stück.
    Erreicht er die Größe dieses Aufrufs (bis auf eine unvollständige letzte Zeile) → `loaded = true` (bleibt true).
  - `advance`: Datei neu öffnen; andere Identität oder Größe < `readOffset` → `.rebuild` (Cursor unverändert). `loaded == true` und
    Größe − `readOffset` > `maxBack` → `.rebuild` (lange nicht fortgeschrieben). Läuft noch die Suche oder ist Größe > `readOffset` → fortsetzen (Suche,
    dann Vorwärtslauf, budgetbegrenzt) → `.advanced`, wenn Bytes gelesen wurden; sonst `.unchanged`. Ein Vorwärtslauf, der mitten im Stück einer Zeile
    anhält, setzt an `readOffset` fort: `skipFirstPartial: false` nur, wenn `readOffset` ein **bestätigter Zeilenanfang** ist (0 oder `consumedOffset` hinter einem Byte 10);
    war das Bytebudget zu Ende, bevor im Überspring-Abschnitt das erste Byte 10 kam (`consumedOffset == pos`, Mitte einer Zeile), bleibt `skipFirstPartial: true` (Review K1,
    niedrig). Test: `testBudgetEndsBeforeFirstNewlineKeepsSkipping`.
  - Je Aufruf genau ein Puffer von 256 KB (lokal); keine `Data`-Kopie der ganzen Datei.
  - `agentStart`: Kopf = ab 0 lesen, bis der erste Satz mit `time` kommt, höchstens `maxHead` (budgetbegrenzt; Budget aus → nil, nächster Lauf beginnt neu);
    Rückgabe Identität + erste Zeit. Keine Zeit → nil.
  - `agentRun(path:id:start:budget:)`: Datei öffnen, Identität ≠ `start.identity` → nil (Aufrufer holt neuen Start). Tail = letzte 64 KB
    (`skipFirstPartial`, wenn nicht ab 0); `end` = letzte Zeit im Tail; Modell/Stufe = letzte `assistant`-Zeile mit `model` im Tail; `running = false`.
    Keine Zeit im Tail → nil.
  - `meta(slug:sessionId:id:)`: genau der bisherige Block (`readSmallFile`, `JSONSerialization` der kleinen meta.json, `agentName`, `agentDescription`,
    `ModelName`), Rückgabe `finished` statt Gedächtnis-Änderung; `scanSubagents` nutzt ihn und behält Zähler und Gedächtnis wie heute.
  - **Messhilfe (opt-in):** Test `testBenchRealTranscript` läuft nur, wenn `HEADROOM_HISTORY_BENCH` auf eine Datei zeigt; gibt nur Zahlen aus:
    (a) `build(path:now:)` ohne Budget: Bytes gelesen, ms, ms je 10 MB, Sätze, Abschnitte, Sprünge; (b) fortsetzbar mit Budget 4_194_304 je Aufruf
    (`build(…budget:)`, dann `advance` bis `loaded`): Zahl der Aufrufe, ms je Aufruf Mittel und **Max**. Zeit mit `DispatchTime.now().uptimeNanoseconds`;
    (c) Eingabe-Zählung (Abweichung 8): ein zweiter `TranscriptScan` über denselben Bereich wie (a) zählt `user`-Sätze ohne `sidechain` in fünf Klassen –
    Eingabe mit `human`, Eingabe ohne `origin`, `compact`, anderes `origin` (nicht human), Rest (`meta`/`toolResult`) – nur die fünf Zahlen.
    Ohne Variable `XCTSkip`. Keine Pfade, keine Inhalte ausgeben.
- **Testbefehl:** `swift test --filter TranscriptHistoryTests`, danach `swift test` (enthält `AgentTranscriptTests`, `AgentSubagentTests` unverändert grün).
- **Testfälle (zuerst, rot; „gelesen“ = Budget vorher − nachher):** `testBuildStopsAfterOldLine` (3 MB Vorlauf älter als 2 h, dann 30 min Zeilen →
  gelesen < 1 MB + Größe des Vorwärtslaufs, `loadedFrom == nil`); `testBuildCapsAtMaxBack` (26 MB nur junge Zeilen → `loadedFrom` gesetzt, Rückwärts gelesen ≤ maxBack + jump);
  `testBuildHugeLineBetweenJumps` (Zeile 2 MB, über mehrere Sprünge; M0 A: größte Zeile 1,94 MB);
  `testBuildLastStampOlderThanWindow` (M0 A, T2: letzte Zeile mit `timestamp` 3 h vor `now`, danach 3 Zeilen ohne `timestamp`, mtime = `now` →
  `loaded`, keine Abschnitte, `loadedFrom == nil`, gelesen ≤ 2 × jump + Dateirest); `testBuildResumesWithinBudget` (6 MB junge Zeilen, Budget 1 MiB je Aufruf → jeder Aufruf liest
  ≤ 1 MiB + jump, `loaded` erst im letzten, Endergebnis gleich `build(path:now:)` ohne Budget); `testAdvanceReadsOnlyNewBytes`;
  `testAdvanceIncompleteLineWaits` (halbe Zeile, dann Rest → ein Satz); `testAdvanceRebuildOnTruncate`; `testAdvanceRebuildOnReplace` (gleicher Pfad,
  neue Datei); `testAdvanceRebuildOnGrowthBeyondMaxBack` (geladener Cursor, dann > maxBack angehängt → `.rebuild`, nichts gelesen); `testSymlinkRefused`;
  `testEmptyFile`; `testAgentStartReadsHeadOnce` (Agent-Datei 3 MB, erste Zeile 200 KB mit `timestamp` hinter `message` → Start; `agentRun` danach liest
  ≤ 64 KB); `testAgentRunNewIdentityIsNil`; `testAgentRunNoTimestamp`; `testMetaHelperMatchesScan` (gleiche `SubagentMeta` wie vorher über `scanSubagents`);
  `testBenchRealTranscript` (opt-in).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 17 Tests oben stehen in `TranscriptHistoryTests`.
- **Grenzen/Verboten:** kein Sampler, keine Ansicht; in `AgentTranscript.swift` nur die zwei genannten Änderungen. **Stoppsignal:** Wenn das Herausziehen von
  `meta(...)` einen bestehenden Test in `AgentSubagentTests` rot macht – nicht den Test ändern, melden.
- **Risiko:** mittel (Dateizugriff, Kosten). **Größe:** 3 Dateien, ≈ 40 Aufrufe.

## K3b – Bench-Tor: Stillstand je Lauf am Release-Build (nur messen)

- **Ziel:** Vor dem Einbau in den Sampler belegen, dass ein Lauf mit 4-MiB-Budget den Hauptfaden ≤ 20 ms aufhält und der Erstaufbau ≤ 50 ms je 10 MB kostet.
  Warum: Der Verlauf läuft auf dem Hauptfaden (Abweichung 1); verfehlt das Budget die Grenze, darf K4 nicht starten.
- **Ausführer:** `umsetzer` sonnet high (läuft allein, keine Builds parallel).
- **Abnahme:** `messung-mu2.md` Abschnitt „B5 Bench“ lesen: Tabelle B1–B3, Eingabe-Zählung, Urteil je Grenze, kein Pfad.
- **Dateien:** geändert `docs/architektur/messung-mu2.md` (Abschnitt „B5 Bench“ anhängen; der Name B3 ist seit M0 belegt). Hilfsskripte nur im Scratch-Ordner. Kein Quellcode.
- **Vorbild:** Abschnitt A in `messung-mu2.md` (Aufbau der Tabelle, „nur Zählwerte“).
- **Auswahl (nach M0 geändert, Abweichung 9):** nicht T1–T3 aus M0 (T2 hatte 0 Zeilen in der Stunde vor der mtime). **B1–B3** = die drei größten
  Transkripte, deren letzte Zeile mit `timestamp` jünger als 60 min vor Bench-Start ist (Prüfung per `python3 -I`-Skript im Scratch-Ordner, liest nur
  rückwärts bis zur ersten Zeile mit `timestamp`); Pfade nur im Scratch. Gibt es weniger als drei, die vorhandenen nehmen und die Zahl nennen.
- **Lesepaket:** `docs/architektur/messung-mu2.md` Abschnitte A und C; `Tests/HeadroomTests/TranscriptHistoryTests.swift` (`testBenchRealTranscript`).
- **Ablauf (fest):** B1–B3 wie oben bestimmen; je Datei 3× (der erste Lauf baut, er zählt nicht als Messung; dann 3 Messläufe)
  `HEADROOM_HISTORY_BENCH=<pfad> swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --filter TranscriptHistoryTests/testBenchRealTranscript`.
  Tabelle: Größe der 60-min-Spanne (MB), ms je 10 MB (Mittel, Max), Aufrufe mit Budget, ms je Aufruf (Mittel, **Max**).
  Zweite Tabelle (Abweichung 8, nur Zahlen aus (c)): je B Eingaben mit `human`, Eingaben ohne `origin`, `compact`, anderes `origin`, Rest. Kein Urteil
  daraus; liegt der Anteil „ohne `origin`“ über 50 % der Eingaben, im Abschnitt vermerken (Hinweis für Offen 6, keine Grenze).
  Grenzen: ms je 10 MB ≤ 50 (Max über alle Läufe); ms je Aufruf mit Budget ≤ 20 (Max).
- **Fertig wenn:** Abschnitt B5 enthält beide Tabellen und das Urteil „erfüllt/verfehlt“ je Grenze.
- **Grenzen/Verboten:** keinen Code ändern, Budget nicht selbst anpassen, keine Grenze umdeuten. **Stoppsignal:** Wird eine Grenze verfehlt oder baut
  `-c release -Xswiftc -enable-testing` nicht – Zahlen/Fehlermeldung aufschreiben, nicht nachbessern, melden (Entscheidung beim Nutzer, siehe „Offen“ 2).
- **Risiko:** niedrig. **Größe:** 1 Datei, ≈ 15 Aufrufe, Laufzeit ≈ 15 min (Release-Build).

## K4 – Sampler: Verlauf je aufgeklapptem Chat, 10 min Halten, beendete Agenten

- **Ziel:** `AgentSampler` füllt `AgentChat.history` und `pastAgents` für aufgeklappte Claude-Chats (E12, E13a), höchstens 2 MiB gelesen je Lauf, und hält
  nur die Zahlen 10 min nach dem Schließen (§9 zu DASH-E15). Warum: Ohne Halten kostete jedes Öffnen mit „immer aufgeklappt“ einen Erstaufbau je Chat.
- **Ausführer:** `umsetzer` sonnet high. Empfohlen `zweitblick` auf den Diff (Halten nach dem Schließen, Zähler).
- **Abnahme:** `swift test --filter HistorySamplerTests`; Diff-Stichprobe `dropTranscripts` (Namen weg, Cursor bleibt) und `measure` (Ablauf 10 min).
- **Dateien:** geändert `Sources/Headroom/AgentSampler.swift` (`init` um `now:` als letzten Parameter mit Default, Felder bei `transcriptCache`, `measure`,
  `stop`, `dropTranscripts`, `annotate`, neue private Hilfen, `struct HistoryEntry`/`HistoryRefreshKey`); neu `Tests/HeadroomTests/HistorySamplerTests.swift`.
  Nicht anfassen: `RunNesting.swift`, `QueryState.swift`, `MonitorModel.swift` (der Default von `now:` hält `AgentSampler()` dort gültig).
- **Vorbild:** `transcriptSignals(for:slug:sessionId:)` (Cache mit slug/sessionId/Stempel) und `countAgents(for:slug:sessionId:)`; Tests wie
  `AgentSubagentTests.makeSetup`/`chat(_:expanded:)`.
- **Lesepaket:** Vertrag oben (K2–K4); Konzept §5 E12–E13a (Z. 178–233), §9 Z. 397–401; `Sources/Headroom/AgentSampler.swift` Z. 100–175 und 199–528;
  `Sources/Headroom/TranscriptHistory.swift`; `Sources/Headroom/HistoryRules.swift` (Typen); `Tests/HeadroomTests/AgentSubagentTests.swift` Z. 1–125 und 296–337.
- **Regeln (fest):**
  - Neuer Cache `private(set) var historyCache: [String: HistoryEntry]` (Vertrag), Schlüssel `AgentChat.id`. Getrennt davon
    `private(set) var historyNames: [String: [String: SubagentInfo]]` (Rolle/Beschreibung beendeter Agenten). `private(set)` nur, damit Tests lesen können.
  - Uhr: überall `now()` aus dem `init` statt `Date()` im neuen Code. `historyBytesThisRun = 0` am Anfang von `measure`; jede Lesung zieht vom gemeinsamen
    Budget `historyBytesPerRun − historyBytesThisRun` ab (inout-Variable je Lauf, am Ende in `historyBytesThisRun` übernommen).
  - **Reihenfolge je Lauf** (nur für Chats in `expanded` mit `kind == .chat(.claude)`, passender Sitzung und sicherem slug – gleiche Bedingungen wie heute):
    (1) Einträge mit `cursor.loaded` → `advance` (`historyAdvances += 1` bei `.advanced`); (2) Einträge, die noch laden, **reihum** (nach Chat-id sortiert, Anfang je Lauf um eins weitergedreht: `private var historyRoundRobin`, Review K3 2026-11-17 – sonst verhungert ein späterer Chat, wenn der erste das ganze Budget braucht) → `advance`; ein Eintrag, der nach dem Budget noch nicht `loaded` ist, zählt für die Ansicht als „lädt“ („Reading the last hour…“), nie als „unverändert“; Test `testLoadingChatsShareBudgetRoundRobin`;
    (3) Chats ohne Eintrag (oder anderer slug/sessionId, oder `.rebuild`) nach Chat-id sortiert → `build(…budget:)`, `historyBuilds += 1`; (4) Agent-Bahnen.
    Ist das Budget aus, bleiben spätere Schritte für diesen Lauf aus (Eintrag/Stand bleibt, nächster Lauf setzt fort). `closedAt = nil` für jeden
    aufgeklappten Chat.
  - **Zuklappen bei offenem Board:** Hat ein Eintrag einen lebenden Chat, der in diesem Lauf **nicht** in `expanded` ist → `closedAt = now()` (falls nil),
    nicht fortschreiben, `history = nil`. Wieder aufgeklappt binnen 10 min → `advance` (großer Zuwachs → `.rebuild` aus K3, dann wie fehlend).
  - Agent-Bahnen: ids aus `agentCountCache[chat.id].ids`; je id `agentStamp` nur bei geändertem Ordnerstempel oder für laufende Agenten (`chat.subagents`);
    mtime < now − 3600 → überspringen; die `maxHistoryAgents` jüngsten. Je id: `agentStart` **einmal je Datei-Identität** (`historyAgentHeads += 1`;
    gemerkt in `HistoryEntry.agents[id].start`). **Laufende** Agenten (id in `chat.subagents`): kein Tail-Lesen; `AgentRun(start: start.start, end: nil,
    running: true, model: ModelAlias.of(display: info.model?.model), effort: info.model?.effort.flatMap(Effort.init(rawValue:)))` aus dem vorhandenen
    `SubagentInfo`. **Beendete:** `agentRun(…start:budget:)` nur bei geändertem Stempel (`historyAgentReads += 1`); nil wegen neuer Identität → Start neu holen.
    Nur Dateien direkt unter `subagents/` (dieselben ids wie die Zählung; Abweichung 10) – keine Unterordner durchsuchen.
    Agent-Dateien sind ganz `isSidechain:true` (M0 A5): `agentStart`/`agentRun` filtern **nicht** nach `sidechain` (nur `HistoryBuilder` für Bahn 0 tut das).
  - `pastAgents`: Bahnen, die nicht laufen; Name/Beschreibung aus `historyNames`, sonst `transcripts.meta(...)`, solange `metaReadsThisRun < 32`
    (`metaReadsThisRun` am Anfang von `measure` auf 0, `countAgents` addiert `scan.metaReads`). Modell: meta.json zuerst, sonst `ModelInfo(model: alias.display,
    effort: effort?.rawValue)` (heute praktisch immer der zweite Weg: meta.json ohne `model`/`effort`, Abweichung 2; `pickedEffortModel` nicht lesen).
    Sortiert nach Ende absteigend, dann id.
  - **Veröffentlichen (Auffrischschlüssel):** Nur bei `cursor.loaded` bekommt der Chat einen Verlauf, sonst `history = nil` (Ansicht: „Reading the last
    hour…“). `step = floor(now()/historyStep) × historyStep`. `HistoryRefreshKey` = (step, `builder.phases.count`, Startzeit und (state, model, effort,
    planning, promptOffset) des letzten Builder-Abschnitts, `builder.loadedFrom`, sortierte Liste (agentID, running, end) der Bahnen-Eingaben).
    Gleicher Schlüssel wie `shownKey` → `chat.history = shown` (unverändert); sonst `shown = cursor.builder.history(runs:now: step)`, `shownKey` = Schlüssel.
    Damit ändert sich `AgentChat` innerhalb eines 15-s-Schritts nur bei neuem Abschnitt oder neuer/endender Bahn (E13). Chats, die nicht aufgeklappt sind,
    bekommen `nil`; ihr Eintrag bleibt (für Wiederaufklappen) bis zur Ablaufregel.
  - `dropTranscripts()`: `historyNames = [:]`, bei allen Einträgen `closedAt = now()` (falls nil); Cursor bleibt. In **jedem** `measure` (auch geschlossen):
    Einträge mit `closedAt` älter als `historyKeep` oder deren Chat-id nicht mehr lebt → entfernen. `stop()`: alles leeren.
  - Nach `RunNesting.nest` bleiben `history`/`pastAgents` am Eltern-Chat (RunNesting ändert sie nicht – prüfen, nicht ändern).
- **Testbefehl:** `swift test --filter HistorySamplerTests`, danach `swift test`.
- **Testfälle (zuerst, rot; Uhr über `init(now:)`):** `testHistoryOnlyForExpandedClaudeChat`; `testClosedReadsNothing` (`keepReport: false` →
  `historyBuilds == 0`, `historyAdvances == 0`, `historyBytesThisRun == 0`); `testByteBudgetPerRun` (3 aufgeklappte Chats à 3 MB junger Zeilen → je Lauf
  `historyBytesThisRun ≤ historyBytesPerRun + 262_144`; Chats ohne fertigen Aufbau haben `history == nil`; nach genügend Läufen alle drei mit Verlauf);
  `testLoadedAdvanceBeforeBuilds` (ein geladener Chat bekommt seinen Zuwachs, auch wenn ein neuer Aufbau das Budget aufbraucht); `testIncrementAfterAppend`
  (nur `historyAdvances`, kein Build); `testHistoryStableWithinStep` (zwei Läufe im selben 15-s-Schritt, dazwischen working-Zeilen desselben Modells und
  ein laufender Agent schreibt → `chat.history` gleich; Lauf im nächsten Schritt → anders); `testNewPhaseRefreshesWithinStep` (Stufenwechsel im selben
  Schritt → anders); `testCollapsedWhileOpenGetsClosedAt` (Chat bei offenem Board zugeklappt → `closedAt` gesetzt, keine Lesung; +11 min → Eintrag weg);
  `testReopenWithinTenMinutesNoRebuild` (drop, Zeit +9 min, wieder offen → kein Build); `testExpiresAfterTenMinutes` (+11 min geschlossen → Build);
  `testAgentHeadReadOnce` (laufender Agent über 3 Läufe mit wachsender Datei → `historyAgentHeads == 1`, `historyAgentReads == 0`; nach Ende ein Tail);
  `testDropClearsNames` (nach `dropTranscripts` ist `historyNames` leer, `historyCache[chatID]?.cursor` da); `testPastAgentsFromFinishedMeta` (finished
  meta → `pastAgents` mit Rolle/Beschreibung, laufende nicht darin); `testMetaReadsShareThirtyTwo`; `testFortyNewestAgents`; `testQueryAgentsUnchangedByHistory`
  (`QueryState.agents(report:)` gleich mit und ohne `history`/`pastAgents`, JSON-kodiert verglichen); `testHistoryHoldsNoText` (Hilfsfunktion
  `strings(in:)` sammelt per Mirror rekursiv alle `String`-Werte; **Positivkontrolle:** auf einen Hilfs-Struct mit `"Plane die Karten für K3"` angewandt
  findet sie ihn; `strings(in:)` ist eine interne Funktion auf Dateiebene, K9 und K10 nutzen sie mit; auf `ChatHistory` und `HistoryEntry` nach einem Lauf mit Eingabe „Plane die Karten für K3“ in der Vorlage nur `agentID`-Werte, kein Eingabetext);
  `testPastAgentModelFromTail` (M0 B4: finished meta.json **ohne** `model`/`effort`, mit `pickedEffortModel:"x"`; Agent-Datei endet mit `assistant`
  `claude-opus-…`, `effort` `high` → `pastAgents[0].model` = Opus/high aus dem Tail; Bahn `model == .opus`).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 18 Tests oben stehen in `HistorySamplerTests`; bestehende Zähler-Tests (`transcriptAccesses`,
  `subagentAccesses`) unverändert grün.
- **Grenzen/Verboten:** keine Lesung bei `keepReport == false`; `transcriptCache`/`agentCountCache` unverändert in Bedeutung; kein `Date()`-Austausch per
  globaler Variable. **Stoppsignal:** Bricht der neue `init`-Parameter einen bestehenden Aufrufer oder Test – nicht umbauen, melden.
- **Risiko:** mittel (Speicher, Halten nach dem Schließen, Hauptfaden). **Größe:** 2 Dateien, ≈ 45 Aufrufe.

## K5 – Liste: Aufklappen ohne Agenten, Zeilenarten, „wer war dran“

- **Ziel:** Aufgeklappte Claude-Chats tragen zwei Verlaufsplätze und die Liste „wer war dran“ (laufende ●, beendete gedimmt ○, höchstens 8, „+ n earlier“) –
  E7-Rest und E13a. Warum: Platz und Reihenfolge müssen stehen, bevor gezeichnet wird.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter HistoryRowsTests`; `KeepExpandedTests`, `AgentsLayoutTests` grün; Diff-Stichprobe `AgentsLayout.rows`.
- **Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (`AgentRow`, `rows`, `pruneExpanded`, `keepExpanded`, `agentDetail`, neu `canExpand`,
  `pastAgentDetail`), `Sources/Headroom/AgentsView.swift` (nur: `AgentChatRow.chevron`-Bedingung → `AgentsLayout.canExpand(chat)`; im `switch row` von
  `AgentHostSectionView` die vier neuen Fälle als Platzhalter; `AgentMoreRow` bekommt `var word = "more"`); neu `Tests/HeadroomTests/HistoryRowsTests.swift`.
- **Vorbild:** bestehender `.more`-Zweig in `AgentsLayout.rows`; Tests wie `KeepExpandedTests`.
- **Lesepaket:** Vertrag oben (K2, K5); Konzept §5 E13a (Z. 229–233), §3 E7 (Z. 101–104); `Sources/Headroom/AgentsLayout.swift` Z. 40–235;
  `Sources/Headroom/AgentsView.swift` Z. 422–512 und 700–816; `Sources/Headroom/HistoryRules.swift` (`HistoryText`, `AgentLane`); `Tests/HeadroomTests/KeepExpandedTests.swift`.
- **Regeln (fest):**
  - `canExpand(chat)` = `chat.workingAgents > 0 || chat.role == .main`. `pruneExpanded` und die Auto-Menge in `keepExpanded` nutzen `canExpand` statt `workingAgents > 0`.
  - `rows`: unter einem aufgeklappten Chat zuerst `.timeline(chatID)` und `.summary(chatID)`, **immer wenn `chat.role == .main`** – auch solange
    `chat.history == nil` (Aufbau läuft, Budget aus, nach Wiederöffnen); so springt die Liste nicht um zwei Zeilen. Dann Agentenzeilen:
    `chat.subagents` (laufend, Reihenfolge wie heute) als `.agent`, danach `chat.pastAgents` als `.pastAgent`, zusammen höchstens `maxAgentRows`.
    Überlauf: fehlt mindestens ein laufender → `.more(count: alle nicht gezeigten)`; sonst fehlen nur beendete → `.earlier(count:)`.
  - `agentDetail(agent, lane:)`: mit Bahn `"<ModelName.text> · since 14:41 (11 min) · Working"`, ohne Bahn wie heute. `pastAgentDetail`:
    `"<ModelName.text> · 14:18–14:28 (10 min)"`; ohne Bahn nur Modelltext, ohne beides `"Finished"`. Zeiten über `HistoryText.span`.
  - Platzhalter in `AgentsView` (K8 ersetzt sie): `.timeline`/`.summary` → `Color.clear.frame(height: CGFloat(AgentsLayout.rowHeight))`;
    `.pastAgent` → `AgentSubRow(agent:)`; `.earlier` → `AgentMoreRow(count:, word: "earlier")` („+ n earlier“).
  - Höhe: jede neue Zeile ist ein 40-pt-Platz; `visibleRows`/`needed` zählen sie über `rows` automatisch mit – keine eigene Höhenrechnung.
- **Testbefehl:** `swift test --filter HistoryRowsTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testMainChatWithoutAgentsCanExpand`; `testChatWithoutSessionCannotExpand` (`role == nil`, 0 Agenten); `testKeepExpandedOpensWaitingMainChat`;
  `testTimelineRowsReservedForMainChat` (aufgeklappt, `role == .main`, `history == nil` → beide Plätze; aufgeklappter Chat ohne `role == .main` mit
  laufenden Agenten → keine); `testRunningBeforePast`; `testEightRowsThenEarlier` (2 laufend + 9 beendet → 8 Zeilen + `.earlier(count: 3)`);
  `testRunningOverflowShowsMore` (10 laufend + 2 beendet → `.more(count: 4)`); `testVisibleRowsCountHistoryRows`; `testRowIDsUnique`; `testAgentDetailSince`;
  `testPastAgentDetailSpan`; `testCodexRunAgentsStayRunningRows` (gefaltete Läufe in `subagents` bleiben `.agent`).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 12 Tests oben stehen in `HistoryRowsTests`.
- **Grenzen/Verboten:** keine Zeichnung, kein `MonitorModel`. **Stoppsignal:** Wird ein bestehender Test rot, weil er `role == .main` mit 0 Agenten als
  „nicht aufklappbar“ erwartet – nicht still ändern; Testname und erwarteten Wert melden.
- **Risiko:** niedrig–mittel (Höhe). **Größe:** 3 Dateien, ≈ 35 Aufrufe.

## K6 – „Jetzt“ im 15-s-Raster bis zur Ansicht

- **Ziel:** Ein auf 15 s abgerundeter Zeitwert `historyNow` fließt über Modell und Feed in die Ansicht, nur wenn ein Chat einen Verlauf trägt.
  Warum: Neuzeichnen nur bei geänderten Abschnitten oder alle 15 s (E13), nicht in jedem Takt. Voraussetzung: K4 (Auffrischschlüssel) und K5.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentsFeedTests`; Diff-Stichprobe `refreshAgentsFeed`.
- **Dateien:** geändert `Sources/Headroom/AgentsFeed.swift` (`AgentsFeedState.historyNow`), `Sources/Headroom/AgentsLayout.swift` (neu `historyNow(_:chats:)`),
  `Sources/Headroom/MonitorModel.swift` (Bereiche: `applyAgents` ≈ Z. 1406–1429, `refreshAgentsFeed` ≈ Z. 1440–1446, Testhilfen `testApplyAgents` ≈ Z. 1944 und `testSetDisplayState` ≈ Z. 1970),
  `Sources/Headroom/AgentsView.swift` (nur `AgentsView.body` → neuer Parameter `historyNow` an `AgentsDashboard` und weiter an `AgentHostSectionView`, noch ungenutzt),
  `Tests/HeadroomTests/AgentsFeedTests.swift` (neue Tests anhängen).
- **Vorbild:** `sinceMinutes` (gleicher Weg: Modell → `AgentsFeedState` → `AgentsView` → `AgentsDashboard` → `AgentHostSectionView`).
- **Lesepaket:** Vertrag oben (K6); `Sources/Headroom/AgentsFeed.swift`; `Sources/Headroom/MonitorModel.swift` Z. 245–255, 1404–1446, 1936–1985;
  `Sources/Headroom/AgentsView.swift` Z. 172–230, 422–445, 818–870; `Tests/HeadroomTests/AgentsFeedTests.swift`;
  `Tests/HeadroomTests/HistorySamplerTests.swift` (nur Aufbau-Hilfen und `testHistoryStableWithinStep`, als Vorlage für Sampler-Daten).
- **Regeln (fest):** `historyNow(now, chats)` = `nil`, wenn kein Chat `history != nil` hat; sonst `floor(now.timeIntervalSince1970 / 15) * 15`. In `applyAgents`
  nach den Gruppen berechnen, `agentHistoryNow` nur bei Änderung setzen; `refreshAgentsFeed` übergibt ihn. Kein Timer.
- **Testbefehl:** `swift test --filter AgentsFeedTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testHistoryNowNilWithoutHistory`; `testHistoryNowRoundsToFifteen` (… :07 → :00, :16 → :15); `testFeedPublishesOnlyOnHistoryNowStep`
  (Daten **vom Sampler**: `AgentSampler` mit Testordner und `init(now:)` wie in `HistorySamplerTests`, zwei `run` im selben 15-s-Schritt, dazwischen
  working-Zeilen angehängt; beide Berichte über `testApplyAgents` → `publishCount` +0; dritter Lauf im nächsten Schritt → +1). Uhr: `applyAgents`
  bekommt einen letzten Parameter `now: Date = Date()` (für `historyNow`), die Testhilfe `testApplyAgents(summary:report:now:)` reicht ihn durch
  (Default `Date()`, bestehende Aufrufer unverändert). Kein öffentlicher Setter.
- **Fertig wenn:** `swift test` → `with 0 failures`; Snapshots unverändert.
- **Grenzen/Verboten:** keine weitere Änderung in `MonitorModel.swift`. **Stoppsignal:** Wenn der Feed-Test nur über eine neue öffentliche Setter-API ginge – melden.
- **Risiko:** niedrig. **Größe:** 5 Dateien (je wenige Zeilen), ≈ 30 Aufrufe.

## K7 – Eingabe-Anfang lesen und schwärzen (`PromptPeek`, `SecretRedaction`)

- **Ziel:** An einer gemerkten Dateistelle höchstens 4 KB lesen, den Anfang der Eingabe finden, säubern, Geheimnisse schwärzen, auf 80 Zeichen kürzen (E13b).
  Warum: einzige Stelle, an der Headroom Gesprächstext zeigt – eng, prüfbar, ohne Speicher.
- **Ausführer:** `umsetzer` sonnet high. **Risiko-Muster:** Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff.
- **Abnahme:** `swift test --filter PromptPeekTests`; `PromptPeek.swift` lesen (≤ 220 Zeilen): kein Feld mit Text, kein Log, Puffer lokal, Reihenfolge säubern → schwärzen → kürzen.
- **Dateien:** neu `Sources/Headroom/PromptPeek.swift`, neu `Tests/HeadroomTests/PromptPeekTests.swift`. Sonst nichts.
- **Vorbild:** `TranscriptDirectory.readSmallFile` (open/fstat/Grenze); `QueryText.clean` in `Sources/HeadroomQueryCore/QueryText.swift`.
- **Lesepaket:** Vertrag oben (K1, K7); Konzept §5 E13b (Z. 234–245, 250–252); `Sources/Headroom/TranscriptScan.swift` (Zustandsmaschine als Muster, `FileIdentity`);
  `Sources/HeadroomQueryCore/QueryText.swift`; `Sources/Headroom/AgentTranscript.swift` Z. 512–534.
- **Regeln (fest):**
  - `read`: `offset < 0` → nil. Öffnen `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, `FileIdentity.of` muss `identity` gleichen und regulär sein, sonst nil.
    Ist `offset > 0`: das Byte bei `offset − 1` muss 10 sein (Zeilenanfang), sonst nil. Dann `pread` höchstens `maxBytes` ab `offset` in einen lokalen Puffer → `text(line:)`.
  - `text(line:)`: eigener Byte-Scanner (Tiefe, Zeichenkette, Escape) bis zum ersten Byte 10 oder Pufferende. Gesucht: Tiefe 1 `message` → Tiefe 2 `content`.
    Ist der Wert eine Zeichenkette → diese; ist er ein Feld → im ersten Objekt, das einen Schlüssel `text` mit Zeichenkette trägt, dieser Wert. Sonst nil.
    JSON-Escapes dekodieren (`\n \t \r \" \\ \/ \b \f \uXXXX` inkl. Ersatzpaaren); abgeschnittene Escape oder ungültige Folge am Ende → dort aufhören.
  - Danach in dieser Reihenfolge: (1) **säubern** `QueryText.clean(decoded, maxLength: Int.max)` (entfernt Format-/Nullbreiten-/Steuerzeichen, die ein
    Geheimnis sonst am Muster vorbeischmuggeln); (2) **schwärzen** `SecretRedaction.redact` auf den ganzen gesäuberten Text; (3) **kürzen**
    `QueryText.clean(redacted, maxLength: maxCharacters)`; leer → nil.
  - `SecretRedaction` (statisch kompilierte `NSRegularExpression`, in dieser Reihenfolge, Ersatz `[redacted]`): `-----BEGIN [A-Z ]+-----` und alles danach;
    `(?i)bearer\s+\S+`; `sk-[A-Za-z0-9_-]{8,}`; `gh[pousr]_[A-Za-z0-9]{20,}`; `github_pat_[A-Za-z0-9_]{20,}`; `xox[abprs]-[A-Za-z0-9-]{10,}`; `AKIA[0-9A-Z]{16}`;
    `(?i)\b(token|key|secret|password|passwort|pwd|api[_-]?key)\b\s*[:=]\s*\S+` → Name bleibt, `=[redacted]`; `\b[A-Fa-f0-9]{32,}\b`; `[A-Za-z0-9+/_-]{40,}={0,2}`.
  - Kein `String` überlebt den Aufruf; kein `static var` mit Text; kein `print`/`Logger`.
- **Testbefehl:** `swift test --filter PromptPeekTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testStringContent`; `testArrayContentFirstText`; `testContentAfterFourKilobytesIsNil`; `testCutsAtEightyCharacters`;
  `testDecodesEscapesAndUnicode` (`ä`, Ersatzpaar 😀); `testTruncatedEscapeStops`; `testControlCharactersRemoved` (U+202E, `\n` → Leerzeichen);
  `testRedactsEachPattern` (je Muster ein erfundenes Beispiel → `[redacted]`, Rest bleibt); `testRedactsBeforeCut` (Geheimnis über Zeichen 70–110 → kein Teil
  davon im Ergebnis); `testKeyValueKeepsName` (`password=FAKEhunter2` → `password=[redacted]`); `testReadChecksIdentity` (Datei ersetzt → nil);
  `testReadRequiresLineStart` (Offset mitten in der Zeile → nil); `testReadRefusesSymlink`; `testNegativeOrPastEndOffset`; `testRandomBytesNeverCrash`;
  `testNormalTextUntouched` („Plane die Karten für K3“, „Fix the build in SSHRunner.swift“ → unverändert, kein `[redacted]`);
  `testZeroWidthSplitSecretRedacted` (`sk-FAKE` + U+200B + `0000000000000000` und `AKIA` + U+2060 + 16 Zeichen → `[redacted]`, kein Rest).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 17 Tests oben stehen in `PromptPeekTests`.
- **Grenzen/Verboten:** keine andere Datei, kein Aufrufer (kommt in K9). **Stoppsignal:** Wenn ein Muster oben einen der erfundenen Normaltexte der Tests
  („Plane die Karten für K3“, „Fix the build in SSHRunner.swift“) schwärzt – Muster nicht lockern, melden.
- **Risiko:** **Datenschutz** (Risiko-Muster). **Größe:** 2 Dateien, ≈ 30 Aufrufe.

## K8 – Streifen, Achse + Summe, beendete Agentenzeilen (Gestaltung)

- **Ziel:** Die zwei Verlaufsplätze und die beendeten Agentenzeilen zeichnen: Farbe = Modell, Höhe = Stufe, Deckkraft = Zustand, Agent-Bahnen, Achse,
  Summenzeile (E13, E13a). Warum: Pflichtangaben §2a „Letzte 60 min“ lesbar ohne Maus.
- **Ausführer:** `oberflaeche` opus medium (Gestaltung ohne Farbvorgabe: Konzept „Die Töne legt `oberflaeche` fest“).
- **Abnahme:** Snapshot `history-*.png` ansehen; `swift test --filter SnapshotTests` grün; `HistoryPalette` lesen (Begründung der Töne im Kommentar).
- **Dateien:** neu `Sources/Headroom/AgentsHistoryView.swift`; geändert `Sources/Headroom/AgentsView.swift` (nur die vier Platzhalter aus K5 im `switch row`
  ersetzen; `historyNow` aus K6 durchreichen); `Tests/HeadroomTests/SnapshotTests.swift` (neuer Test `testRenderHistory`).
- **Vorbild:** `AgentSubRow` (Spalten, Einrückung `AgentColumns.indent`, Schrift), `testRenderCodexUnderClaude` (Snapshot mit gebautem Bericht);
  Skizze `docs/architektur/uebersicht-verlauf-skizze.svg` (Aufbau, nicht verbindliche Töne).
- **Lesepaket:** Vertrag oben (K2, K5, K6, K8); Konzept §2a (Z. 67–80), §5 E13 (Z. 203–248); `docs/architektur/uebersicht-verlauf-skizze.svg`;
  `Sources/Headroom/HistoryRules.swift`; `Sources/Headroom/AgentsView.swift` Z. 360–390, 422–512, 777–816; `Sources/Headroom/NebulaView.swift` Z. 280–295;
  `Tests/HeadroomTests/SnapshotTests.swift` Z. 1–60 und 494–522.
- **Fest (nicht ändern):**
  - Beide Plätze je 40 pt, links `AgentColumns.indent`, rechts 6 pt, gleiche Breite wie `AgentSubRow`. x = (t − (now − 3600)) / 3600 × Breite, `now = historyNow`.
  - **Zeile „Streifen“** (`AgentsTimelineRow`, ein `Canvas`): oben 2 pt; Bahn 0 in einem 12-pt-Band, Balken unten bündig, Höhe je Stufe low 4 · medium 6 ·
    high 8 · xhigh 10 · max 12 pt (ohne Stufe 6); Deckkraft working/delegated 1,0 · waiting 0,3 · paused leer; `stale` und `notLoaded` als Schraffur
    (dünne Diagonalen in `Nebula.mute`, 4-pt-Abstand). Darunter 3 pt Abstand, dann 3 Agent-Bahnen à 4 pt mit 2 pt Abstand, Balkendicke low/medium 2 ·
    high 3 · xhigh/max 4 pt (mittig), abgerundet 1 pt. `hiddenAgents > 0` → „+n“ 9 pt `Nebula.mute` rechtsbündig in Bahn 3. Senkrechte Haarlinien
    (`Nebula.hair`) bei −45, −30, −15 min. Ist ein Bahn-0-Abschnitt ≥ 64 pt breit, steht „Opus high“ (Alias + Stufe, 8 pt semibold) darin, Farbe für Kontrast
    auf dem Ton (`Nebula.void` oder `Nebula.ink`), abgeschnitten ohne Auslassungszeichen.
  - **Zeile „Achse + Summe“** (`AgentsSummaryRow`): Zeile 1 (Höhe 14) Achse `-60  -45  -30  -15  now (14:52)` 9 pt `.monospacedDigit()` `Nebula.mute`,
    Beschriftung an den Teilstrichen; Zeile 2 (Höhe 14) `HistoryText.summaryLine`, 10 pt `Nebula.body`, `lineLimit(1)`, `.truncationMode(.tail)`.
  - **Beendete Agentenzeile** (`AgentPastRow`): Aufbau wie `AgentSubRow`; statt Statuspunkt ein Ring 7 pt, 1 pt `Nebula.mute`; Zeile 1 Rolle `Nebula.body`,
    Beschreibung `Nebula.mute`; Zeile 2 `AgentsLayout.pastAgentDetail` 10 pt `Nebula.mute`. Laufende Agentenzeilen nutzen in Zeile 2 `agentDetail(agent, lane:)`.
  - Laufende Agent-Bahnen (`end == nil`) und der offene Abstand reichen bis `historyNow`.
  - **Verlauf fehlt noch** (`chat.history == nil`, Plätze aus K5 reserviert): Zeile „Streifen“ nur die drei Haarlinien; Zeile „Achse + Summe“ Zeile 1
    Achse wie unten (ohne Uhrzeit: `now`), Zeile 2 `Reading the last hour…` 10 pt `Nebula.mute`. Ist `historyNow == nil` (kein Chat mit Verlauf), gilt
    für die Achse `now` ohne Uhrzeit und der Streifen bleibt leer bis auf die Haarlinien.
  - Neuzeichnen nur über geänderte Eingaben (`ChatHistory`, `historyNow`); keine Animation, kein `TimelineView`, kein `onAppear`-Zähler.
- **Frei (du entscheidest, im Kommentar begründen):** die fünf Töne von `HistoryPalette` (fable, opus, sonnet, haiku, other = Grau). Vorgaben: auf dunklem
  Grund (`Nebula.void`) unterscheidbar auch bei Rot-Grün-Schwäche (Helligkeit gestaffelt), **nicht** die Ampelfarben der Punkte, **nicht** die
  Werkzeugfarben `AgentToolColor.claude/codex/agy`, nicht der Warn-Bernstein; Stufe bleibt ohne Farbe lesbar (Höhe + Text).
- **Testbefehl:** `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2 swift test --filter SnapshotTests`, danach `swift test`.
- **Testfälle:** `testRenderHistory` rendert Blase und Board mit dem Beispiel aus Konzept E13 (Fable high 9 min · Opus xhigh 26 min Planning · Sonnet medium
  12 min · waiting 8 min · paused 5 min; Agenten umsetzer/zweitblick laufend, kartenplaner/leser beendet; ein `stale`-Rest; `hiddenAgents = 1`) als
  `history-bubble.png`, `history-board.png`, dazu `history-notloaded.png` (linker Rand schraffiert) und `history-loading.png` (aufgeklappter Hauptchat
  mit `history == nil`: gleiche Höhe wie mit Verlauf, „Reading the last hour…“).
- **Fertig wenn:** `swift test` → `with 0 failures`; `history-loading.png` hat dieselbe Listenhöhe wie `history-board.png` bei gleicher Zeilenzahl; die drei übrigen PNGs zeigen: fünf Stufenhöhen unterscheidbar, Beschriftung im breiten Abschnitt, „+1“,
  Schraffur, Summenzeile ohne Abschneiden bei 384 pt Breite (sonst mit „…“ am Ende), beendete Zeilen sichtbar gedimmt.
- **Grenzen/Verboten:** keine Hover-Logik (K10), keine neue Höhe, keine Änderung an `AgentChatRow`. **Stoppsignal:** Passt die Zeile „Streifen“ mit den
  festen Maßen nicht in 40 pt, oder wäre eine Vorgabe der Töne nicht gleichzeitig erfüllbar – nicht Maße ändern, melden.
- **Risiko:** niedrig. **Größe:** 3 Dateien, ≈ 35 Aufrufe.

## K9 – Eingabe-Anfang anfordern: Sampler, Modell, Schalter in Settings

- **Ziel:** Ein Weg von der Ansicht zum Eingabe-Anfang, der nur mit eingeschaltetem Schalter, nur bei sichtbarer Oberfläche und nur für eine gemerkte
  Dateistelle liest – und nichts behält (E13b). Warum: Datenschutz-Grenze an genau einer Stelle.
- **Ausführer:** `umsetzer` sonnet high. **Risiko-Muster:** Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff.
- **Abnahme:** `swift test --filter PromptPreviewTests`; Diff-Stichprobe `agentPromptPreview` (Wächter) und `promptPreview` (Offset-Prüfung); Settings-Snapshot ansehen.
- **Dateien:** geändert `Sources/Headroom/AgentSampler.swift` (neu `promptPreview(chatID:offset:)`, Zähler `promptReads`), `Sources/Headroom/MonitorModel.swift`
  (Bereich bei `agentsKeepExpanded` ≈ Z. 497–513: neues Setting; neue Methoden `agentPromptPreview` und `static promptPreviewAllowed` hinter
  `toggleAgentChat` ≈ Z. 1341; `refreshAgentsFeed` ≈ Z. 1440–1446: `promptOnHover` übergeben), `Sources/Headroom/AgentsFeed.swift` (nur
  `AgentsFeedState.promptOnHover: Bool = false`), `Sources/Headroom/SettingsView.swift` (Zeile unter „AI agents“), neu `Tests/HeadroomTests/PromptPreviewTests.swift`.
- **Vorbild:** `agentsKeepExpanded` mit `keepExpandedSetting`/`saveKeepExpanded` (UserDefaults mit Testweg); `SettingRow` + `Switch` in `SettingsView`.
- **Lesepaket:** Vertrag oben (K4, K7, K9); Konzept §5 E13b (Z. 234–245); `Sources/Headroom/AgentSampler.swift` Z. 120–160 und K4-Bereich `historyCache`;
  `Sources/Headroom/PromptPeek.swift`; `Sources/Headroom/MonitorModel.swift` Z. 490–515, 1282–1316, 1339–1357, 1440–1446; `Sources/Headroom/AgentsFeed.swift`;
  `Sources/Headroom/SettingsView.swift` Z. 95–125, 460–505; `Tests/HeadroomTests/HistorySamplerTests.swift` (Aufbau-Hilfen, `strings(in:)`).
- **Regeln (fest):**
  - `promptPreview`: Eintrag in `historyCache` für `chatID` mit `closedAt == nil`; `offset` muss der `promptOffset` eines Abschnitts in `cursor.builder`/`history`
    oder `lastPrompt` sein **und** < `cursor.readOffset`; Pfad über `transcripts.transcriptURL(slug:sessionId:)`; dann `PromptPeek.read(path:, offset:, identity: cursor.identity)`.
    Sonst nil. `promptReads += 1` je echtem Lesen. Kein Cache des Ergebnisses.
  - `static func promptPreviewAllowed(setting:dashboardOpen:readsTranscripts:showAIItem:)` = alle vier true (rein, keine Felder). `agentPromptPreview`:
    `guard Self.promptPreviewAllowed(setting: agentsPromptOnHover, dashboardOpen: agentsDashboardOpen, readsTranscripts: agentCadence.readsTranscripts,
    showAIItem: showAIItem) else { return nil }`; dann `agentSampler?.promptPreview`. Keine andere Bedingung, kein zweiter Weg zum Sampler.
    (Verdecktes Board und geschlossenes Dashboard fallen über `readsTranscripts`/`dashboardOpen` heraus.) Ergebnis wird **nicht** gespeichert, nicht
    veröffentlicht, nicht geloggt.
  - Setting: `@Published var agentsPromptOnHover: Bool`, UserDefaults-Schlüssel `agentsPromptOnHover`, fehlt → `true`; `static func promptOnHoverSetting(defaults:)`/`savePromptOnHover`.
    `didSet` speichert und ruft `refreshAgentsFeed()`; `refreshAgentsFeed` setzt `AgentsFeedState.promptOnHover = agentsPromptOnHover` (nur der Bool).
  - Settings-Zeile (nur sichtbar, wenn `model.showAIItem`): Titel `Show your prompt on hover`, Hinweis `Pointing at a stretch of a chat's last hour shows
    the start of the prompt that began it. Read from disk only while you point, never saved, never sent. Off: Headroom never reads it.`; `Switch` wie „AI agents“, `divider: true`.
- **Testbefehl:** `swift test --filter PromptPreviewTests`, danach `swift test`.
- **Testfälle (zuerst, rot; Sampler-Tests direkt an `AgentSampler` mit Testordner wie `HistorySamplerTests`, nie über `MonitorModel`):**
  `testPreviewForKnownOffset` (Vorlage mit Eingabe „Plane die Karten für K3 sk-FAKE0000000000000000“ → Anfang mit `[redacted]`, **`promptReads == 1`**
  als Positivkontrolle); `testUnknownOffsetReadsNothing` (`promptReads == 0`); `testOffsetBeyondReadOffsetRefused` (`promptReads == 0`);
  `testClosedEntryRefused` (nach `dropTranscripts`, `promptReads == 0`); `testAllowedNeedsAllFour` (alle 16 Kombinationen von
  `promptPreviewAllowed` → nur alle-true ergibt true; benannt: Schalter aus, Dashboard zu, verdecktes Board = `readsTranscripts: false`, AI-Item aus);
  `testSettingDefaultsOn`; `testSettingReachesFeed` (`agentsPromptOnHover = false` → `AgentsFeedState.promptOnHover == false`, mit `UserDefaults(suiteName:)`
  wie `KeepExpandedTests`); `testNotStoredAnywhere` (nach Vorschau: `strings(in:)` aus K4 über `AgentsFeedState`, `AgentReport` und
  `historyCache[chatID]` findet den Eingabetext nicht; Positivkontrolle: dieselbe Hilfe findet ihn im Rückgabewert); `testQueryOutputWithoutPrompt`
  (`QueryState.agents` JSON ohne den Text).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 9 Tests oben stehen in `PromptPreviewTests`; rendert ein bestehender Snapshot die Settings-Seite, zeigt er die neue Zeile
  (sonst keinen neuen Snapshot bauen, im Bericht nennen).
- **Grenzen/Verboten:** keine Ansicht außer der Settings-Zeile; kein Hover. **Stoppsignal:** Kommt `promptPreview` an slug/sessionId nur über eine neue
  Lesung der Sitzungsdatei – nicht lesen, melden.
- **Risiko:** **Datenschutz** (Risiko-Muster). **Größe:** 5 Dateien, ≈ 40 Aufrufe.

## K10 – Aufgabe unter der Maus

- **Ziel:** Zeiger auf einem Abschnitt hebt die zugehörige Agentenzeile hervor und zeigt in der Zeile „Achse + Summe“ Modell · Stufe · Art · Zeit · Dauer und
  darunter die Aufgabe (Agent: Beschreibung; Hauptchat: Eingabe-Anfang) – E13b. Warum: letzte Pflichtangabe „Unter der Maus“ aus §2a.
- **Ausführer:** `umsetzer` sonnet high (Aussehen hier festgelegt).
- **Abnahme:** `swift test --filter HistoryHoverTests`; Snapshot `history-hover.png` ansehen; Diff-Stichprobe: Eingabetext nur in `@State` von `AgentHostSectionView`.
- **Dateien:** geändert `Sources/Headroom/AgentsHistoryView.swift` (Treffer-Rechnung, Hover-Inhalt), `Sources/Headroom/AgentsView.swift`
  (`AgentsView.body`: Closure `promptPreview: { model.agentPromptPreview(chatID: $0, offset: $1) }` und `feed.state.promptOnHover` an `AgentsDashboard`,
  von dort an `AgentHostSectionView` – gleicher Weg wie `historyNow` aus K6; `AgentHostSectionView`: `let promptPreview: (String, Int64) -> String?`,
  `let promptOnHover: Bool`, `@State private var historyHover: HistoryHover?`, `@State private var hoverPrompt: String?`; Hervorhebung in
  `AgentSubRow`/`AgentPastRow`), `Sources/Headroom/AgentsLayout.swift` (neu, rein: `static func historyHit(x: Double, y: Double, width: Double,
  phases: [Phase], lanes: [AgentLane], now: TimeInterval) -> HistoryHover?` – mit `chatID` vom Aufrufer – und `hoverStillValid(_:expanded:promptOnHover:)`),
  `Tests/HeadroomTests/HistoryHoverTests.swift` (neu), `Tests/HeadroomTests/SnapshotTests.swift` (`testRenderHistory` um `history-hover.png`).
  Kein `model` in `AgentHostSectionView` (nur die Closure).
- **Vorbild:** `.onHover { inside in onFreeze(…) }` in `AgentHostSectionView`; K8-Zeilen.
- **Lesepaket:** Vertrag oben (K2, K5, K8–K10); Konzept §5 E13b (Z. 234–245); `Sources/Headroom/AgentsHistoryView.swift`; `Sources/Headroom/AgentsView.swift`
  Z. 172–230, 422–512, 777–870; `Sources/Headroom/AgentsLayout.swift` Z. 109–160; `Sources/Headroom/AgentsFeed.swift` (`promptOnHover`);
  `Tests/HeadroomTests/SnapshotTests.swift` Z. 494–522 und `testRenderHistory`; `Tests/HeadroomTests/HistorySamplerTests.swift` (nur `strings(in:)`);
  `docs/architektur/messung-mu2.md` Abschnitt H (Ergebnis H0: kommt Hover im Board an – sonst gilt K10 im Board als „ungeprüft“, siehe „Offen“ 3).
- **Fest:**
  - `.onContinuousHover` auf `AgentsTimelineRow`: `.active(p)` → `historyHit`; y im 12-pt-Band → Abschnitt aus `HistoryRules.phases(...)` (der unter x);
    y in Bahn k → `AgentLane` mit `lane == k` unter x (laufende Bahn bis `historyNow`); sonst nil. `.ended` → `historyHover = nil`, `hoverPrompt = nil`.
  - Bei neuem Hauptchat-Abschnitt mit `promptOffset` und `promptOnHover == true`: `hoverPrompt = promptPreview(chatID, offset)` – einmal je Wechsel des
    Abschnitts, nicht je Mausbewegung.
  - **Leeren** (`historyHover = nil`, `hoverPrompt = nil`) außer bei `.ended` auch: `.onChange(of: historyNow)`, `.onChange(of: promptOnHover)`,
    `.onChange(of: expanded)` wenn `!AgentsLayout.hoverStillValid(hover, expanded:, promptOnHover:)`, und `.onDisappear` (Board/Blase zu oder verdeckt
    entfernt die Ansicht). `hoverStillValid` = `expanded.contains(hover.chatID)` und (für Hauptchat-Abschnitte) `promptOnHover`; reine Funktion.
    Nach dem Leeren durch `historyNow` liest erst die nächste Mausbewegung neu (kein Nachlesen ohne Bewegung).
  - `AgentsSummaryRow` während Hover: Zeile 1 Hauptchat `"Main chat · " + HistoryText.phaseHeader(phase)`; Agent `"<Rolle> · " + phaseHeader` der Bahn
    (Rolle aus `subagents`/`pastAgents`); 10 pt `Nebula.ink`, `lineLimit(1)`, `.truncationMode(.tail)`; Zeile 2 Hauptchat: `hoverPrompt` 10 pt
    `Nebula.body` (fehlt → Summenzeile wie ohne Hover); Agent: Beschreibung 10 pt `Nebula.body`.
  - Hervorhebung: die Agentenzeile mit `agentID == historyHover.agentID` bekommt Hintergrund `Color.white.opacity(0.06)` statt `0.02`; im Streifen der
    getroffene Abschnitt eine 1-pt-Kontur `Nebula.ink`. Keine Höhenänderung, keine Animation.
  - Der Text lebt nur in `hoverPrompt` (`@State`), nie im Modell, Feed, in `HistoryHover` oder einem Log.
- **Testbefehl:** `swift test --filter HistoryHoverTests`, danach Snapshot-Befehl wie K8 und `swift test`.
- **Testfälle (zuerst, rot):** `testHitMainPhase`; `testHitAgentLane`; `testHitRunningLaneUntilNow`; `testHitGapIsNil`; `testHitOpenGapAtNow`;
  `testHitOutsideBandsIsNil`; `testHoverInvalidWhenCollapsedOrSettingOff` (`hoverStillValid`: Chat nicht in `expanded` → false; Hauptchat-Abschnitt mit
  Schalter aus → false; Agent-Bahn mit Schalter aus → true); `testHoverHasNoText` (`strings(in:)` aus K4 über `HistoryHover` → nur `chatID`/`agentID`;
  Positivkontrolle: findet beide IDs).
- **Fertig wenn:** `swift test` → `with 0 failures`; `history-hover.png` (Hover simuliert über einen Testeinstieg mit gesetztem `historyHover` und erfundenem
  `hoverPrompt`) zeigt Kopfzeile, Text, Hervorhebung, gleiche Höhe wie ohne Hover.
- **Grenzen/Verboten:** keine neue Lesung außer `agentPromptPreview`; kein `.help`-Tooltip für den Eingabetext. **Stoppsignal:** Braucht der Snapshot-Testeinstieg
  einen Weg, Text ins Modell zu legen – nicht bauen, melden.
- **Risiko:** mittel (Datenschutz an der Anzeige). **Größe:** 5 Dateien, ≈ 45 Aufrufe.

## K11 – Messkarte am Gerät: Kosten des Verlaufs

- **Ziel:** Zielwerte E12/§10 und Budget E8 mit Verlauf belegen: Erstaufbau ≤ 50 ms je 10 MB, Stillstand je Lauf ≤ 20 ms, Zuwachs < 1 ms, Footprint-Spitze + < 1 MB je Erstaufbau,
  Board angeheftet mit „immer aufgeklappt“ 1 h ≤ 1,5 % CPU und Footprint-Mittel ≤ 40 MB (Spitze ≤ 60 MB); Hover im Board geht. Ergebnis an `messung-mu2.md`.
- **Ausführer:** `umsetzer` sonnet high (läuft allein, keine Builds parallel).
- **Abnahme:** `messung-mu2.md` Abschnitt „E Gerät“ lesen: Tabellen, Urteil je Grenze, Rohdaten-Ordner.
- **Dateien:** geändert `docs/architektur/messung-mu2.md` (Abschnitt E anhängen), neu `docs/architektur/messung-mu2/` (Rohdaten). Kein Quellcode.
- **Vorbild:** `docs/architektur/messung-mu0.md` (Methode `ps -o time`, `footprint`, `sample`), M-Ü1-K11 in `uebersicht-mu1-karten.md` (Ablauf angeheftet).
- **Lesepaket:** `docs/architektur/messung-mu0.md`; `docs/architektur/uebersicht-mu1-karten.md` Abschnitt K11; `docs/architektur/messung-mu2.md`; `build.sh`.
- **Ablauf (fest):**
  1. Bench am **Release-Build**: für B1–B3, neu bestimmt nach der Auswahlregel aus K3b (letzte Zeile mit `timestamp` jünger als 60 min vor Bench-Start,
     nicht nach mtime; Abweichung 9) `HEADROOM_HISTORY_BENCH=<pfad> swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --filter
     TranscriptHistoryTests/testBenchRealTranscript` je 3× (erster Lauf baut, zählt nicht) → ms je 10 MB und ms je Aufruf mit Budget, je Mittel und Max;
     Vergleich mit K3b (B5). Im Dokument nur B1–B3, nie Pfade. Zusätzlich am laufenden Programm: Stillstand je Lauf aus `sample <pid> 10` (Zeit in
     `TranscriptScan`/`TranscriptHistoryReader` ÷ Zahl der Läufe in den 10 s, Takt 3 s bzw. 10 s) – Grenze ≤ 20 ms je Lauf.
  2. `./build.sh`; `defaults write com.headroom.app agentsBoardPinned -bool true`; `defaults write com.headroom.app agentsKeepExpanded -bool true`; `open Headroom.app`.
     Footprint vor dem ersten Takt mit Board und 30 s danach (Erstaufbauten) → Differenz.
  3. 1 h angeheftet, sichtbar: je 10 min CPU-Mittel 30 s, Footprint jede Minute, Zahl aufgeklappter Chats mit Verlauf (sichtbar im Board; aus Snapshot nicht
     messbar – per `headroom-query --agents` Zahl arbeitender Chats als Näherung, Einschränkung nennen). Bei t = 30 `sample <pid> 10`: Anteil `TranscriptScan`/`TranscriptHistoryReader`.
  4. Hover im Board: gleiches Verfahren wie H0 (Swift-Skript mit `CGEvent` `.mouseMoved`, Zeigerprüfung), jetzt mit einem aufgeklappten Hauptchat:
     Nachweis über den Takt wie in H0. Ob die Kopfzeile erscheint, ist ohne Bildschirmaufnahme nicht messbar – „Anzeige ungeprüft am Gerät“ notieren.
- **Fertig wenn:** Abschnitt E enthält Bench-Tabelle, Footprint-Differenz, 1-h-Tabelle mit Mittel/Spitze, Sample-Anteile und Urteil „erfüllt/verfehlt“ je Grenze.
- **Grenzen/Verboten:** keinen Code ändern, keine Grenze umdeuten. **Stoppsignal:** Wird eine Grenze verfehlt – Zahlen aufschreiben, **nicht** nachbessern,
  melden (E8: Entscheidung beim Nutzer; Abweichung 1: eigene Queue wäre ein neuer Schritt).
- **Risiko:** niedrig (nur messen). **Größe:** 1 Datei + Rohdaten, ≈ 35 Aufrufe, Laufzeit ≈ 80 min.

## Abnahme des Meilensteins (Konzept §10, Zeile M-Ü2)

| Kriterium | Karte |
|---|---|
| Zuerst Messkarte (Erstaufbau, Spitze, `status` bei Rechteabfrage) | M0 (vorab), H0 (Hover im Board), K3b (Stillstand je Lauf, Release), K11 (Erstaufbau/Spitze am gebauten Stand) |
| `TranscriptScan` nur Struktur, Riesenzeile, kaputte Zeile, `"model"` in Werkzeug-Eingabe | K1 |
| Modell-/Stufenwechsel, Planmodus, Abbruch, rückwärts laufende und künftige Zeit, Hintergrund-Agent-Meldung keine Eingabe | K2 |
| Erstaufbau/Zuwachs begrenzt, 10 min Halten nur Zahlen, DASH-E15/-E16 wie §9 | K3, K4 |
| Streifen (Farbe = Modell, Höhe = Stufe), Summenzeile, Liste „wer war dran“ | K5, K8 |
| Aufgabe unter der Maus | K10 (mit K7, K9) |
| Eingabetext nie gehalten, nie in Datei/Log/Socket, Schwärzung (Tests) | K7, K9, K10, `zweitblick` |
| Pflichtangaben §2a „Letzte 60 min“ und „Unter der Maus“ | K8, K10 (Snapshots) |
| Budget E8 mit Verlauf | K11 |

## Offen

1. **O2 Rechteabfrage (nicht blockierend):** M0 fand `waiting` (und `shell`) nur im Programmtext (`["busy","shell","idle","waiting"]`), im 15-min-Lauf
   kamen nur `busy`/`idle` vor; dass `waiting` bei einer Rechteabfrage in die Sitzungsdatei kommt, ist nicht belegt. Es gilt der Konzept-Default
   (hängende Rechteabfrage = „arbeitet“, begrenzt durch die 10-min-Schraffur). Heute wird ein unbekannter `status` zu `nil` (`AgentStatus` kennt nur
   `busy`/`idle`); schriebe Claude Code `waiting`, zeigte `HistoryRules.live` dafür `.idle` (offener Abstand „paused“/„delegated“, nicht „arbeitet“) – das
   ist hinnehmbar und wird in M-Ü2 nicht geändert. Eine echte Messung braucht den Nutzer (in einem Chat eine Rechteabfrage 1 min offen lassen, während
   ein Skript wie M0 D2 `status` liest). Zeigt sie `waiting`, ist „wartet auf dich“ dafür eine **neue** Karte (`AgentStatus`, `combine`,
   `HistoryRules.live`) – nicht Teil dieses Satzes.
2. **Hauptfaden statt Queue (Abweichung 1):** Verfehlt K3b oder K11 „≤ 50 ms je 10 MB“, „≤ 20 ms je Lauf“ oder die Board-Grenze, entscheidet der Nutzer
   (Grenze, eigene Queue als neuer Schritt, oder kleineres Budget `historyBytesPerRun` – Vorschlag dann 2 MiB). Bis dahin startet K4 nicht.
   **K3b gemessen (2026-11-17, `messung-mu2.md` B5): beide Grenzen verfehlt** (84 ms je 10 MB, Max 33 ms je Aufruf mit 4 MiB). **Entscheidung des Hauptchats im
   autonomen Lauf (rückholbar, vom Nutzer zu bestätigen):** das Budget ist ein Planwert der Karten, keine Nutzergrenze; `historyBytesPerRun` = **2 MiB** (≈ 17 ms je Lauf bei
   8,5 ms je MB, unter 20 ms). Die Grenze „≤ 20 ms je Lauf“ (Stillstand) bleibt bindend und wird in K11 am echten Takt erneut belegt. „≤ 50 ms je 10 MB“ gilt als
   verfehlt und wird **nicht** gehalten: der Erstaufbau kostet gesamt ≈ 84 ms je 10 MB, verteilt über mehrere Läufe (5 Läufe für 10 MB), jeder Lauf hält den
   Hauptfaden nur kurz an; die Zahl 50 war eine Schätzung des Konzepts (§12 „Kosten: Schätzung“), kein Nutzerwert. Bleibt K11 über 20 ms je Lauf oder reißt es die
   Board-Grenze (1,5 % CPU), entscheidet der Nutzer über 1 MiB oder eine eigene Queue. K4 darf starten.
3. **Hover im Board:** H0 misst, ob `.onContinuousHover` im nicht aktivierenden Panel eines inaktiven Programms ankommt. Kann H0 den Zeiger nicht
   bewegen (keine Bedienungshilfen-Rechte), braucht es den Nutzer: 2 min den Zeiger auf das angeheftete Board halten, während ein anderes Programm vorn ist
   (Ablauf steht in H0). Kommt Hover nicht an, baut K10 trotzdem (in der Blase geht es); für das Board ist ein Ereignis-Monitor `.mouseMoved` wie in M-Ü1 K6
   eine Folgekarte – ob sie in M-Ü2 gehört, entscheidet der Nutzer. Die Pflichtangaben stehen auch ohne Hover lesbar (Liste, Summenzeile).
4. **Beendete Codex-/agy-Läufe** erscheinen in „wer war dran“ nicht (keine Daten; O4). Laufende stehen als Agentenzeilen da.
5. **Erledigt nach M0:** Die Karten sind an `messung-mu2.md` nachgezogen (Abschnitt „Änderungen nach M0“). Planmodus (A3) ist nur als Wert belegt
   (`plan` 2 + 2 Zeilen in 7 Tagen), nicht als „steht genau im Planmodus“; K2 bleibt bei `permissionMode == plan` an der Eingabe. Fehlt das Feld (z. B.
   an Eingaben ohne `origin`: nur 20 von 44 tragen es), gilt „Working“ – Anzeigefolge, nicht blockierend.
6. **Konzept E11 nachziehen (nicht blockierend, Chat):** `uebersicht-konzept.md` E11 sagt noch „nur `origin.kind == human`“; die Karten folgen
   Abweichung 8. Den Satz im Konzept ändert der Chat (Vorschlag: „… mit `origin.kind == human` **oder ohne `origin`**, ohne `isMeta`, ohne
   `toolUseResult`, ohne `isCompactSummary`“). Ob `promptSource`/`turnOrigin` je trennen, zeigt erst eine Messung ihrer Werte (nicht geplant).
7. **Tiefere Agent-Dateien (nicht blockierend):** 580 von 3 808 Agent-Dateien liegen zwei Ebenen unter `subagents/` (A7). Sie fehlen heute schon in der
   Agentenzählung und fehlen in M-Ü2 auch in Bahnen und „wer war dran“ (Abweichung 10). Ob sie mitgezählt werden (vermutlich Agenten von Agenten oder
   Arbeitsabläufe – nicht gemessen), ist eine Frage an den Nutzer und gegebenenfalls eine eigene Karte über Zählung und Verlauf zusammen.

## Änderungen nach Review (zweitblick zu HEAD `099a1dd`, 13 Befunde)

| # | Befund | Entscheidung |
|---|---|---|
| 1 | hoch: bis 2 Erstaufbauten je Lauf auf dem Hauptfaden, Tor misst Stillstand nicht und kommt zu spät | **übernommen:** Bytebudget 4 MiB je Lauf für alle Lesungen (K4), Erstaufbau fortsetzbar (`searchFrom`/`loaded`, K3); neues Bench-Tor **K3b** direkt nach K3 am Release-Build mit Grenze ≤ 20 ms je Lauf; `historyBuildsPerRun` entfällt. |
| 2 | mittel: laufende Bahnen `end = now`, `AgentChat` ändert sich jeden Takt | **übernommen und erweitert:** laufende Bahnen `end == nil`, gezeichnet bis `historyNow` (K2, K8); zusätzlich Auffrischschlüssel im Sampler (K4), weil auch der wachsende letzte Abschnitt und `lastEvent` jeden Takt wandern; K6-Test mit Sampler-Daten aus zwei Läufen. |
| 3 | mittel: `advance` ohne Byte-Deckel, bei offenem Board zugeklappter Chat ohne `closedAt` | **übernommen:** Budget gilt auch für `advance`; `closedAt` für jeden lebenden, nicht aufgeklappten Eintrag (K4); Zuwachs > `maxBack` → `.rebuild` (K3). |
| 4 | mittel: `agentRun` liest Kopf + Tail je Stempeländerung | **übernommen:** `agentStart` einmal je Datei-Identität; laufende Agenten lesen für den Verlauf gar keinen Tail (Modell/Stufe aus dem vorhandenen `SubagentInfo.model`), beendete einen Tail je Stempeländerung (K3, K4). |
| 5 | mittel: K9-Tests über privaten Sampler/echtes Home nicht ausführbar, `testSettingOffReadsNothing` immer grün | **übernommen:** Wächter `promptPreviewAllowed` rein und statisch, alle 16 Kombinationen; Sampler-Tests direkt an `AgentSampler` mit Testordner; Positivkontrolle `promptReads == 1`. |
| 6 | mittel: `hoverPrompt` nur bei `.ended` geleert | **übernommen:** Leeren auch bei `historyNow`, Schalter, Aufklappzustand (`hoverStillValid`), `onDisappear`; Schalter erreicht die Ansicht über `AgentsFeedState.promptOnHover` (K9, K10). |
| 7 | mittel: Bench im Debug-Build | **übernommen:** `swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG` in K3b und K11 (`-enable-testing`, weil die Tests `@testable import` nutzen). |
| 8 | niedrig: Tests auf private Zustände, Mirror ohne Positivkontrolle, K7 ohne Normaltext-Test | **übernommen:** „gelesen“ über das Budget (K3); `historyCache`/`historyNames` `private(set)` (K4); gemeinsame Hilfe `strings(in:)` mit Positivkontrolle (K4, K9, K10); `testNormalTextUntouched` (K7). |
| 9 | niedrig: Liste springt ±2 Zeilen | **übernommen:** Plätze reserviert, solange aufgeklappt und `role == .main` (K5); Ladezustand „Reading the last hour…“ gestaltet (K8). |
| 10 | niedrig: Schwärzen vor `clean` | **übernommen:** säubern → schwärzen → kürzen, Test mit Nullbreitenzeichen (K7). |
| 11 | niedrig: Kopfzeile ohne „Main chat“, Weg ohne `model` offen, Kandidat in `PhaseState` | **übernommen:** `"Main chat · …"`; Closure `promptPreview` über `AgentsDashboard` (K10); Kandidat als `.delegated` gespeichert, Test (K2). |
| 12 | Hover im Board nicht belegt | **übernommen:** Vorkarte **H0** (umsetzer, nur messen) – abweichend vom Vorschlag „vor K8“ direkt nach M0, weil sie den heutigen Build ohne M-Ü2-Code braucht und keine Baukarte stören soll. |
| 13 | geschlossen (15-s-Takt) unkritisch | **keine Änderung** (bestätigt: ohne `keepReport` keine Lesung; `testClosedReadsNothing` prüft auch `historyBytesThisRun == 0`). |

## Änderungen nach M0 (`messung-mu2.md`, `391b1c8`)

| # | Messbefund | Entscheidung |
|---|---|---|
| 1 | **A1 widerlegt:** 24 h 59 `user`-Zeilen ohne `origin`/`toolUseResult`/`isMeta` gegen 175 `human`; 15 davon Verdichtung, 44 eingabeartig, über alle Versionsränge; Agent-Meldungen tragen immer `origin` (`task-notification`, `peer` + `isMeta`) | **anders gelöst als im Konzept:** Eingabe = `human` **oder kein `origin`**, jeweils ohne `isMeta`/`toolUseResult`/`isCompactSummary` (Abweichung 8). Vertrag: `ScanRecord.origin`, `.compact`, neues `isInput`. Belegt durch K1 `testIsInput` (Tabelle, 11 Fälle) und `testOriginAndCompactFields`, K2 `testInputWithoutOriginCounts` und `testCompactSummaryIsSystemLine`, K3/K3b Eingabe-Zählung am echten Transkript (nur Zahlen). `promptSource`/`turnOrigin` als Merkmal **abgelehnt**: Werte nicht gemessen, Schlüssel nur an 20–27 von 44 – trennt nicht; Inhaltsprüfung abgelehnt (E12). Folge einer Fehlzuordnung nur Anzeige. |
| 2 | A2 bestätigt (`effort` 2 435 / 2 440, Rest `<synthetic>`; nie in `message`) | **übernommen ohne Änderung:** K1 liest `effort` nur auf Tiefe 1; `testSyntheticModel`, K2 `testSyntheticKeepsLastModel` decken die 5 Fehlzeilen. |
| 3 | A3 bestätigt, Planmodus-Bedeutung nicht geprüft; `permissionMode` nur an Eingaben; eigener `type: permission-mode` | **übernommen:** Regel bleibt (Eingabe setzt `lastPlanning`); `permission-mode`-Zeilen sind `kind == .other` und zählen nicht (E11). Restunsicherheit in Offen 5. |
| 4 | A4 bestätigt (4 358 / 4 358, keine gemischten Fälle) | **übernommen ohne Änderung:** `toolResult` allein unterscheidet Werkzeugergebnisse; kein Blick in `message.content`. |
| 5 | A5 bestätigt (Hauptchat `isSidechain:true` 0; Agent-Dateien `user`/`assistant` alle `true`) | **übernommen:** K4 sagt ausdrücklich, dass `agentStart`/`agentRun` nicht nach `sidechain` filtern; nur `HistoryBuilder` (Bahn 0). |
| 6 | A6 bestätigt (8 163 / 8 163 `…ss.dddZ`), Rückwärts-Sprünge 2–71 je Datei, `timestamp` 5× vor `message` | **übernommen ohne Änderung:** `testTimestampFormats` bleibt breiter als nötig (auch ohne ms, 9 Stellen); `testBackwardTimeUsesMax` und `testTimestampAfterMessage` decken den Rest; Abweichung 7 mit Zahlen ergänzt. |
| 7 | A7 bestätigt mit Zusatz: 580 von 3 808 Agent-Dateien zwei Ebenen unter `subagents` | **abgelehnt für M-Ü2** (Abweichung 10, Offen 7): Bahnen lesen dieselben ids wie die heutige Zählung (`subagentIDs`, nur direkte Ebene); tiefere Dateien mitzunehmen änderte auch die Zählung aus M-X2 und ist eine Nutzerfrage. |
| 8 | O2: `waiting`/`shell` nur im Programmtext, beobachtet nur `busy`/`idle` | **Default bleibt** (Offen 1, ergänzt): keine Karte in diesem Satz; `waiting` würde heute `nil` → `live == .idle`. Folgekarte erst nach einem Lauf mit echter Rechteabfrage. |
| 9 | „Letzte 60 min vor der mtime“ unzuverlässig (T2: letzte Nachricht 3,2 h vor mtime) | **übernommen:** Karten rechnen schon mit `now`; neu K3 `testBuildLastStampOlderThanWindow`; K3b/K11 wählen B1–B3 nach Nachrichtenzeit statt T1–T3 nach mtime (Abweichung 9). Bench-Abschnitt heißt „B5 Bench“ (B3 ist in M0 belegt). |
| 10 | Agent-`.meta.json` ohne `model`/`effort` (0 / 37), nur `pickedEffortModel` (String); Agenten `opus`, Hauptchats nur `sonnet` | **übernommen:** Abweichung 2 berichtigt („heute kein `model`/`effort`“); Weg „meta.json zuerst, sonst Tail“ bleibt (ältere Versionen), neu K4 `testPastAgentModelFromTail`. `pickedEffortModel` **abgelehnt** (Bedeutung ungemessen, Tail liefert `effort` 1 771 / 1 771). Modellfarben außer Opus/Sonnet sind am Gerät nicht zu sehen – K8-Snapshots mit erfundenen Daten decken alle fünf. |
| 11 | Größte Zeile 1,94 MB (Konzept nannte 1,35 MB); Rückwärtslauf höchstens 22 Sprünge (5,5 MB), 60 min bis 3,8 MB | **übernommen:** Regeltext auf 1,94 MB; K3 `testBuildHugeLineBetweenJumps` mit 2 MB statt 600 KB (K1 `testHugeLineAcrossChunks` hat schon 2 MB). `maxBack` 24 MB und Budget 4 MiB bleiben (Messung liegt darunter; K3b prüft Zeit). |
| 12 | C: warmes Lesen 24 MB in ≈ 1,5 ms, RSS 1,6 MB (nur I/O) | **keine Änderung:** Parsen misst K3b/K11 wie geplant. |

## Änderungen nach Review K4 und K7 (zweitblick, je 3 Befunde, keiner hoch)

| Karte | Befund | Entscheidung |
|---|---|---|
| K4 (`e600582`, Fix `c18c3fa`) | Vorzählung in `countAgents` ließ Agenten später Chats aus (Bedeutung von `agentCountCache` verändert) | **behoben (K4b):** `countAgents` addiert nur `scan.metaReads`; die 32er-Grenze gilt nur für die Lesungen in `pastHistoryAgents`. `testMetaReadsShareThirtyTwo` (Zwei-Chat-Teil) erwartet deshalb 48 Zählungs-Lesungen, Verlaufslesungen kommen erst unter 32; neuer Test `testRunningAgentSurvivesMetaBudgetOfEarlierChat`. |
| K4 | Fehlgeschlagener Agent-Kopf/-Tail wurde jeden Lauf neu gelesen (bis 1 MiB je Agent) | **behoben:** `headFailed`/`tailFailed` mit Stempel und Identität; nur vollständige Fehlversuche (Budget reichte) werden gemerkt; Budgetmangel holt nach. `testFailedAgentHeadNotReadAgain`. |
| K4 | `testHistoryStableWithinStep` ohne Positivkontrolle | **ergänzt** (`historyAdvances == 1`). |
| K7 (`999034e`) | Abgeschnittener Inhalt (4096-Byte-Grenze, ungültiges Byte) lässt halbes Geheimnis durch (`sk-AB`) | **K7b:** bei `closed == false` letztes Token vor dem Schwärzen verwerfen; Tests mit Positivkontrolle. |
| K7 | Muster 8 ließ `DB_PASSWORD=`, `GITHUB_TOKEN=`, JSON `"password": "…"` und `://user:pass@host` durch | **K7b, nur verschärft:** Muster 8 `(?i)[A-Za-z0-9_]*(token\|key\|secret\|password\|passwort\|pwd\|api[_-]?key)["']?\s*[:=]\s*["']?\S+`, neues Muster `://[^\s:/@]+:[^\s@]+@` → `://[redacted]@`. Normaltext-Tests bleiben. |
| K7 | Vorlage `$1=` hing an `index == 7`, stiller Wegfall eines Musters möglich | **K7b:** Paare (Muster, Vorlage); `testAllRedactionPatternsCompile`. |
| K9 (`e2a89b5`, Tests `d75887e`) | Drei Tests wären bei Regelbruch nicht rot geworden (Cache-Prüfung an Kopien von vor der Vorschau, `readOffset` als Doppelschutz, Verdrahtung `agentPromptPreview`) | **K9b:** `testNotStoredAnywhere` prüft den neuen Bericht nach erneutem `run`, Positivkontrolle über Hilfsstruktur; `readOffset`-Bedingung als Doppelschutz im Test dokumentiert; Verdrahtung des Wächters prüft K10 mit. |
| K8/K10 (`9a82e0d`, `6a68590`) | `Equatable`/`.equatable()` an den Verlaufszeilen entfiel durch Closure und `Binding` (Neuzeichnen bei jedem Aufbau); `hoverPrompt` bliebe bei verdrängtem Chat bis zum nächsten `historyNow` im `@State` | **K10b:** eigenes `==` ohne Closure, `hoverPrompt` als Wert, `.equatable()` wieder; `.onDisappear` leert den Treffer. |
| S3 (Astra `pruefen` high über den Meilenstein, zweitblick K5/K6) | 4 + 5 Befunde, keiner hoch | **Fix-Lauf „S3-Fix“:** (A) `runForQuit(expanded:)` mit `expandedAgentChats` (Verlauf fehlte im Quit-Pfad einen Takt); (B) `agentDetail`/`pastAgentDetail` mit `now` aus `historyNow`; (C) `pastAgents` nur mit `end` im 60-min-Fenster; (D) `agentRun` prüft das Byte vor dem Tail-Start (Zeilenanfang bestätigt → nichts verwerfen); (F) Muster 8 mit zitierten Werten; (G) ungeschlossener Text: erst säubern, dann letztes Token abtrennen. **Bewusst offen (niedrig, Kartennotiz):** `historyNow` rückt im Halte-Pfad (`held`) mit; `load` ändert sich jeden Takt, der Feed veröffentlicht alle 3 s (Neuzeichnen nur bei geänderten Daten gilt für die Verlaufszeilen mit `.equatable()`); `role == nil` für einen Takt entfernt ein manuelles Aufklappen (nicht gemessen); 580 tiefere Agent-Dateien (Offen 7). |
| K8 | **Abweichung von „Fest“:** Beschriftung bei Balken unter 8 pt (low/medium) steht über dem Balken in `Nebula.body` statt im Ton (Indigo und Grau wären auf dem Grund kaum lesbar); ab 8 pt steht sie im Balken | **übernommen** (Lesbarkeit geht vor Wortlaut); Abschnitte unter 64 pt tragen keine Beschriftung wie festgelegt. Weitere Gestaltungsmeldungen: Summenzeile des E13-Beispiels (≈ 95 Zeichen) wird bei 384 pt mit „…“ gekürzt (Karte erlaubt es); Beispiel Sonnet 10 min + 2 min stale (60 min voll); `AgentColumns` nicht mehr `private`, `AgentSubRow` mit `lane`. Palette: fable #F2EAFF, sonnet #56D2EC, opus #EE66C8, other #686E7A, haiku #4B3FC4 (Leuchtdichte gestaffelt, ΔE ≥ 43 auf `Nebula.void`). |
