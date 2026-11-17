# M-Ü2 – Karten: Verlauf lokal (60 min je Chat)

Quelle: `docs/architektur/uebersicht-konzept.md` §2a (Spalten „Letzte 60 min“ und „Unter der Maus“), §5 (E10–E13b, O2–O4), §9 (DASH-E12, -E15, -E16),
§10 (Zeile M-Ü2), §12. **Nicht Teil:** Geräteleiste (M-Ü3), Export/`sid` (M-Ü4), Fern-Verlauf (M-Ü6), Codex/agy-Streifen (O4), Umschalter 15 min/3 h (O3).
Stand des Codes: HEAD `1ec925c` (M-Ü1 und M-X2 gebaut, 582 Tests grün). Anker unten an diesem Stand geprüft.
Codex-/agy-Läufe stehen seit M-X2 gefaltet unter dem Hauptchat (`RunNesting`, `AgentChat.runCount`/`workingAgents`): In der Liste „wer war dran“ sind
**laufende** Läufe Agentenzeilen (`chat.subagents`, wie heute); beendete Läufe kennt Headroom nicht (kein Transkript, O4) und sie erscheinen nicht.
Risiko des Meilensteins: mittel (Parser über fremde, bis 82 MB große Dateien; Speicherspitzen) und **Datenschutz** (Eingabe-Anfang E13b).
**Risiko-Muster** (Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff) für **K7** und **K9**; empfohlen nach K1 und K4. Keine Datei der
Risiko-Pfadliste wird berührt (`SettingsView.swift` ist nicht `settings.json`).

## Abweichungen vom Konzept (am Code geprüft, Entscheidung steht in den Karten)

1. **Es gibt keine Sampler-Queue.** `MonitorModel.tickAgents` ruft `agentSampler.run` synchron auf dem Hauptfaden (Timer im Main-RunLoop). Der Verlauf
   läuft darum im selben Lauf, begrenzt auf **2 Erstaufbauten je Lauf** (E12). Ob das reicht, misst K11 (Tor: Erstaufbau ≤ 50 ms je 10 MB); eine eigene
   Queue wäre ein neuer Meilenstein-Schritt und wird nicht still eingebaut.
2. **`meta.json` trägt manchmal doch `model`/`effort`** (`scanSubagents` liest sie, `SubagentMeta.model`). Für Agenten-Bahnen gilt: `meta.json` zuerst,
   fehlende Teile aus dem Tail der Agent-Datei (wie `AgentSampler.agentModel` heute).
3. **Zeilenmodell der Liste:** Die Agentenliste rechnet Höhe in festen 40-pt-Plätzen (`AgentsLayout.rowHeight`, `visibleRows`, `AgentsReserve`).
   Der Streifen wird darum **zwei Plätze** à 40 pt: Zeile „Streifen“ (Bahnen) und Zeile „Achse + Summe“. Kein neuer Höhenmechanismus.
4. **„Neuzeichnen alle 15 s“:** Der rechte Rand („jetzt“) läuft über einen auf 15 s abgerundeten Wert `historyNow` im `AgentsFeedState`, gesetzt nur,
   wenn ein Chat einen Verlauf trägt. Gespeicherte Abschnitte enden nie bei „jetzt“; der offene Abstand entsteht erst beim Zeichnen.
5. **Tooltip:** Im nicht aktivierenden Board ist ein `.help`-Tooltip unsicher (M-Ü1, Abweichung 8). „Unter der Maus“ zeigt darum keinen Tooltip, sondern
   ersetzt den Inhalt der Zeile „Achse + Summe“ (gleiche Höhe, kein Hover-Wachsen) und hebt die Listenzeile hervor.
6. **E7-Rest aus M-Ü1** (Abweichung 6 dort): Aufklappen für jeden Claude-Chat mit passender Sitzung (`role == .main`), auch ohne laufende Agenten – kommt in K5.
7. **Timestamp-Lage:** In Claude-Zeilen steht `timestamp` meist **hinter** `message`. Der Scanner arbeitet darum strombasiert über Puffergrenzen und gibt
   einen Datensatz erst am Zeilenende aus; der „Kopf“ einer Agent-Datei ist die erste vollständige Zeile (höchstens 1 MiB), nicht feste 4 KB.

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
    var human = false                    // origin.kind == "human"
    var model: ModelAlias? = nil         // message.model, nil bei "<synthetic>" oder fehlend
    var synthetic = false                // message.model == "<synthetic>"
    var effort: Effort? = nil            // effort (Tiefe 1)
    var plan: Bool? = nil                // permissionMode (Tiefe 1): "plan" → true, anderer Wert → false, fehlt → nil
    var endTurn = false                  // message.stop_reason == "end_turn"
    var offset: Int64 = 0                // Dateistelle des Zeilenanfangs
    var isInput: Bool { kind == .user && human && !meta && !toolResult }        // Nutzereingabe (E11)
}
struct TranscriptScan {
    static let maxValueBytes = 64, chunkBytes = 262_144
    init(startOffset: Int64, skipFirstPartial: Bool)
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (ScanRecord) -> Void)
    var consumedOffset: Int64 { get }     // Stelle hinter der letzten vollständigen Zeile (unvollständige letzte Zeile zählt nicht)
}

// K2 – Sources/Headroom/HistoryRules.swift (neu)
enum PhaseState: Equatable { case working, waiting, delegated, paused, stale, notLoaded }
struct Phase: Equatable { var start: TimeInterval; var end: TimeInterval; var state: PhaseState
    var model: ModelAlias?; var effort: Effort?; var planning: Bool; var promptOffset: Int64? }
struct AgentRun: Equatable { let agentID: String; var start: TimeInterval; var end: TimeInterval; var running: Bool
    var model: ModelAlias?; var effort: Effort? }
struct AgentLane: Equatable { let agentID: String; let lane: Int /* 1…3 */; let start: TimeInterval; let end: TimeInterval
    let running: Bool; let model: ModelAlias?; let effort: Effort? }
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
struct HistoryCursor: Equatable { let identity: FileIdentity; var readOffset: Int64; var builder: HistoryBuilder }
enum TranscriptHistoryReader {
    static let jump = 262_144, maxBack = 25_165_824, maxHead = 1_048_576
    static func build(path: String, now: TimeInterval) -> HistoryCursor?           // Erstaufbau
    enum Advance: Equatable { case unchanged, advanced, rebuild }
    static func advance(_ cursor: inout HistoryCursor, path: String, now: TimeInterval) -> Advance
    static func agentRun(path: String, id: String, running: Bool, now: TimeInterval) -> AgentRun?
}
// TranscriptDirectory: func agentFilePath(slug:sessionId:id:) -> String?   (heute private agentPath, nur umbenannt + intern)
//                      func meta(slug:sessionId:id:) -> (meta: SubagentMeta, finished: Bool)?   (Leseblock aus scanSubagents herausgezogen)

// K4 – AgentSampler
// static let historyBuildsPerRun = 2, historyKeep: TimeInterval = 600, maxHistoryAgents = 40
// private(set) var historyBuilds = 0, historyAdvances = 0, historyAgentReads = 0, metaReadsThisRun = 0
// func promptPreview(chatID: String, offset: Int64) -> String?      (K9)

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
// K10 – struct HistoryHover: Equatable { let chatID: String; let phase: Phase?; let agentID: String? }  (nur View-@State)
```

## Reihenfolge

```
M0 ─► Tor ─► K1 ─► K2 ─┬─► K3 ─► K4 ─────────────┐
               │       └─► K5 ─► K6 ─► K8 ───────┼─► K10 ─► K11
               └─► K7 (∥ K2…K6) ─► K9 (nach K4, K6, K7) ┘
```
- **M0 zuerst** (Konzept §10). **Tor nach M0:** Der Chat prüft `messung-mu2.md` gegen die Annahmen A1–A7 (unten in M0). Widerspricht eine,
  startet keine Baukarte – melden. O2 (Rechteabfrage) blockiert nicht: ohne Befund gilt der Default.
- K2 braucht die Typen aus K1. Danach parallel möglich: **K3 ∥ K5 ∥ K7** (getrennte Dateien). K4 nach K3. K6 nach K5. K8 nach K6. K9 nach K4, K6 und K7
  (`AgentSampler.swift`, `MonitorModel.swift`). K10 nach K8 und K9. K11 zuletzt, allein.
- **Rechenlast:** alle bauen im selben `.build`. Nie zwei `swift build`/`swift test` gleichzeitig; scheitert ein Build an einer Datei außerhalb der eigenen
  Karte (paralleler Kollege): nicht anfassen, 2 min warten, neu bauen, nach dem dritten Mal melden. M0 und K11 laufen ohne parallele Builds.
- **Zwischenstände:** nach jeder Karte `swift test` ganz grün. Nach K4 trägt `AgentChat.history`, aber nichts zeigt es. Nach K5 haben aufgeklappte Chats zwei
  leere 40-pt-Plätze (Platzhalter) und beendete Agenten als normale Agentenzeilen. Erst K8 zeichnet; erst K10 zeigt „unter der Maus“.

## Regeln für alle Karten (aus `CLAUDE.md`/`docs/PROJECT-STATE.md` §3 und Konzept, gelten wörtlich)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Swift 5.9, macOS 14. Keine neue Abhängigkeit, kein Netzwerk-Code, kein `TimelineView`,
  kein neuer Timer, keine Animation, keine neue Prozessabfrage.
- **Leichtgewicht ist hartes Kriterium:** Kein `JSONSerialization` über Transkriptzeilen im neuen Code (Zeilen bis 1,35 MB). Lesen in Stücken à 256 KB,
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

## M0 – Messkarte an echten Transkripten (vor dem Bau)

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
    Erfasst wird nur: Tiefe 1 `type`, `timestamp`, `isSidechain`, `isMeta`, `effort`, `permissionMode`, `toolUseResult` (vorhanden und nicht `null`);
    Tiefe 2 nur, wenn der Elternschlüssel auf Tiefe 1 `message` ist: `model`, `stop_reason`; oder `origin`: `kind`. Alles andere wird übersprungen.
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
  `testOriginKindOnlyUnderOrigin` (`"kind":"human"` auf Tiefe 2 unter `message` → `human == false`); `testIsInput` (human / meta / toolResult / ohne origin);
  `testSyntheticModel`; `testUnknownFamilyIsOther`; `testEffortAndPlan` (`plan`, `default`, fehlt → nil); `testLongValueInvalid` (65 Byte `effort`);
  `testEscapedValueInvalid`; `testHugeLineAcrossChunks` (2 MB Textfeld, Stücke à 7 und à 262 144 Byte → genau ein Satz, gleiche Felder);
  `testBrokenLineSkipped` (abgebrochene Zeile, dann gültige → nur die gültige, mit richtigem `offset`); `testQuoteAndBracketInsideStrings`
  (`"{\"x\"}"`, `"]"`, `"\\"` in Texten); `testSkipFirstPartial`; `testIncompleteLastLineNotEmitted` (+ `consumedOffset`); `testOffsetsAcrossChunks`;
  `testTimestampFormats` (mit/ohne Millisekunden, 9 Stellen, ohne `Z` → nil, 2026-02-30 → nil, Schaltjahr 2028-02-29); `testRandomBytesNeverCrash`
  (2000 Zufallspuffer 0–4096 Byte, fester Startwert, eigener LCG).
- **Fertig wenn:** `swift test` → `Executed … tests, with 0 failures`; die 18 Tests oben stehen in `TranscriptScanTests`.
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
  `Sources/Headroom/AgentTranscript.swift` Z. 1–40 (`AgentActivity`); `Sources/Headroom/AgentsLayout.swift` Z. 161–176; `Tests/HeadroomTests/AgentSinceTests.swift` Z. 1–40.
- **Regeln (fest):**
  - **Ereignisse** = Sätze mit `kind` user/assistant, `time != nil`, `sidechain == false`. Zeit `t = min(max(time, letzte t), now)`.
  - Art eines `user`-Satzes: `isInput` → Eingabe; sonst `toolResult` → Werkzeugergebnis; sonst Systemzeile.
  - **Abstand** p → e (je zwei aufeinanderfolgende Ereignisse): e = `assistant` → `working`; e = Werkzeugergebnis → `working`; e = Eingabe → `waiting`, wenn
    p `assistant` mit `endTurn`, sonst `paused`; e = Systemzeile → „delegiert-Kandidat“, wenn p `assistant` mit `endTurn`, sonst `paused`.
    `waiting` länger als `waitCap` → `waiting` bis start+300, Rest `paused`.
  - **Modell/Stufe:** `working`, das mit einer `assistant`-Zeile mit `model != nil` endet → deren Alias/`effort`; sonst (Werkzeugergebnis, `<synthetic>`)
    und für alle anderen Zustände: zuletzt bekanntes (`lastModel`/`lastEffort`). Eine `assistant`-Zeile mit `model` setzt `lastModel`/`lastEffort`.
  - **Planning/Eingabe:** Eine Eingabe setzt `lastPlanning = (plan == true)` und `lastPrompt = offset`. `working`/`delegated` tragen beide; andere Zustände
    `planning = false`, `promptOffset = nil`.
  - Anfügen: gleicher (state, model, effort, planning, promptOffset) und lückenlos → letzten Abschnitt verlängern, sonst neu. Abschnitte mit `end < now − window`
    fallen weg; mehr als `maxPhases` → ältesten entfernen.
  - `history(runs:now:)`: Kandidat → `delegated`, wenn eine `AgentRun` mit dem Abstand überlappt, sonst `paused`. Dann Abschnitte < `minPhase` in den
    Vorgänger (sonst Nachfolger) aufgehen lassen, danach gleiche Nachbarn verschmelzen. `loadedFrom` übernehmen.
    Bahnen: `runs` mit Ende ≥ now − window (laufend: Ende = now), sortiert nach (start, agentID); jeweils kleinste Bahn 1…3, deren letztes Ende ≤ start;
    keine frei → `hiddenAgents += 1`.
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
  `testDurationTexts`; `testPhaseHeaderText`; `testSpanTexts`; `testSyntheticKeepsLastModel`.
- **Fertig wenn:** `swift test` → `with 0 failures`; die 22 Tests oben stehen in `HistoryRulesTests`.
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
  - `build`: öffnen wie `tail(of:)`; `FileIdentity.of`; Größe 0 → leerer Cursor. `pos = size`; Schleife: `pos = max(0, pos − jump)`, Stück `[pos, min(pos+jump, size))`
    mit `TranscriptScan(startOffset: pos, skipFirstPartial: pos > 0)` bis zum **ersten** Satz mit `time`; ist dessen Zeit < now − 3600 → Ende; sonst weiter,
    solange `size − pos < maxBack` und `pos > 0`. Endete die Schleife ohne alte Zeile und `pos > 0` → `builder.loadedFrom` = Zeit des ersten Satzes im
    Vorwärtslauf. Vorwärtslauf ab `pos` in Stücken à `TranscriptScan.chunkBytes` bis `size` → `builder.add`. `readOffset = scan.consumedOffset`.
  - `advance`: Datei neu öffnen; andere Identität oder Größe < `readOffset` → `.rebuild` (Cursor unverändert); Größe == `readOffset` → `.unchanged`;
    sonst ab `readOffset` (kein `skipFirstPartial`) bis Größe lesen → `.advanced`.
  - Je Aufruf genau ein Puffer von 256 KB (lokal); keine `Data`-Kopie der ganzen Datei.
  - `agentRun`: Kopf = ab 0 lesen, bis der erste Satz mit `time` kommt, höchstens `maxHead`; Tail = letzte 64 KB (`skipFirstPartial`, wenn nicht ab 0).
    `start` = erste gefundene Zeit, `end` = letzte Zeit im Tail; Modell/Stufe = letzte `assistant`-Zeile mit `model` im Tail. Keine Zeit gefunden → `nil`.
  - `meta(slug:sessionId:id:)`: genau der bisherige Block (`readSmallFile`, `JSONSerialization` der kleinen meta.json, `agentName`, `agentDescription`,
    `ModelName`), Rückgabe `finished` statt Gedächtnis-Änderung; `scanSubagents` nutzt ihn und behält Zähler und Gedächtnis wie heute.
  - **Messhilfe (opt-in):** Test `testBenchRealTranscript` läuft nur, wenn `HEADROOM_HISTORY_BENCH` auf eine Datei zeigt; gibt nur Zahlen aus
    (Bytes gelesen, ms für `build`, Sätze, Abschnitte, Sprünge). Ohne Variable `XCTSkip`.
- **Testbefehl:** `swift test --filter TranscriptHistoryTests`, danach `swift test` (enthält `AgentTranscriptTests`, `AgentSubagentTests` unverändert grün).
- **Testfälle (zuerst, rot):** `testBuildStopsAfterOldLine` (3 MB Vorlauf älter als 2 h, dann 30 min Zeilen → gelesen < 1 MB + Vorwärtslauf, `loadedFrom == nil`);
  `testBuildCapsAtMaxBack` (26 MB nur junge Zeilen → `loadedFrom` gesetzt, gelesen ≤ maxBack + jump); `testBuildHugeLineBetweenJumps` (Zeile 600 KB);
  `testAdvanceReadsOnlyNewBytes`; `testAdvanceIncompleteLineWaits` (halbe Zeile, dann Rest → ein Satz); `testAdvanceRebuildOnTruncate`;
  `testAdvanceRebuildOnReplace` (gleicher Pfad, neue Datei); `testSymlinkRefused`; `testEmptyFile`; `testAgentRunHeadAndTail` (Agent-Datei 3 MB, erste
  Zeile 200 KB mit `timestamp` hinter `message`); `testAgentRunNoTimestamp`; `testMetaHelperMatchesScan` (gleiche `SubagentMeta` wie vorher über `scanSubagents`);
  `testBenchRealTranscript` (opt-in).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 13 Tests oben stehen in `TranscriptHistoryTests`.
- **Grenzen/Verboten:** kein Sampler, keine Ansicht; in `AgentTranscript.swift` nur die zwei genannten Änderungen. **Stoppsignal:** Wenn das Herausziehen von
  `meta(...)` einen bestehenden Test in `AgentSubagentTests` rot macht – nicht den Test ändern, melden.
- **Risiko:** mittel (Dateizugriff, Kosten). **Größe:** 3 Dateien, ≈ 35 Aufrufe.

## K4 – Sampler: Verlauf je aufgeklapptem Chat, 10 min Halten, beendete Agenten

- **Ziel:** `AgentSampler` füllt `AgentChat.history` und `pastAgents` für aufgeklappte Claude-Chats (E12, E13a), höchstens 2 Erstaufbauten je Lauf, und hält
  nur die Zahlen 10 min nach dem Schließen (§9 zu DASH-E15). Warum: Ohne Halten kostete jedes Öffnen mit „immer aufgeklappt“ einen Erstaufbau je Chat.
- **Ausführer:** `umsetzer` sonnet high. Empfohlen `zweitblick` auf den Diff (Halten nach dem Schließen, Zähler).
- **Abnahme:** `swift test --filter HistorySamplerTests`; Diff-Stichprobe `dropTranscripts` (Namen weg, Cursor bleibt) und `measure` (Ablauf 10 min).
- **Dateien:** geändert `Sources/Headroom/AgentSampler.swift` (Felder bei `transcriptCache`, `measure`, `stop`, `dropTranscripts`, `annotate`, neue private
  Hilfen); neu `Tests/HeadroomTests/HistorySamplerTests.swift`. Nicht anfassen: `RunNesting.swift`, `QueryState.swift`, `MonitorModel.swift`.
- **Vorbild:** `transcriptSignals(for:slug:sessionId:)` (Cache mit slug/sessionId/Stempel) und `countAgents(for:slug:sessionId:)`; Tests wie
  `AgentSubagentTests.makeSetup`/`chat(_:expanded:)`.
- **Lesepaket:** Vertrag oben (K2–K4); Konzept §5 E12–E13a (Z. 178–233), §9 Z. 397–401; `Sources/Headroom/AgentSampler.swift` Z. 100–175 und 199–528;
  `Sources/Headroom/TranscriptHistory.swift`; `Sources/Headroom/HistoryRules.swift` (Typen); `Tests/HeadroomTests/AgentSubagentTests.swift` Z. 1–125 und 296–337.
- **Regeln (fest):**
  - Neuer Cache `historyCache: [String: (slug, sessionId, cursor: HistoryCursor, runs: [String: (stamp: FileStamp, run: AgentRun)], closedAt: Date?)]`,
    Schlüssel `AgentChat.id`. Getrennt davon `historyNames: [String: [String: SubagentInfo]]` (Rolle/Beschreibung beendeter Agenten).
  - In `annotate`, nur für Chats in `expanded` mit `kind == .chat(.claude)`, passender Sitzung und sicherem slug (gleiche Bedingungen wie heute): Eintrag mit
    gleichem slug/sessionId → `advance` (`.rebuild` behandeln wie fehlend); fehlt er → `build`, solange `historyBuilds` in diesem Lauf < `historyBuildsPerRun`,
    sonst `history = nil` in diesem Lauf. `closedAt = nil`.
  - Agent-Bahnen: ids aus `agentCountCache[chat.id].ids`; je id `agentStamp` nur bei geändertem Ordnerstempel oder für laufende Agenten (`chat.subagents`);
    mtime < now − 3600 → überspringen; die `maxHistoryAgents` jüngsten; `agentRun` nur bei geändertem Stempel. `running` = id in `chat.subagents`.
  - `pastAgents`: Bahnen, die nicht laufen; Name/Beschreibung aus `historyNames`, sonst `transcripts.meta(...)`, solange `metaReadsThisRun < 32`
    (`metaReadsThisRun` am Anfang von `measure` auf 0, `countAgents` addiert `scan.metaReads`). Modell: meta.json zuerst, sonst `ModelInfo(model: alias.display,
    effort: effort?.rawValue)`. Sortiert nach Ende absteigend, dann id.
  - `chat.history = cursor.builder.history(runs:now:)`. Chats, die nicht aufgeklappt sind, bekommen `nil`; ihr Eintrag bleibt (für Wiederaufklappen) bis zur Ablaufregel.
  - `dropTranscripts()`: `historyNames = [:]`, bei allen Einträgen `closedAt = now` (falls nil); Cursor bleibt. In **jedem** `measure` (auch geschlossen):
    Einträge mit `closedAt` älter als `historyKeep` oder deren Chat-id nicht mehr lebt → entfernen. `stop()`: alles leeren.
  - Nach `RunNesting.nest` bleiben `history`/`pastAgents` am Eltern-Chat (RunNesting ändert sie nicht – prüfen, nicht ändern).
- **Testbefehl:** `swift test --filter HistorySamplerTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testHistoryOnlyForExpandedClaudeChat`; `testClosedReadsNothing` (`keepReport: false` → `historyBuilds == 0`, `historyAdvances == 0`);
  `testTwoBuildsPerRun` (3 aufgeklappte Chats → Lauf 1: 2, Lauf 2: 1); `testIncrementAfterAppend` (nur `historyAdvances`, kein Build);
  `testReopenWithinTenMinutesNoRebuild` (drop, Zeit +9 min, wieder offen → kein Build); `testExpiresAfterTenMinutes` (+11 min geschlossen → Build);
  `testDropClearsNames` (nach `dropTranscripts` keine Beschreibung in `historyNames`, Cursor da); `testPastAgentsFromFinishedMeta` (finished meta → `pastAgents`
  mit Rolle/Beschreibung, laufende nicht darin); `testMetaReadsShareThirtyTwo`; `testFortyNewestAgents`; `testQueryAgentsUnchangedByHistory`
  (`QueryState.agents(report:)` gleich mit und ohne `history`/`pastAgents`, JSON-kodiert verglichen); `testHistoryHoldsNoText` (Mirror über `ChatHistory`
  und `HistoryCursor` rekursiv: keine `String`-Werte außer `agentID`).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 12 Tests oben stehen in `HistorySamplerTests`; bestehende Zähler-Tests (`transcriptAccesses`,
  `subagentAccesses`) unverändert grün.
- **Grenzen/Verboten:** keine Lesung bei `keepReport == false`; `transcriptCache`/`agentCountCache` unverändert in Bedeutung. **Stoppsignal:** Brauchen die
  Tests eine Uhr, die `AgentSampler` nicht injizieren lässt – kein `Date()`-Austausch per globaler Variable; einen `now: () -> Date = Date.init`-Parameter im
  `init` ergänzen ist erlaubt; geht das nicht, melden.
- **Risiko:** mittel (Speicher, Halten nach dem Schließen). **Größe:** 2 Dateien, ≈ 40 Aufrufe.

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
  - `rows`: unter einem aufgeklappten Chat zuerst `.timeline(chatID)` und `.summary(chatID)`, **nur wenn `chat.history != nil`**; dann Agentenzeilen:
    `chat.subagents` (laufend, Reihenfolge wie heute) als `.agent`, danach `chat.pastAgents` als `.pastAgent`, zusammen höchstens `maxAgentRows`.
    Überlauf: fehlt mindestens ein laufender → `.more(count: alle nicht gezeigten)`; sonst fehlen nur beendete → `.earlier(count:)`.
  - `agentDetail(agent, lane:)`: mit Bahn `"<ModelName.text> · since 14:41 (11 min) · Working"`, ohne Bahn wie heute. `pastAgentDetail`:
    `"<ModelName.text> · 14:18–14:28 (10 min)"`; ohne Bahn nur Modelltext, ohne beides `"Finished"`. Zeiten über `HistoryText.span`.
  - Platzhalter in `AgentsView` (K8 ersetzt sie): `.timeline`/`.summary` → `Color.clear.frame(height: CGFloat(AgentsLayout.rowHeight))`;
    `.pastAgent` → `AgentSubRow(agent:)`; `.earlier` → `AgentMoreRow(count:, word: "earlier")` („+ n earlier“).
  - Höhe: jede neue Zeile ist ein 40-pt-Platz; `visibleRows`/`needed` zählen sie über `rows` automatisch mit – keine eigene Höhenrechnung.
- **Testbefehl:** `swift test --filter HistoryRowsTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testMainChatWithoutAgentsCanExpand`; `testChatWithoutSessionCannotExpand` (`role == nil`, 0 Agenten); `testKeepExpandedOpensWaitingMainChat`;
  `testTimelineRowsOnlyWithHistory`; `testRunningBeforePast`; `testEightRowsThenEarlier` (2 laufend + 9 beendet → 8 Zeilen + `.earlier(count: 3)`);
  `testRunningOverflowShowsMore` (10 laufend + 2 beendet → `.more(count: 4)`); `testVisibleRowsCountHistoryRows`; `testRowIDsUnique`; `testAgentDetailSince`;
  `testPastAgentDetailSpan`; `testCodexRunAgentsStayRunningRows` (gefaltete Läufe in `subagents` bleiben `.agent`).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 12 Tests oben stehen in `HistoryRowsTests`.
- **Grenzen/Verboten:** keine Zeichnung, kein `MonitorModel`. **Stoppsignal:** Wird ein bestehender Test rot, weil er `role == .main` mit 0 Agenten als
  „nicht aufklappbar“ erwartet – nicht still ändern; Testname und erwarteten Wert melden.
- **Risiko:** niedrig–mittel (Höhe). **Größe:** 3 Dateien, ≈ 35 Aufrufe.

## K6 – „Jetzt“ im 15-s-Raster bis zur Ansicht

- **Ziel:** Ein auf 15 s abgerundeter Zeitwert `historyNow` fließt über Modell und Feed in die Ansicht, nur wenn ein Chat einen Verlauf trägt.
  Warum: Neuzeichnen nur bei geänderten Abschnitten oder alle 15 s (E13), nicht in jedem Takt.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentsFeedTests`; Diff-Stichprobe `refreshAgentsFeed`.
- **Dateien:** geändert `Sources/Headroom/AgentsFeed.swift` (`AgentsFeedState.historyNow`), `Sources/Headroom/AgentsLayout.swift` (neu `historyNow(_:chats:)`),
  `Sources/Headroom/MonitorModel.swift` (Bereiche: `applyAgents` ≈ Z. 1406–1429, `refreshAgentsFeed` ≈ Z. 1440–1446, Testhilfe `testSetDisplayState` ≈ Z. 1970),
  `Sources/Headroom/AgentsView.swift` (nur `AgentsView.body` → neuer Parameter `historyNow` an `AgentsDashboard` und weiter an `AgentHostSectionView`, noch ungenutzt),
  `Tests/HeadroomTests/AgentsFeedTests.swift` (neue Tests anhängen).
- **Vorbild:** `sinceMinutes` (gleicher Weg: Modell → `AgentsFeedState` → `AgentsView` → `AgentsDashboard` → `AgentHostSectionView`).
- **Lesepaket:** Vertrag oben (K6); `Sources/Headroom/AgentsFeed.swift`; `Sources/Headroom/MonitorModel.swift` Z. 245–255, 1404–1446, 1966–1985;
  `Sources/Headroom/AgentsView.swift` Z. 172–230, 422–445, 818–870; `Tests/HeadroomTests/AgentsFeedTests.swift`.
- **Regeln (fest):** `historyNow(now, chats)` = `nil`, wenn kein Chat `history != nil` hat; sonst `floor(now.timeIntervalSince1970 / 15) * 15`. In `applyAgents`
  nach den Gruppen berechnen, `agentHistoryNow` nur bei Änderung setzen; `refreshAgentsFeed` übergibt ihn. Kein Timer.
- **Testbefehl:** `swift test --filter AgentsFeedTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testHistoryNowNilWithoutHistory`; `testHistoryNowRoundsToFifteen` (… :07 → :00, :16 → :15); `testFeedPublishesOnlyOnHistoryNowStep`
  (zwei Läufe im selben 15-s-Fenster mit gleichen Daten → `publishCount` +0).
- **Fertig wenn:** `swift test` → `with 0 failures`; Snapshots unverändert.
- **Grenzen/Verboten:** keine weitere Änderung in `MonitorModel.swift`. **Stoppsignal:** Wenn der Feed-Test nur über eine neue öffentliche Setter-API ginge – melden.
- **Risiko:** niedrig. **Größe:** 5 Dateien (je wenige Zeilen), ≈ 30 Aufrufe.

## K7 – Eingabe-Anfang lesen und schwärzen (`PromptPeek`, `SecretRedaction`)

- **Ziel:** An einer gemerkten Dateistelle höchstens 4 KB lesen, den Anfang der Eingabe finden, Geheimnisse schwärzen, säubern, auf 80 Zeichen kürzen (E13b).
  Warum: einzige Stelle, an der Headroom Gesprächstext zeigt – eng, prüfbar, ohne Speicher.
- **Ausführer:** `umsetzer` sonnet high. **Risiko-Muster:** Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff.
- **Abnahme:** `swift test --filter PromptPeekTests`; `PromptPeek.swift` lesen (≤ 220 Zeilen): kein Feld mit Text, kein Log, Puffer lokal, Schwärzung vor dem Kürzen.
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
  - Danach: `SecretRedaction.redact` auf den ganzen dekodierten Text, dann `QueryText.clean(_, maxLength: maxCharacters)`; leer → nil.
  - `SecretRedaction` (statisch kompilierte `NSRegularExpression`, in dieser Reihenfolge, Ersatz `[redacted]`): `-----BEGIN [A-Z ]+-----` und alles danach;
    `(?i)bearer\s+\S+`; `sk-[A-Za-z0-9_-]{8,}`; `gh[pousr]_[A-Za-z0-9]{20,}`; `github_pat_[A-Za-z0-9_]{20,}`; `xox[abprs]-[A-Za-z0-9-]{10,}`; `AKIA[0-9A-Z]{16}`;
    `(?i)\b(token|key|secret|password|passwort|pwd|api[_-]?key)\b\s*[:=]\s*\S+` → Name bleibt, `=[redacted]`; `\b[A-Fa-f0-9]{32,}\b`; `[A-Za-z0-9+/_-]{40,}={0,2}`.
  - Kein `String` überlebt den Aufruf; kein `static var` mit Text; kein `print`/`Logger`.
- **Testbefehl:** `swift test --filter PromptPeekTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testStringContent`; `testArrayContentFirstText`; `testContentAfterFourKilobytesIsNil`; `testCutsAtEightyCharacters`;
  `testDecodesEscapesAndUnicode` (`ä`, Ersatzpaar 😀); `testTruncatedEscapeStops`; `testControlCharactersRemoved` (U+202E, `\n` → Leerzeichen);
  `testRedactsEachPattern` (je Muster ein erfundenes Beispiel → `[redacted]`, Rest bleibt); `testRedactsBeforeCut` (Geheimnis über Zeichen 70–110 → kein Teil
  davon im Ergebnis); `testKeyValueKeepsName` (`password=FAKEhunter2` → `password=[redacted]`); `testReadChecksIdentity` (Datei ersetzt → nil);
  `testReadRequiresLineStart` (Offset mitten in der Zeile → nil); `testReadRefusesSymlink`; `testNegativeOrPastEndOffset`; `testRandomBytesNeverCrash`.
- **Fertig wenn:** `swift test` → `with 0 failures`; die 15 Tests oben stehen in `PromptPeekTests`.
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
  - Neuzeichnen nur über geänderte Eingaben (`ChatHistory`, `historyNow`); keine Animation, kein `TimelineView`, kein `onAppear`-Zähler.
- **Frei (du entscheidest, im Kommentar begründen):** die fünf Töne von `HistoryPalette` (fable, opus, sonnet, haiku, other = Grau). Vorgaben: auf dunklem
  Grund (`Nebula.void`) unterscheidbar auch bei Rot-Grün-Schwäche (Helligkeit gestaffelt), **nicht** die Ampelfarben der Punkte, **nicht** die
  Werkzeugfarben `AgentToolColor.claude/codex/agy`, nicht der Warn-Bernstein; Stufe bleibt ohne Farbe lesbar (Höhe + Text).
- **Testbefehl:** `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2 swift test --filter SnapshotTests`, danach `swift test`.
- **Testfälle:** `testRenderHistory` rendert Blase und Board mit dem Beispiel aus Konzept E13 (Fable high 9 min · Opus xhigh 26 min Planning · Sonnet medium
  12 min · waiting 8 min · paused 5 min; Agenten umsetzer/zweitblick laufend, kartenplaner/leser beendet; ein `stale`-Rest; `hiddenAgents = 1`) als
  `history-bubble.png`, `history-board.png`, dazu `history-notloaded.png` (linker Rand schraffiert).
- **Fertig wenn:** `swift test` → `with 0 failures`; die drei PNGs zeigen: fünf Stufenhöhen unterscheidbar, Beschriftung im breiten Abschnitt, „+1“,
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
  (Bereich bei `agentsKeepExpanded` ≈ Z. 497–513: neues Setting; neue Methode `agentPromptPreview` hinter `toggleAgentChat` ≈ Z. 1341),
  `Sources/Headroom/SettingsView.swift` (Zeile unter „AI agents“), neu `Tests/HeadroomTests/PromptPreviewTests.swift`.
- **Vorbild:** `agentsKeepExpanded` mit `keepExpandedSetting`/`saveKeepExpanded` (UserDefaults mit Testweg); `SettingRow` + `Switch` in `SettingsView`.
- **Lesepaket:** Vertrag oben (K4, K7, K9); Konzept §5 E13b (Z. 234–245); `Sources/Headroom/AgentSampler.swift` Z. 120–160 und K4-Bereich `historyCache`;
  `Sources/Headroom/PromptPeek.swift`; `Sources/Headroom/MonitorModel.swift` Z. 490–515, 1282–1316, 1339–1357; `Sources/Headroom/SettingsView.swift` Z. 95–125, 460–505.
- **Regeln (fest):**
  - `promptPreview`: Eintrag in `historyCache` für `chatID` mit `closedAt == nil`; `offset` muss der `promptOffset` eines Abschnitts in `cursor.builder`/`history`
    oder `lastPrompt` sein **und** < `cursor.readOffset`; Pfad über `transcripts.transcriptURL(slug:sessionId:)`; dann `PromptPeek.read(path:, offset:, identity: cursor.identity)`.
    Sonst nil. `promptReads += 1` je echtem Lesen. Kein Cache des Ergebnisses.
  - `agentPromptPreview`: nil, wenn `!agentsPromptOnHover`, `!agentsDashboardOpen` oder `!agentCadence.readsTranscripts`; sonst `agentSampler?.promptPreview`.
    Ergebnis wird **nicht** gespeichert, nicht veröffentlicht, nicht geloggt.
  - Setting: `@Published var agentsPromptOnHover: Bool`, UserDefaults-Schlüssel `agentsPromptOnHover`, fehlt → `true`; `static func promptOnHoverSetting(defaults:)`/`savePromptOnHover`.
  - Settings-Zeile (nur sichtbar, wenn `model.showAIItem`): Titel `Show your prompt on hover`, Hinweis `Pointing at a stretch of a chat's last hour shows
    the start of the prompt that began it. Read from disk only while you point, never saved, never sent. Off: Headroom never reads it.`; `Switch` wie „AI agents“, `divider: true`.
- **Testbefehl:** `swift test --filter PromptPreviewTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testPreviewForKnownOffset` (Vorlage mit Eingabe „Plane die Karten für K3 sk-FAKE0000000000000000“ → Anfang mit `[redacted]`);
  `testUnknownOffsetReadsNothing` (`promptReads == 0`); `testOffsetBeyondReadOffsetRefused`; `testClosedEntryRefused` (nach `dropTranscripts`);
  `testSettingOffReadsNothing`; `testSettingDefaultsOn`; `testNotStoredAnywhere` (nach Vorschau: Mirror über `AgentsFeedState`, `AgentReport` und den
  `historyCache`-Eintrag enthält den Eingabetext nicht); `testQueryOutputWithoutPrompt` (`QueryState.agents` JSON ohne den Text).
- **Fertig wenn:** `swift test` → `with 0 failures`; die 8 Tests oben stehen in `PromptPreviewTests`; rendert ein bestehender Snapshot die Settings-Seite, zeigt er die neue Zeile
  (sonst keinen neuen Snapshot bauen, im Bericht nennen).
- **Grenzen/Verboten:** keine Ansicht außer der Settings-Zeile; kein Hover. **Stoppsignal:** Kommt `promptPreview` an slug/sessionId nur über eine neue
  Lesung der Sitzungsdatei – nicht lesen, melden.
- **Risiko:** **Datenschutz** (Risiko-Muster). **Größe:** 4 Dateien, ≈ 35 Aufrufe.

## K10 – Aufgabe unter der Maus

- **Ziel:** Zeiger auf einem Abschnitt hebt die zugehörige Agentenzeile hervor und zeigt in der Zeile „Achse + Summe“ Modell · Stufe · Art · Zeit · Dauer und
  darunter die Aufgabe (Agent: Beschreibung; Hauptchat: Eingabe-Anfang) – E13b. Warum: letzte Pflichtangabe „Unter der Maus“ aus §2a.
- **Ausführer:** `umsetzer` sonnet high (Aussehen hier festgelegt).
- **Abnahme:** `swift test --filter HistoryHoverTests`; Snapshot `history-hover.png` ansehen; Diff-Stichprobe: Eingabetext nur in `@State` von `AgentHostSectionView`.
- **Dateien:** geändert `Sources/Headroom/AgentsHistoryView.swift` (Treffer-Rechnung, Hover-Inhalt), `Sources/Headroom/AgentsView.swift`
  (`AgentHostSectionView`: `@State private var historyHover: HistoryHover?`, `@State private var hoverPrompt: String?`; Hervorhebung in `AgentSubRow`/`AgentPastRow`),
  `Sources/Headroom/AgentsLayout.swift` (neu, rein: `static func historyHit(x: Double, y: Double, width: Double, phases: [Phase], lanes: [AgentLane], now: TimeInterval) -> HistoryHover?`
  – mit `chatID` vom Aufrufer), `Tests/HeadroomTests/HistoryHoverTests.swift` (neu), `Tests/HeadroomTests/SnapshotTests.swift` (`testRenderHistory` um `history-hover.png`).
- **Vorbild:** `.onHover { inside in onFreeze(…) }` in `AgentHostSectionView`; K8-Zeilen.
- **Lesepaket:** Vertrag oben (K2, K5, K8–K10); Konzept §5 E13b (Z. 234–245); `Sources/Headroom/AgentsHistoryView.swift`; `Sources/Headroom/AgentsView.swift`
  Z. 172–230, 422–512, 777–816; `Sources/Headroom/AgentsLayout.swift` Z. 109–160; `Tests/HeadroomTests/SnapshotTests.swift` Z. 494–522 und `testRenderHistory`.
- **Fest:**
  - `.onContinuousHover` auf `AgentsTimelineRow`: `.active(p)` → `historyHit`; y im 12-pt-Band → Abschnitt aus `HistoryRules.phases(...)` (der unter x);
    y in Bahn k → `AgentLane` mit `lane == k` unter x; sonst nil. `.ended` → `historyHover = nil`, `hoverPrompt = nil`.
  - Bei neuem Hauptchat-Abschnitt mit `promptOffset`: `hoverPrompt = model.agentPromptPreview(chatID:, offset:)` – einmal je Wechsel des Abschnitts, nicht je Mausbewegung.
  - `AgentsSummaryRow` während Hover: Zeile 1 `HistoryText.phaseHeader(phase)` (Agent: `"<Rolle> · " + phaseHeader` der Bahn, Rolle aus `subagents`/`pastAgents`),
    10 pt `Nebula.ink`; Zeile 2 Hauptchat: `hoverPrompt` 10 pt `Nebula.body` (fehlt → Summenzeile wie ohne Hover); Agent: Beschreibung 10 pt `Nebula.body`.
  - Hervorhebung: die Agentenzeile mit `agentID == historyHover.agentID` bekommt Hintergrund `Color.white.opacity(0.06)` statt `0.02`; im Streifen der
    getroffene Abschnitt eine 1-pt-Kontur `Nebula.ink`. Keine Höhenänderung, keine Animation.
  - Der Text lebt nur in `hoverPrompt` (`@State`), nie im Modell, Feed, in `HistoryHover` oder einem Log.
- **Testbefehl:** `swift test --filter HistoryHoverTests`, danach Snapshot-Befehl wie K8 und `swift test`.
- **Testfälle (zuerst, rot):** `testHitMainPhase`; `testHitAgentLane`; `testHitGapIsNil`; `testHitOpenGapAtNow`; `testHitOutsideBandsIsNil`; `testHoverHasNoText`
  (Mirror über `HistoryHover`: keine `String` außer `chatID`/`agentID`).
- **Fertig wenn:** `swift test` → `with 0 failures`; `history-hover.png` (Hover simuliert über einen Testeinstieg mit gesetztem `historyHover` und erfundenem
  `hoverPrompt`) zeigt Kopfzeile, Text, Hervorhebung, gleiche Höhe wie ohne Hover.
- **Grenzen/Verboten:** keine neue Lesung außer `agentPromptPreview`; kein `.help`-Tooltip für den Eingabetext. **Stoppsignal:** Braucht der Snapshot-Testeinstieg
  einen Weg, Text ins Modell zu legen – nicht bauen, melden.
- **Risiko:** mittel (Datenschutz an der Anzeige). **Größe:** 5 Dateien, ≈ 40 Aufrufe.

## K11 – Messkarte am Gerät: Kosten des Verlaufs

- **Ziel:** Zielwerte E12/§10 und Budget E8 mit Verlauf belegen: Erstaufbau ≤ 50 ms je 10 MB, Zuwachs < 1 ms, Footprint-Spitze + < 1 MB je Erstaufbau,
  Board angeheftet mit „immer aufgeklappt“ 1 h ≤ 1,5 % CPU und Footprint-Mittel ≤ 40 MB (Spitze ≤ 60 MB); Hover im Board geht. Ergebnis an `messung-mu2.md`.
- **Ausführer:** `umsetzer` sonnet high (läuft allein, keine Builds parallel).
- **Abnahme:** `messung-mu2.md` Abschnitt „E Gerät“ lesen: Tabellen, Urteil je Grenze, Rohdaten-Ordner.
- **Dateien:** geändert `docs/architektur/messung-mu2.md` (Abschnitt E anhängen), neu `docs/architektur/messung-mu2/` (Rohdaten). Kein Quellcode.
- **Vorbild:** `docs/architektur/messung-mu0.md` (Methode `ps -o time`, `footprint`, `sample`), M-Ü1-K11 in `uebersicht-mu1-karten.md` (Ablauf angeheftet).
- **Lesepaket:** `docs/architektur/messung-mu0.md`; `docs/architektur/uebersicht-mu1-karten.md` Abschnitt K11; `docs/architektur/messung-mu2.md`; `build.sh`.
- **Ablauf (fest):**
  1. Bench: für T1–T3 aus M0 `HEADROOM_HISTORY_BENCH=<pfad> swift test --filter TranscriptHistoryTests/testBenchRealTranscript` je 3× → ms je 10 MB, Mittel und Max.
     Im Dokument nur T1–T3, nie Pfade.
  2. `./build.sh`; `defaults write com.headroom.app agentsBoardPinned -bool true`; `defaults write com.headroom.app agentsKeepExpanded -bool true`; `open Headroom.app`.
     Footprint vor dem ersten Takt mit Board und 30 s danach (Erstaufbauten) → Differenz.
  3. 1 h angeheftet, sichtbar: je 10 min CPU-Mittel 30 s, Footprint jede Minute, Zahl aufgeklappter Chats mit Verlauf (sichtbar im Board; aus Snapshot nicht
     messbar – per `headroom-query --agents` Zahl arbeitender Chats als Näherung, Einschränkung nennen). Bei t = 30 `sample <pid> 10`: Anteil `TranscriptScan`/`TranscriptHistoryReader`.
  4. Hover im Board: Zeiger per `osascript`/`cliclick` nicht verlässlich – nur prüfen, ob der Nutzer das später bestätigt; als „ungeprüft am Gerät“ notieren.
- **Fertig wenn:** Abschnitt E enthält Bench-Tabelle, Footprint-Differenz, 1-h-Tabelle mit Mittel/Spitze, Sample-Anteile und Urteil „erfüllt/verfehlt“ je Grenze.
- **Grenzen/Verboten:** keinen Code ändern, keine Grenze umdeuten. **Stoppsignal:** Wird eine Grenze verfehlt – Zahlen aufschreiben, **nicht** nachbessern,
  melden (E8: Entscheidung beim Nutzer; Abweichung 1: eigene Queue wäre ein neuer Schritt).
- **Risiko:** niedrig (nur messen). **Größe:** 1 Datei + Rohdaten, ≈ 35 Aufrufe, Laufzeit ≈ 80 min.

## Abnahme des Meilensteins (Konzept §10, Zeile M-Ü2)

| Kriterium | Karte |
|---|---|
| Zuerst Messkarte (Erstaufbau, Spitze, `status` bei Rechteabfrage) | M0 (vorab), K11 (Erstaufbau/Spitze am gebauten Stand) |
| `TranscriptScan` nur Struktur, Riesenzeile, kaputte Zeile, `"model"` in Werkzeug-Eingabe | K1 |
| Modell-/Stufenwechsel, Planmodus, Abbruch, rückwärts laufende und künftige Zeit, Hintergrund-Agent-Meldung keine Eingabe | K2 |
| Erstaufbau/Zuwachs begrenzt, 10 min Halten nur Zahlen, DASH-E15/-E16 wie §9 | K3, K4 |
| Streifen (Farbe = Modell, Höhe = Stufe), Summenzeile, Liste „wer war dran“ | K5, K8 |
| Aufgabe unter der Maus | K10 (mit K7, K9) |
| Eingabetext nie gehalten, nie in Datei/Log/Socket, Schwärzung (Tests) | K7, K9, K10, `zweitblick` |
| Pflichtangaben §2a „Letzte 60 min“ und „Unter der Maus“ | K8, K10 (Snapshots) |
| Budget E8 mit Verlauf | K11 |

## Offen

1. **O2 Rechteabfrage (nicht blockierend):** M0 beobachtet nur passiv und löst selbst keine Rechteabfrage aus. Findet M0 keinen dritten `status`-Wert,
   gilt der Konzept-Default (hängende Rechteabfrage = „arbeitet“, begrenzt durch die 10-min-Schraffur). Eine echte Messung braucht den Nutzer
   (in einem Chat eine Rechteabfrage offen lassen, während M0 aufzeichnet). Findet M0 einen Wert, ist „wartet auf dich“ dafür eine **neue** Karte
   (`AgentStatus`, `combine`, `HistoryRules.live`) – nicht Teil dieses Satzes.
2. **Hauptfaden statt Queue (Abweichung 1):** Verfehlt K11 „≤ 50 ms je 10 MB“ oder die Board-Grenze, entscheidet der Nutzer (Grenze, eigene Queue als neuer
   Schritt, oder weniger Erstaufbauten je Lauf).
3. **Hover im Board am Gerät ungeprüft:** `.onContinuousHover` in einem nicht aktivierenden Panel eines inaktiven Programms ist unsicher (M-Ü1 Abweichung 8).
   Die Pflichtangaben stehen auch ohne Hover lesbar (Liste, Summenzeile); geht Hover im Board nicht, ist ein Ereignis-Monitor wie in M-Ü1 K6 eine Folgekarte.
4. **Beendete Codex-/agy-Läufe** erscheinen in „wer war dran“ nicht (keine Daten; O4). Laufende stehen als Agentenzeilen da.
