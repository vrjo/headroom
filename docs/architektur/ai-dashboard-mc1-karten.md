# M-C1 – Karten: Socket und `headroom-query`

Quelle: `docs/architektur/ai-dashboard.md` §3 (Invarianten), §4 „M-C1“ (Ziel, Abnahme, Kartenhinweise), §5;
`docs/CONCEPT-HEADROOM-NETZ.md` §2 (Transport, Datenformat V1), §5 (Pflichttests Socket);
`docs/CONCEPT-AI-DASHBOARD.md` §5 (Takt, „Messung nur auf Anfrage“); `docs/PROJECT-STATE.md` §3;
`docs/architektur/messung-ml1.md` (Footprint geschlossen 24,9 MB nach 5 min, Spitze 32,0 MB).
Stand des Codes: Commit `0bb45a8` (nach M-A1e), `swift test` → `Executed 233 tests, with 4 tests skipped and 0 failures`
(Karten ursprünglich am Stand `503a8fa` geschrieben, Abgleich am Dateiende).
Risiko: **hoch (Sicherheit)** – Risiko-Muster: Tests zuerst (K1a–K1c, rot), `zweitblick` nach jedem Diff.

## Reihenfolge

```
K1a (Protokoll-/Client-Tests, Gerüst Core, Package) ──► K2 (Protokoll + Client) ──► Z2 ──┐
K1a ──► K1b (Server-Tests, Gerüst Server) ──────────────────────────────────────────────┼──► K3 (Server) ──► Z3 ──► K4 (Anbindung) ──► Z4 ──► K5 (Bundle, Gerät, Messung) ──► Z5
K1a ──► K1c (Status-/Takt-Tests, Gerüst QueryState) ─────────────────────────────────────┘                           ▲
K1a–K1c ──► Z1 (Tests prüfen) ── muss vor K3 fertig sein ─────────────────────────────────────────────────────────────┘ (K4 braucht K1c)
```
- **Nacheinander:** K1a vor allem anderen (legt `Package.swift`, die Core-Typen und die Test-Sockethilfen an).
  K3 erst nach K1b, K2 **und** Z2 und Z1 (der Server ruft `QueryRequest.parse` und `QueryResponse.error` aus K2).
  K4 erst nach K1c und Z3. K5 erst nach Z4.
- **Parallel möglich:** K1b und K1c nach K1a (getrennte Dateien). K2 parallel zu K1b/K1c (K2: nur
  `Sources/HeadroomQueryCore/`; K1b/K1c: `Sources/Headroom/`, eigene Testdateien). Z1 (nur lesend) parallel zu K2.
- **Rechenlast:** alle Karten bauen im selben `.build` (SwiftPM sperrt). Nie zwei `swift build`/`swift test`
  gleichzeitig. Scheitert ein Build an einer Datei **außerhalb** der eigenen Karte (paralleler Kollege): diese
  Datei nicht anfassen, 2 Minuten warten, neu bauen; nach dem dritten Mal melden. K5 (`./build.sh`, 10+ min
  Messung) läuft allein.
- **Schnitt:** „K1 nur Tests“ aus dem Plan ist in **K1a/K1b/K1c** geteilt (je ≤ 5 Dateien, je ein Durchgang).
  Jede K1-Karte legt zusätzlich ein Gerüst ohne Logik an, damit alles baut und die neuen Tests **rot** laufen.
- **Zwischenstände (gewollt):** nach K1a rot nur `QueryProtocolTests`; nach K1b zusätzlich `QueryServerTests`;
  nach K1c zusätzlich `QueryStateTests` und die drei neuen Tests in `AgentSamplerTests`. Nach K2 grün
  `QueryProtocolTests`; nach K3 grün `QueryServerTests` (der Server läuft aber noch nirgends); nach K4 alles grün,
  die App öffnet den Socket; nach K5 liegt `headroom-query` im Bundle.
- **K1d (Fix-Karte nach Z1, nur Tests, Befunde in `ai-dashboard-mc1-z1.md`):** Tests umgesetzt; Folge: `QueryProtocolTests` 28 → 30
  (neu `testRunDripAnswerHitsTotalDeadline`, `testRunStopsReadingAtResponseLimit`), `QueryServerTests` 22 → 27 (neu
  `testSeveralSilentClientsDelayIsBounded`, `testStopWithOpenConnections`, `testSinceFollowsInjectedClock`,
  `testDirectoryModeRule`, `testForeignOwnerIsRefused`); `QueryTestSockets.swift`: `exchange(…, halfClose:)`,
  `TestSocketServer.Reply` um `.drip` und `.flood`; `testRemoteReportWithoutTranscripts` neu aufgesetzt (gleiche Zahl).
  Gleiche Rotlage: erst K3/K4 machen die Server-/State-/Sampler-Tests grün; K2 hält die Protokoll-Tests grün.
- **Zahlen:** neu 30 + 27 + 14 + 3 = **74 Tests** (233 + 74 = **307**; vor K1d 28 + 22 + 14 + 3 = 67, 300).
  Nach K4: `Executed 307 tests, with 4 tests skipped and 0 failures`.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Fest (Plan M-C1, NETZ §2/§5):** Socket-Datei Rechte **0600**, Besitzer = eigener Nutzer; Anfrage
  **≤ 4096 Bytes** inklusive abschließendem `\n`; **nur lesend** (die Anfrage kennt nur `v`, `agents`, `since`;
  keine Anfrage ändert etwas außer dem Zeitstempel „Agenten gefragt“); **kein Netzwerk-Port**: nur `AF_UNIX`.
  Verboten in `Sources/`: `AF_INET`, `AF_INET6`, `PF_INET`, `URLSession`, `NWListener`, `NWConnection`,
  `CFSocket`, `getaddrinfo`. PROJECT-STATE §3 „The app contains no networking code at all“ steht im README und
  bleibt wahr. Bei Bedarf an einem Netzwerk-Port oder an einer Abweichung vom Format V1 → **anhalten, melden**.
- **Format V1 (NETZ §2) genau:** Schlüssel nie umbenennen oder umdeuten; `cpuPct` bleibt roh (100 = ein Kern);
  fehlende Werte als `null` – **jeder** Schlüssel der Antwort steht immer drin.
- **Nicht anfassen:** `Sources/Headroom/ProcessScanner.swift`, `Notifier.swift`, `LeftRunningQuit.swift`,
  `AgentClassifier.classify`, `AgentTranscript.swift`, `AgentSessions.swift`, `AgentWork.swift`, `AgentLoad.swift`,
  `AgentsLayout.swift`, in `AgentSampler.swift` alles außer den in K1c/K4 genannten Stellen (`measure`, `countAgents`,
  `annotate`, `attachLoad`, `dropTranscripts` bleiben), der Abschnitt `// MARK: Beenden`
  in `MonitorModel.swift`, alle Oberflächen-Dateien (`*View.swift`, `MenuBar*.swift`, `TransientPanel.swift`,
  `FloatingWindow.swift`, `SharedViews.swift`), `Sources/HeadroomChargeDaemon/`, `Sources/ChargeLimitShared/`,
  `Codex Image *.png`, `docs/` (Ausnahme K5: `docs/architektur/messung-mc1.md`). Nichts committen.
- **Tests aus K1a–K1d sind fest.** Spätere Karten ändern `QueryProtocolTests.swift`, `QueryServerTests.swift`,
  `QueryStateTests.swift`, `QueryTestSockets.swift` und die drei K1c-Tests in `AgentSamplerTests.swift` **nicht**.
  Hält eine Karte einen Test für falsch: nicht ändern, melden (Test, Sollwert, Begründung).
- **Nie löschen** (PROJECT-STATE §3 Safety, Plan §3): Der Server entfernt **nur** einen verwaisten Socket
  (`S_ISSOCK`, eigener Nutzer, niemand hört) und beim Beenden **nur** den eigenen (gleiches `st_dev`/`st_ino`
  wie beim Anlegen, dazu `S_ISSOCK` und eigener Nutzer). Reguläre Dateien, Symlinks, Ordner am Pfad bleiben unberührt. Tests löschen nur ihren eigenen
  Temp-Ordner.
- **Kein Protokoll von Inhalten:** Anfrage- und Antwortbytes nie loggen (`print`, `NSLog`, `os_log`), nie in
  Fehlermeldungen von Tests. Erlaubt ist ein `NSLog` mit dem `StartResult` beim Start.
- **Externe Prozesse:** keiner. Server und Client starten keinen `Process`, keine Shell.
- **Leicht (M-L1: 24,9 MB geschlossen, Ziel ≤ 30 MB):** Der Server hat keinen Timer und pollt nicht; im Leerlauf
  hält er einen Deskriptor und eine `DispatchSource`. JSON wird nur bei einer Anfrage erzeugt, nie auf Vorrat.
  Die Agentenliste hält `QueryState` nur, solange ein Fernrechner sie in den letzten 30 s verlangt hat.
- **E15 bleibt:** Für Fernanfragen werden **keine** Transkripte gelesen (kein `annotate`, kein `attachLoad`, kein
  Agent-Transkript); Transkripte nur bei offenem Dashboard wie bisher. Die billige Agentenzählung (`countAgents`,
  E23) läuft wie in jedem Lauf mit – sie liest keine Transkript-Inhalte.
- **E21 und Format V1:** Aus `AgentChat` gehen **nur** die Felder aus „Abbildung (fest)“ in `QueryAgent`. Nie
  übernommen: `subagents` (samt `SubagentInfo.description`, E21 – nie über Socket), `model`/`effort` (`ModelInfo`),
  `runningAgents`, `activity`, `role`, `childCPUPercent`, `AgentReport.load`. Format V1 wird in M-C1 **nicht**
  erweitert (Plan M-C1 nennt kein Modell-/Agentenfeld; siehe Offen O11). `QueryState` hält nur `QueryAgent`/`QueryApp`,
  nie einen `AgentReport`.
- **Texte aus fremden Quellen** (Titel, Projektname, Hostname) nur über `AgentText.clean` (60 Zeichen, ohne
  Steuerzeichen).
- **Hauptfaden-Grenze:** Der Server-Faden fasst `MonitorModel` nie an; er sieht nur `QueryState` (mit `NSLock`).
- **Swift 5.9-Sprachmodus:** keine nachgestellten Kommas in Argumentlisten, kein `if`/`switch` als Ausdruck, keine
  Swift-6-Mittel. Tests nie mit `UserDefaults.standard`, nie `MonitorModel.shared`.
- **Testsockets:** `sun_path` fasst 104 Bytes. Tests legen Sockets nur in `makeShortSocketDirectory()`
  (`/private/tmp/hq-<8 Hex>`, Rechte 0700, Teardown löscht) an, nie unter `FileManager.default.temporaryDirectory`
  (zu lang) und nie unter `~/Library`. Jeder Test stoppt seinen Server im Teardown.
- App-/CLI-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*).
- Testlauf im Repo-Wurzelordner, Pfad in Anführungszeichen: `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && …`.
- **Nach jedem Diff `zweitblick`** (Abschnitte Z1–Z5). Hoher Befund → Fix-Karte vor der nächsten Karte,
  zweimal hoch → Plan neu (Plan §5).

## Vertrag (gilt für K1a–K5 – Namen und Signaturen genau so)

**`Package.swift`** (K1a): neues Ziel `.target(name: "HeadroomQueryCore", path: "Sources/HeadroomQueryCore")`
(nur Foundation, kein AppKit, kein `ProcessCore`); neues `.executableTarget(name: "HeadroomQuery", dependencies:
["HeadroomQueryCore"], path: "Sources/HeadroomQuery")`; `"HeadroomQueryCore"` zusätzlich in den `dependencies` von
`Headroom` und `HeadroomTests`. Kommentar wie bei `ChargeLimitShared`: warum ein eigenes Ziel (Client ohne AppKit,
Typen geteilt mit Headroom und später M-N1).

**`Sources/HeadroomQueryCore/QueryProtocol.swift`** (K1a Gerüst, K2 Inhalt), alles `public`:
```swift
public enum QueryLimits {
    public static let version = 1
    public static let maxRequestBytes = 4096            // inklusive "\n"
    public static let maxResponseBytes = 2 * 1024 * 1024
    public static let maxAgents = 200
    public static let sinceFutureSlack: Int64 = 5       // since > now + 5 → bad-since
    public static let maxPathBytes = 103                // sun_path 104 inkl. NUL
    public static let clientTimeout: TimeInterval = 5
    public static let serverDeadline: TimeInterval = 2  // je Verbindung, gesamt
    public static let agentsDemandWindow: TimeInterval = 30
}
public enum QueryExit {
    public static let ok: Int32 = 0          // Antwort ausgegeben
    public static let failed: Int32 = 1      // Fehlerantwort, kaputte/übergroße/leere Antwort, Zeitlimit, fremde Datei
    public static let usage: Int32 = 2       // Aufruf falsch, nichts gesendet
    public static let notRunning: Int32 = 3  // kein Socket oder niemand hört (NETZ §2)
}
public enum QueryPaths {
    /// <home>/Library/Application Support/Headroom/collector.sock (NETZ §2)
    public static func defaultSocket(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String
}
public enum QueryError: String, Error, Equatable, CaseIterable {
    case tooLarge = "too-large", notJSON = "not-json", badVersion = "bad-version"
    case badSince = "bad-since", badAgents = "bad-agents"
}
public struct QueryRequest: Equatable {
    public var agents: Bool
    public var since: Int64?
    public init(agents: Bool = false, since: Int64? = nil)
    /// `{"agents":<bool>,"since":<int>,"v":1}\n`; `since` fehlt, wenn nil.
    public func encoded() -> Data
    public static func parse(_ data: Data, now: Int64) -> Result<QueryRequest, QueryError>
}
public struct QuerySystem: Equatable {
    public var cpuPct: Double?; public var cores: Int; public var ramUsed: UInt64; public var ramTotal: UInt64
    public var pressure: Int; public var swapUsed: UInt64; public var watts: Double?
    public init(cpuPct: Double?, cores: Int, ramUsed: UInt64, ramTotal: UInt64, pressure: Int, swapUsed: UInt64, watts: Double?)
}
public struct QueryAgent: Equatable {
    public var tool: String; public var project: String?; public var chat: String; public var status: String?
    public var ram: UInt64; public var cpuPct: Double?; public var procs: Int
    public init(tool: String, project: String?, chat: String, status: String?, ram: UInt64, cpuPct: Double?, procs: Int)
}
public struct QueryApp: Equatable {
    public var name: String; public var ram: UInt64; public var cpuPct: Double?
    public init(name: String, ram: UInt64, cpuPct: Double?)
}
public struct QueryResponse: Equatable {
    public var host: String; public var at: Int64; public var system: QuerySystem?
    public var agents: [QueryAgent]?; public var apps: [QueryApp]?
    public init(host: String, at: Int64, system: QuerySystem?, agents: [QueryAgent]?, apps: [QueryApp]?)
    /// Ein JSON-Objekt + "\n". Schlüssel immer alle: v, host, os ("macos"), at, system, agents, apps,
    /// history (null), projectHistory (null). Nicht-endliche Zahlen → null. Sortierte Schlüssel.
    public func encoded() -> Data
    /// `{"error":"<rawValue>","v":1}\n`
    public static func error(_ error: QueryError) -> Data
}
public enum QueryClient {
    public struct Outcome: Equatable { public var stdout: Data; public var stderr: String; public var exitCode: Int32 }
    /// Argumente ohne argv[0]. nil = Aufruf falsch.
    public static func parseArguments(_ arguments: [String]) -> QueryRequest?
    public static func run(arguments: [String], socketPath: String,
                           timeout: TimeInterval = QueryLimits.clientTimeout) -> Outcome
}
```
K2 darf `QueryClient` in eine eigene Datei `Sources/HeadroomQueryCore/QueryClient.swift` verschieben (gleiche
Signaturen). Interne Hilfen (`private`/`internal`) frei.

**`Sources/HeadroomQuery/main.swift`** (K1a, fertig, ändert sich nicht):
```swift
import Foundation
import HeadroomQueryCore

// Nur Socket → stdout (NETZ §2). Logik und Grenzen stehen in HeadroomQueryCore, damit sie testbar sind.
let outcome = QueryClient.run(arguments: Array(CommandLine.arguments.dropFirst()),
                              socketPath: QueryPaths.defaultSocket())
FileHandle.standardOutput.write(outcome.stdout)
if !outcome.stderr.isEmpty { FileHandle.standardError.write(Data((outcome.stderr + "\n").utf8)) }
exit(outcome.exitCode)
```

**`Sources/Headroom/QueryServer.swift`** (K1b Gerüst, K3 Inhalt; `import Foundation`, `import HeadroomQueryCore`):
```swift
final class QueryServer {
    enum StartResult: Equatable {
        case serving, pathTooLong, unsafeDirectory, pathOccupied, otherServerRunning, failed(Int32)
    }
    static let backlog: Int32 = 16
    init(socketPath: String,
         ownUID: uid_t = getuid(),
         peerUID: @escaping (Int32) -> uid_t? = QueryServer.peerUID(of:),
         now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970) },
         respond: @escaping (QueryRequest) -> Data)
    func start() -> StartResult      // idempotent: läuft er schon → .serving
    func stop()                      // idempotent
    static func peerUID(of descriptor: Int32) -> uid_t?   // getpeereid
}
```
`respond` läuft auf der Server-Queue (`DispatchQueue(label: "com.headroom.query", qos: .utility)`, seriell).
**Ordner-Regel (Z1 Befund 9, gilt für `start()`):** Der Elternordner des Sockets gehört dem Nutzer (`st_uid == ownUID`) und
ist weder gruppen- noch welt-schreibbar (`mode & 0o022 == 0`); es zählt **nicht** „genau 0700“. 0700 und 0755 → `.serving`
(der vorhandene `~/Library/Application Support/Headroom/` hat 0755 und muss funktionieren); 0770/0775/0777, fremder
Besitzer oder Symlink → `.unsafeDirectory`. Ein fehlender letzter Ordner wird mit 0700 angelegt. Der Socket selbst
bleibt 0600.
**Verbindungs-Grenze (Z1 Befund 10):** Verbindungen werden **nacheinander** bedient, je höchstens `serverDeadline` (2 s)
ab `accept`; bis zu `backlog` (16) können gleichzeitig warten. Drei stumme Clients verzögern eine gültige Anfrage
daher um höchstens ~6 s (Test: ≤ 8 s); der Server ist nicht parallel und braucht es nicht (eine Anfrage je Sekunde
und Fernrechner).

**`Sources/Headroom/QueryState.swift`** (K1c Gerüst, K4 Inhalt; `import Foundation`, `import HeadroomQueryCore`):
```swift
final class QueryState {
    init(host: String = QueryState.localHostName(), clock: @escaping () -> Date = Date.init)
    static func localHostName() -> String          // gethostname, bis zum ersten ".", AgentText.clean, leer → "mac"
    func setDemandHandler(_ handler: @escaping () -> Void)
    func update(system: QuerySystem?)
    func update(agents: [QueryAgent]?, apps: [QueryApp]?)
    var hasAgents: Bool { get }
    func agentsDemanded(now: Date) -> Bool          // letzte agents-Anfrage < agentsDemandWindow her
    /// Notiert bei request.agents den Bedarf (vor dem Bauen) und ruft danach den Handler – außerhalb des Locks.
    func response(for request: QueryRequest) -> Data
    static func system(sample: MemorySample, cpu: CPUSampler.Reading, cores: Int) -> QuerySystem
    static func agents(report: AgentReport) -> (agents: [QueryAgent], apps: [QueryApp])
}
```
Abbildung (fest): `cpuPct` System = `cpu.measured ? cpu.usagePercent * Double(cores) / 100 : nil` (roh wie `top`);
`ramUsed` = `sample.used` (PROJECT-STATE §3: total − free − file-backed); `ramTotal` = `sample.total`;
`pressure` = `sample.level.rawValue` (1/2/4); `swapUsed` = `sample.swapUsed`; `watts` = `sample.watts`.
Agenten: nur `kind == .chat(tool)` (keine „left running“, siehe Offen O3), Reihenfolge des Berichts, höchstens
`maxAgents`; `tool` = `AgentTool.rawValue`; `project` = `AgentText.clean(project.name)` oder nil; `chat` =
`AgentText.clean(title)`; `status` = `status?.rawValue`; `ram` = `footprint`; `cpuPct` = `report.cpuMeasured ?
cpuPercent : nil`; `procs` = `memberPIDs.count`. Apps: `name`, `footprint`, `cpuPct` wie oben. Sonst nichts aus
`AgentChat`/`AgentReport` (Regel „E21 und Format V1“).

**`Sources/Headroom/AgentSampler.swift`** (K1c Gerüst, K4 Inhalt):
```swift
extension AgentCadence {   // oder im enum; die 2-Argument-Form bleibt unverändert
    static func mode(itemShown: Bool, dashboardOpen: Bool, remoteDemand: Bool) -> AgentCadence
}
// in AgentSampler (neben dem bestehenden run(keepReport:expanded:system:)):
func run(keepReport: Bool, remote: Bool, expanded: Set<String> = [], system: [SystemLoad] = [])
    -> (summary: AgentSummary, report: AgentReport?, remote: AgentReport?)
```
`remote` (Parameter) hat **keinen** Standardwert – sonst wären beide `run`-Formen bei `run(keepReport: true)`
mehrdeutig. Rückgabe `remote` = derselbe Bericht wie `report`, wenn `keepReport`; sonst der **unannotierte** Bericht
(ohne Transkripte: `subagents` leer, `model`/`activity`/`role` nil, `load` nil; nur `runningAgents` gezählt); nil, wenn
`remote == false`. Das bestehende `run(keepReport:expanded:system:)` (Signatur und Rückgabe `(summary, report)`
unverändert, alle bisherigen Aufrufer und Tests bleiben) ruft die neue Form mit `remote: false`. `runForQuit()`
bleibt unverändert.

**`Tests/HeadroomTests/QueryTestSockets.swift`** (K1a; Hilfen für alle Query-Tests, `internal`):
```swift
extension XCTestCase {
    func makeShortSocketDirectory() throws -> String   // /private/tmp/hq-<8 Hex>, 0700, addTeardownBlock löscht
}
enum QueryTestSockets {
    /// connect, send schreiben, (closeAfterSend: sofort close ohne Lesen → Data()), sonst shutdown(SHUT_WR)
    /// und bis EOF lesen (≤ 4 MB, Zeitlimit). nil = connect fehlgeschlagen.
    static func exchange(path: String, send: Data, closeAfterSend: Bool = false, timeout: TimeInterval = 3) -> Data?
    static func connectOnly(path: String) -> Int32?       // offene Verbindung; Aufrufer schließt
    static func bindWithoutListen(path: String) throws    // verwaister Socket: bind, close, Datei bleibt
    static func openDescriptorCount() -> Int              // Einträge in /dev/fd
}
final class TestSocketServer {                           // nur für Client-Tests (K1a)
    enum Reply { case data(Data), closeImmediately, silent }
    init(path: String, reply: Reply) throws               // bind + listen; ein Hintergrundfaden nimmt **eine** Verbindung an
    var received: Data { get }                            // gelesene Anfrage (bis "\n"/EOF, ≤ 8 KB), mit Lock
    func stop()                                           // schließt alles, entfernt die Datei
}
```
Alle Sockets dort mit `SO_NOSIGPIPE`.

---

## K1a – Protokoll- und Client-Tests rot, Gerüst Core und Package

**Ziel:** Alle Sollwerte für Anfrage, Antwortformat und `headroom-query` als Tests, bevor Logik steht
(Risiko-Muster). Das Gerüst sorgt dafür, dass alles baut, die neuen Tests rot und die alten grün laufen.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts.

**Abnahme:** `swift build` → `Build complete!`; `swift test 2>&1 | grep -E "error: -\[|failed \("` nennt nur Tests
aus `QueryProtocolTests`; Stichprobe: `QueryProtocol.swift` hat keine Logik (nur Stubs); `grep -rn "temporaryDirectory\|Library" Tests/HeadroomTests/Query*` leer.

**Dateien:**
- geändert `Package.swift` – laut Vertrag (zwei Ziele, zwei Abhängigkeiten), sonst nichts.
- neu `Sources/HeadroomQueryCore/QueryProtocol.swift` – Gerüst: Konstanten, `QueryExit`, `QueryError`, alle
  Structs mit Feldern und `init` **vollständig**; Stubs: `defaultSocket` → `""`, `encoded()` → `Data()`,
  `parse` → `.failure(.notJSON)`, `error(_)` → `Data()`, `parseArguments` → nil, `run` →
  `Outcome(stdout: Data(), stderr: "", exitCode: 99)`. Kopfkommentar „Gerüst aus K1a, Inhalt in K2 (M-C1)“.
- neu `Sources/HeadroomQuery/main.swift` – fertig, Wortlaut aus dem Vertrag.
- neu `Tests/HeadroomTests/QueryTestSockets.swift` – Hilfen laut Vertrag, **voll funktionsfähig** (Testcode,
  rohe POSIX-Sockets: `socket(AF_UNIX, SOCK_STREAM, 0)`, `sockaddr_un`, `SO_RCVTIMEO`/`SO_SNDTIMEO`).
- neu `Tests/HeadroomTests/QueryProtocolTests.swift` (28 Tests, nach K1d 30; `import HeadroomQueryCore`).
- nicht anfassen: alles andere.

**Tests – `QueryProtocolTests`** (`now` = 1_800_000_000; `p(_ s: String)` = `QueryRequest.parse(Data(s.utf8), now: now)`):
1. `testParseMinimal`: `{"v":1}\n` → `.success(QueryRequest())`; `{"v":1}\n{"v":2}\n` → `.success(QueryRequest())`
   (Bytes nach dem ersten `\n` werden verworfen, Review Befund 12).
2. `testParseFull`: `{"v":1,"agents":true,"since":1799999000}` (ohne `\n`) → agents true, since 1799999000.
3. `testParseIgnoresUnknownKeys`: `{"v":1,"x":"y"}` → `.success(QueryRequest())`.
4. `testParseRejectsNotJSON`: `hello`, `[1]`, `""` (leere Data), `{"v":1`, Bytes `[0xff, 0xfe]`, 4000 × `[` (tiefe
   Schachtelung, ≤ 4096 Bytes) → je `.notJSON`, ohne Absturz (der Server-Faden hat einen kleinen Stack).
5. `testParseRejectsVersion`: `{}`, `{"v":2}`, `{"v":"1"}`, `{"v":true}` → je `.badVersion`
   (`{"v":1.0}` wird bewusst nicht geprüft: Grenzfall von `JSONSerialization`).
6. `testParseRejectsSince`: `since` = `-1`, `"5"`, `1.5`, `1e20`, `9223372036854775808`, `true`, `null`,
   `1800000006` → je `.badSince`.
7. `testParseAcceptsSinceBounds`: `0` → since 0; `1800000005` → since 1800000005.
8. `testParseRejectsAgents`: `agents` = `1`, `"true"`, `null`, `0` → je `.badAgents`; `false` → ok, agents false.
9. `testParseSizeLimit`: `{"v":1}` + Leerzeichen + `\n`, zusammen genau 4096 Bytes → `.success`; 4097 Bytes (ohne
   `\n`) → `.tooLarge`; 10 000 Bytes Müll → `.tooLarge` (Größe vor JSON).
10. `testRequestEncodedRoundTrip`: `QueryRequest(agents: true, since: 42).encoded()` endet mit `\n`, ≤ 4096 Bytes,
    `parse(…, now: 100)` → gleich; `QueryRequest().encoded()` → parse → `QueryRequest()`; `encoded()` enthält kein
    `"since"`, wenn nil.
11. `testResponseFieldsAndNulls`: Antwort host `"m4"`, at 1794776540, system (cpuPct 312.5, cores 10, ramUsed
    11811160064, ramTotal 17179869184, pressure 1, swapUsed 2147483648, watts nil), agents nil, apps nil →
    `JSONSerialization`-Objekt mit **genau** den Schlüsseln `v, host, os, at, system, agents, apps, history,
    projectHistory`; `v` 1, `os` `"macos"`, `at` 1794776540; `agents`, `apps`, `history`, `projectHistory` und
    `system.watts` sind `NSNull`; `system.cpuPct` 312.5; System-Schlüssel genau `cpuPct, cores, ramUsed, ramTotal,
    pressure, swapUsed, watts`; Daten enden mit `\n` und enthalten genau ein `\n`.
12. `testResponseAgentFields`: ein Agent (tool `"claude"`, project nil, chat `"synthetic"`, status nil, ram
    1080000000, cpuPct nil, procs 11), ein App (`"Claude"`, 1150000000, cpuPct 60.2) → Agent-Schlüssel genau
    `tool, project, chat, status, ram, cpuPct, procs`; `project`/`status`/`cpuPct` `NSNull`; `ram` als
    `NSNumber.uint64Value` 1080000000; App-Schlüssel genau `name, ram, cpuPct`.
13. `testResponseNonFiniteBecomesNull`: system cpuPct `.nan`, watts `.infinity`; Agent cpuPct `-.infinity`; App cpuPct
    `.nan` → alle `NSNull`, `encoded()` nicht leer.
14. `testResponseSystemNull`: system nil → `system` ist `NSNull`.
15. `testErrorResponse`: für jeden `QueryError.allCases`: Schlüssel genau `error, v`; `error` == rawValue; `v` 1; endet `\n`.
16. `testDefaultSocketPath`: `defaultSocket(home: URL(fileURLWithPath: "/Users/x"))` ==
    `"/Users/x/Library/Application Support/Headroom/collector.sock"`; `utf8.count` ≤ `maxPathBytes`.
17. `testArgumentsAccepted`: `[]` → `QueryRequest()`; `["--agents"]`; `["--since","123"]`; `["--agents","--since","0"]`;
    `["--since","123","--agents"]`; `["--since","999999999999"]` (12 Ziffern) → passende Requests.
18. `testArgumentsRejected`: `["--since"]`, `["--since","-1"]`, `["--since","abc"]`, `["--since","1.5"]`,
    `["--since","1234567890123"]` (13 Ziffern), `["--since","+5"]`, `["--since","٣"]` (arabische Ziffer),
    `["--since=5"]`, `["--agents","--agents"]`, `["--since","1","--since","2"]`, `["-x"]`, `["mbp"]`,
    `["--agents;rm"]`, `["--agents","-o","ProxyCommand=x"]` → je nil.
19. `testRunUsageError`: `run(["--bogus"], socketPath: "/nonexistent")` → exit 2, stdout leer, stderr enthält
    `"usage: headroom-query"`.
20. `testRunNotRunning`: Pfad im kurzen Temp-Ordner, Datei fehlt → exit 3, stdout leer.
21. `testRunStaleSocket`: `bindWithoutListen` → exit 3.
22. `testRunRejectsForeignFile`: reguläre Datei mit Inhalt `"keep"` am Pfad → exit 1; Datei unverändert.
23. `testRunRelaysAnswer`: `TestSocketServer(reply: .data({"v":1,"host":"t"}\n))`, `run(["--agents"], …)` → exit 0,
    stdout == die Bytes; `received` == `QueryRequest(agents: true).encoded()`.
24. `testRunErrorAnswer`: Antwort `{"error":"bad-since","v":1}\n` → exit 1, stdout == die Bytes.
25. `testRunOversizeAnswer`: Antwort `{"a":"` + 2 MB `x` + `"}\n` (> 2 MB) → exit 1, stdout leer.
26. `testRunNotJSONAnswer`: Antwort `hello\n` → exit 1, stdout leer.
27. `testRunTimeout`: `.silent`, `run(…, timeout: 1)` → exit 1, Dauer < 2 s.
28. `testRunEmptyAnswer`: `.closeImmediately` → exit 1, stdout leer.

**Vorbild:** `ChargeLimitShared` in `Package.swift` (eigenes Ziel mit Begründung); Testaufbau wie
`AgentSessionTests.swift` (`makeTempDirectory`, Teardown); Struct-Gerüst wie `AgentTranscript.swift` aus M-A1d K1a.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1a); `Package.swift`; `Tests/HeadroomTests/AgentSessionTests.swift` Z. 1–20.

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter QueryProtocolTests` → `Executed 28 tests`
(nach K1d: 30) mit Fehlern (rot, gewollt; mindestens 20 rot); `swift test --skip QueryProtocolTests` → `0 failures`.

**Grenzen:** Keine Logik in den Stubs. Keine Sockets unter `~/Library`. **Stoppsignal:** ein Sollwert widerspricht
einem anderen oder NETZ §2/§5, oder `HeadroomQuery` lässt sich als Ziel nicht bauen → nicht raten, melden.

**Regeln:** „Für alle Karten“, besonders „Testsockets“ und „Format V1“.

**Zweitblick nach Diff:** gemeinsam mit K1b/K1c als Z1.

**Größe:** 5 Dateien; ≤ 50 Aufrufe.

---

## K1b – Server-Tests rot, Gerüst `QueryServer`

**Ziel:** Alle Pflichttests Socket (NETZ §5) und die Angriffsfälle für den Server als Tests, bevor er existiert.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a. Parallel zu K1c und K2 möglich.

**Abnahme:** `swift build` → `Build complete!`; rot nur `QueryProtocolTests` (oder grün, falls K2 fertig),
`QueryServerTests` und – falls K1c schon gelaufen ist oder parallel läuft – `QueryStateTests` und die drei
K1c-Tests in `AgentSamplerTests` (`testCadenceRemoteDemand`, `testRemoteReportWithoutTranscripts`,
`testNoRemoteReportWhenNotAsked`); Stichprobe: Gerüst ohne Logik; jeder Test stoppt seinen Server im Teardown;
Tests 21/22 rufen das echte `QueryServer.peerUID(of:)` (kein Ersatz).

**Dateien:**
- neu `Sources/Headroom/QueryServer.swift` – Gerüst laut Vertrag: `start` → `.failed(0)`, `stop` leer,
  `peerUID(of:)` → nil. Kopfkommentar „Gerüst aus K1b, Inhalt in K3 (M-C1)“.
- neu `Tests/HeadroomTests/QueryServerTests.swift` (22 Tests, nach K1d 27: siehe „K1d“ unter Reihenfolge).
- nicht anfassen: alles andere, insbesondere `QueryTestSockets.swift` (nur benutzen).

**Tests – `QueryServerTests`** (Aufbau: `dir = try makeShortSocketDirectory()`, `path = dir + "/s.sock"`; Server mit
`now: { 1_800_000_000 }`, `respond` liefert `Data("{\"ok\":true}\n".utf8)` und merkt sich die Anfragen hinter einem
Lock; `peerUID` als veränderbare Closure; Teardown `server.stop()`):
1. `testStartCreatesSocket0600`: `.serving`; `lstat`: `S_ISSOCK`, `st_mode & 0o777 == 0o600`, `st_uid == getuid()`.
2. `testCreatesMissingDirectory0700`: Pfad `dir + "/sub/s.sock"`, `sub` fehlt → `.serving`; `sub` hat 0o700.
3. `testValidRequestAnswered`: `exchange(Data("{\"v\":1}\n".utf8))` == respond-Daten; respond bekam `QueryRequest()`.
4. `testErrorsAnsweredAndServerContinues`: 4097 × `a` → `too-large`; `hello\n` → `not-json`; `{"v":2}\n` →
   `bad-version`; `{"v":1,"since":-1}\n` und `{"v":1,"since":1800003600}\n` → `bad-since`; `{"v":1,"agents":1}\n` →
   `bad-agents` (Antwort per `JSONSerialization`, Schlüssel `error`); respond **nie** gerufen; danach gültige
   Anfrage beantwortet.
5. `testForeignPeerRejected`: `peerUID` → `getuid() + 1`: `exchange` liefert leere Data, respond nicht gerufen;
   danach `peerUID` → `getuid()`: gültige Anfrage beantwortet.
6. `testUnknownPeerRejected`: `peerUID` → nil: leere Data.
7. `testSilentClientDoesNotBlock`: `connectOnly` (offen, sendet nichts); zweiter Client gültig → Antwort in ≤ 3 s.
8. `testDripClientIsCut`: Client sendet je 0,4 s ein Byte von `{"v":1}` ohne `\n`, bis zu 4 s lang → Server schließt
   vor 2,6 s (Lesen liefert 0 oder Schreiben scheitert); nächster Client beantwortet.
9. `testClientGoneBeforeAnswer`: respond liefert 1 MB; Client sendet gültig und schließt sofort
   (`closeAfterSend: true`) → Testprozess lebt (kein SIGPIPE), nächster Client beantwortet.
10. `testManySequentialRequests`: 200 Anfragen abwechselnd gültig / `x\n` → alle richtig beantwortet.
11. `testParallelClients`: 8 gleichzeitige gültige Clients (`DispatchQueue.concurrentPerform`) → alle beantwortet.
12. `testNoDescriptorLeak`: `openDescriptorCount()` vor `start`; 50 gemischte Austausche (gültig, kaputt,
    Fremd-Peer); nach `stop()` gleiche Zahl – nachgezählt mit Frist ≤ 2 s (alle 50 ms zählen, bis gleich oder Frist
    um), weil der Cancel-Handler den Deskriptor auf der Server-Queue schließt (Review Befund 3).
13. `testRefusesRegularFileAtPath`: Datei mit `"keep"` am Pfad → `.pathOccupied`; Datei da, Inhalt `"keep"`.
14. `testRefusesSymlinkAtPath`: Symlink am Pfad (Ziel `dir + "/t"`) → `.pathOccupied`; Symlink noch da.
15. `testReplacesStaleSocket`: `bindWithoutListen(path)` → `.serving`, gültige Anfrage beantwortet.
16. `testOtherServerRunning`: Server A läuft; Server B gleicher Pfad → `.otherServerRunning`; A antwortet weiter.
17. `testUnsafeDirectory`: Ordner mit 0o777 → `.unsafeDirectory`; Elternordner als Symlink auf einen echten Ordner
    → `.unsafeDirectory`; in beiden Fällen keine Datei angelegt.
18. `testPathTooLong`: Pfad mit 120 Bytes → `.pathTooLong`, nichts angelegt.
19. `testStopRemovesOwnSocketOnly`: start, stop → Datei weg. Neu start; Socketdatei per `unlink` entfernen und
    reguläre Datei `"keep"` hinlegen; stop → reguläre Datei bleibt.
20. `testRestartAfterStop`: start, stop, stop (idempotent), start **direkt danach, ohne Warten** → `.serving`,
    Anfrage beantwortet; jedes `stop()` kehrt in ≤ 3 s zurück (Zeit messen; `stop()` wartet höchstens
    `serverDeadline` + 0,5 s auf den Cancel-Handler, Review Befund 3).
21. `testRealPeerUID` (Review Befund 1): `socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)` → `QueryServer.peerUID(of:
    fds[0]) == getuid()`; `QueryServer.peerUID(of: -1) == nil`; beide fds im `defer` schließen.
22. `testRealPeerUIDServerAnswers` (Review Befund 1): Server **ohne** `peerUID:`-Argument (Standard =
    `QueryServer.peerUID(of:)`), sonst wie oben → `.serving`; `exchange(Data("{\"v\":1}\n".utf8))` == respond-Daten.

**Vorbild:** `AgentSessionTests.testSymlinkAndFifoAreNotRead` (Symlink-/Sonderdatei-Fälle mit Zeitgrenze).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1b); `Tests/HeadroomTests/QueryTestSockets.swift`;
`Sources/HeadroomQueryCore/QueryProtocol.swift` (nur Signaturen).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter QueryServerTests` → `Executed 22 tests`
(nach K1d: 27) mit Fehlern (rot, gewollt; Tests 21 und 22 sind rot, weil das Gerüst nil bzw. `.failed(0)` liefert);
`swift test --skip QueryServerTests --skip QueryProtocolTests --skip QueryStateTests --skip AgentSamplerTests` →
`0 failures` (K1c läuft ggf. parallel; dessen rote Tests sind dort gewollt, Review Befund 4).

**Grenzen:** Keine Logik im Gerüst. Kein Test darf hängen: jeder Wartevorgang hat ein Zeitlimit ≤ 5 s.
**Stoppsignal:** Ein Fall lässt sich ohne echten zweiten Nutzer nicht prüfen außer über `peerUID` → so lassen
(Gerätetest beim Nutzer, siehe „Nutzer prüft am Gerät“); das echte `getpeereid` decken Tests 21/22 ab. Andere
Unklarheit → melden.

**Regeln:** „Für alle Karten“, besonders „Testsockets“, „Nie löschen“.

**Zweitblick nach Diff:** Z1 (mit K1a/K1c).

**Größe:** 2 Dateien; ≤ 45 Aufrufe.

---

## K1c – Status-, Takt- und Sampler-Tests rot, Gerüst `QueryState`

**Ziel:** Sollwerte für Abbildung (System, Agenten), Bedarf „30 s“, Takt mit Fernbedarf und „keine Transkripte
für Fern“ (E15) als Tests.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a. Parallel zu K1b und K2 möglich.

**Abnahme:** `swift build` → `Build complete!`; rot nur Query-Tests und die drei neuen `AgentSamplerTests`;
Stichprobe: bestehende Tests in `AgentSamplerTests.swift` unverändert (`git diff` zeigt nur Zusätze am Ende).

**Dateien:**
- neu `Sources/Headroom/QueryState.swift` – Gerüst laut Vertrag: `localHostName` → `""`, `update`/`setDemandHandler`
  leer, `hasAgents` → false, `agentsDemanded` → false, `response` → `Data()`, `system(…)` →
  `QuerySystem(cpuPct: nil, cores: 0, ramUsed: 0, ramTotal: 0, pressure: 0, swapUsed: 0, watts: nil)`, `agents(…)` → `([], [])`.
- geändert `Sources/Headroom/AgentSampler.swift` – nur Gerüst: `AgentCadence.mode(itemShown:dashboardOpen:remoteDemand:)`
  → `.off`; `run(keepReport:remote:expanded:system:)` → `(r.summary, r.report, nil)` mit
  `r = run(keepReport: keepReport, expanded: expanded, system: system)`. Das bestehende `run(keepReport:expanded:system:)`
  bleibt im Gerüst unverändert (erst K4 dreht die Aufrufrichtung).
- neu `Tests/HeadroomTests/QueryStateTests.swift` (14 Tests).
- geändert `Tests/HeadroomTests/AgentSamplerTests.swift` – drei Tests **am Ende** anhängen, sonst nichts.

**Tests – `QueryStateTests`** (Uhr als veränderbare Closure, `t0 = Date(timeIntervalSince1970: 1_800_000_000)`;
`MemorySample(time:total:appMemory:wired:compressed:cachedFiles:free:fileBacked:swapTotal:swapUsed:swapRate:level:)`;
`var cpu = CPUSampler.Reading()`; `AgentChat` wie Helfer `chat(…)` in `AgentsLayoutTests.swift` Z. 7–13 (Pflicht-`init`
mit `id, kind, project, title, status, rootPID, rootStartMicroseconds, memberPIDs, footprint, cpuPercent`; `model`,
`runningAgents`, `subagents` danach als `var` setzen), `GiB = 1 << 30`):
1. `testSystemMapping`: total 16 GiB, free 2 GiB, fileBacked 3 GiB, swapUsed 1 GiB, level `.warning`, `watts` 18.4;
   cpu `usagePercent` 31.25, `measured` true; cores 10 → cpuPct 312.5, cores 10, ramUsed 11 GiB, ramTotal 16 GiB,
   pressure 2, swapUsed 1 GiB, watts 18.4.
2. `testSystemUnmeasured`: `measured` false, `watts` nil → cpuPct nil, watts nil.
3. `testAgentsMapping`: Chats [claude, busy, Projekt `"Shooter"`, Titel `"Physics tuning"`, members [1,2,3],
   footprint 1080000000, cpu 25.1; codex, status nil, ohne Projekt, Titel `"syn\u{0007}thetic"`; leftRunning], App
   `"Claude"`, `cpuMeasured` true → 2 Agenten in Reihenfolge: (`"claude"`, `"Shooter"`, `"Physics tuning"`,
   `"busy"`, 1080000000, 25.1, 3), (`"codex"`, nil, `"synthetic"`, nil, …); 1 App mit Name, ram, cpuPct.
4. `testAgentsUnmeasuredCPU`: `cpuMeasured` false → cpuPct aller Agenten und Apps nil.
5. `testAgentsCap`: 250 Chats mit Titeln `"c0"` … `"c249"` → 200 Agenten, deren `chat` der Reihe nach `"c0"` …
   `"c199"` ist (`QueryAgent` hat keine id, Review Befund 11).
6. `testDemandWindow`: frisch → `agentsDemanded(t0)` false; `response(for: QueryRequest(agents: true))` bei t0 →
   `agentsDemanded(t0 + 29.9)` true, `(t0 + 30.1)` false; `response(for: QueryRequest())` notiert nichts.
7. `testDemandHandlerOnlyForAgents`: Zähler-Handler; agents false → 0; agents true zweimal → 2.
8. `testResponseContent`: host `"m4"`; `update(system:)`, `update(agents: [a], apps: [])`; `response(QueryRequest())`
   → `agents`/`apps` `NSNull`, `system` Objekt, `at` == 1800000000, `host` `"m4"`; `response(agents: true)` →
   `agents` Array mit 1 Eintrag, `apps` leeres Array.
9. `testResponseBeforeMeasurement`: frisch, agents true → `system` und `agents` `NSNull`.
10. `testUpdateAgentsNilClears`: nach Werten `update(agents: nil, apps: nil)` → `agents` `NSNull`.
11. `testHasAgents`: frisch false; nach `update(agents: [], apps: [])` true; nach nil false.
12. `testHostName`: `localHostName()` nicht leer, ohne `.`, ≤ 60 Zeichen, ohne Steuerzeichen.
13. `testConcurrentAccess`: `DispatchQueue.concurrentPerform(iterations: 1000)` mischt `update(system:)`,
    `update(agents:)`, `response(…)`, `agentsDemanded` → kein Absturz, letzte `response` ist gültiges JSON.
14. `testAgentsNeverCarryAgentDetails` (E21, M-A1e-Felder): ein Chat claude, Titel `"Physics tuning"`, mit
    `model = ModelInfo(model: "Opus 5.5", effort: "xhigh")`, `runningAgents = 2`, `subagents = [SubagentInfo(id: "a1",
    type: "umsetzer", description: "private-task-zz")]`, Bericht mit `load = nil` → `agents(report:)` liefert genau
    1 Agent mit `chat` `"Physics tuning"`; danach `update(agents:apps:)` mit dem Ergebnis, `response(for:
    QueryRequest(agents: true))` → der Agent hat genau die Schlüssel `tool, project, chat, status, ram, cpuPct, procs`,
    und der Antworttext (UTF-8) enthält weder `"private-task-zz"` noch `"umsetzer"`, `"Opus"` oder `"xhigh"`.

**Tests – Zusatz `AgentSamplerTests`** (Helfer `sampler(…)`/`process(…)` der Datei, Temp-Ordner per `makeTempDirectory`):
1. `testCadenceRemoteDemand`: `mode(false,false,true)` → `.background`; `(true,false,true)` → `.background`;
   `(true,true,true)` → `.foreground`; `(true,true,false)` → `.foreground`; `(false,false,false)` → `.off`.
2. `testRemoteReportWithoutTranscripts`: scan = ein Prozess `claude` (pid 100, ppid 1, Pfad
   `"/Users/test/.local/bin/claude"`); `run(keepReport: false, remote: true)` → `report` nil, `remote` nicht nil,
   `transcriptAccesses` 0, `transcriptReads` 0, `agentTailReads` 0, `remote?.load` nil, alle `remote?.chats` mit
   `subagents` leer und `model` nil; `remote?.chats.count` == `run(keepReport: true).report?.chats.count`
   eines zweiten Samplers mit gleichem scan.
3. `testNoRemoteReportWhenNotAsked`: `run(keepReport: false, remote: false).remote` nil;
   `run(keepReport: true, remote: false).remote` nil.

**Vorbild:** `AgentSamplerTests.testCadence` und Helfer Z. 1–32; `AgentsLayoutTests.swift` Z. 7–13 (`chat`),
Z. 15–25 (`agents`, `parent`: `runningAgents`/`subagents` setzen), Z. 32–34 (`app`).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K1c); `AgentSamplerTests.swift` Z. 1–60;
`AgentsLayoutTests.swift` Z. 1–34; `AgentSampler.swift` Z. 1–135 (Summary, Takt, Zähler, `init`, `run`);
`MemorySampler.swift` Z. 27–60, 104–140; `SystemSamplers.swift` Z. 9–26; `AgentClassifier.swift` Z. 1–64
(`AgentChat`, `AgentApp`, `AgentReport`); `AgentWork.swift` Z. 1–7, 63–68 (`ModelInfo`, `SubagentInfo`);
`AgentSessions.swift` Z. 1–30 (`AgentText`).

**Fertig wenn:** `swift build` → `Build complete!`; `swift test --filter QueryStateTests` → `Executed 14 tests` mit
Fehlern (rot); `swift test --filter AgentSamplerTests` → nur die drei neuen rot (Test 3 darf grün sein).

**Grenzen:** Keine Logik im Gerüst; bestehende Tests nicht ändern; keine echten Dateien unter `~/.claude` (nur
injizierte Temp-Ordner). **Stoppsignal:** `AgentChat`/`MemorySample` lassen sich nicht wie beschrieben bauen → melden.

**Regeln:** „Für alle Karten“, besonders „E15 bleibt“, „E21 und Format V1“, „Texte aus fremden Quellen“.

**Zweitblick nach Diff:** Z1 (mit K1a/K1b).

**Größe:** 4 Dateien; ≤ 45 Aufrufe.

---

## K2 – Protokoll und Client (`HeadroomQueryCore`)

**Ziel:** Anfrage prüfen, Antwort im Format V1 schreiben, `headroom-query` mit festen Grenzen und Exit-Codes.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1a. Parallel zu K1b/K1c/Z1.

**Abnahme:** `swift test --filter QueryProtocolTests` grün; Diff-Stichprobe: Größe wird **vor** dem JSON-Parsen
geprüft; Client setzt `SO_NOSIGPIPE` und begrenzt das Lesen auf `maxResponseBytes + 1`.

**Dateien:** geändert `Sources/HeadroomQueryCore/QueryProtocol.swift`; neu (optional, Verschiebung)
`Sources/HeadroomQueryCore/QueryClient.swift`. Nicht anfassen: `main.swift`, Tests, `Sources/Headroom/`.

**Lösung (fest):**
- `parse`: `data.count > maxRequestBytes` → `.tooLarge` (Größe der ganzen Daten); dann beim **ersten** `\n`
  abschneiden – das `\n` und alle Bytes danach werden verworfen (Review Befund 12);
  `JSONSerialization.jsonObject(with:options: [])` (ohne `.fragmentsAllowed`), kein `[String: Any]` → `.notJSON`.
  `v`: `NSNumber`, nicht Bool (`CFGetTypeID(n) == CFBooleanGetTypeID()` → falsch), nicht Gleitkomma
  (`CFNumberIsFloatType`), Wert 1 → sonst `.badVersion`. `agents`: fehlt → false, sonst nur echtes Bool (CFBoolean) →
  sonst `.badAgents`. `since`: fehlt → nil; sonst `NSNumber`, kein Bool, kein Gleitkomma, passt in `Int64`, `0 …
  now + sinceFutureSlack` → sonst `.badSince` (`null` ist kein gültiger Typ). Unbekannte Schlüssel ignorieren.
- `encoded()` der Antwort: `Encodable` mit eigenem `encode(to:)` – jeder Schlüssel per `encode`/`encodeNil`
  (nie `encodeIfPresent`), Doubles über `x.isFinite ? x : nil`; `JSONEncoder` mit `[.sortedKeys,
  .withoutEscapingSlashes]`, dann `\n` anhängen. Scheitert das Kodieren trotzdem, dieselbe Antwort mit
  `system`/`agents`/`apps` = null kodieren (das kann nicht scheitern) – keine Fehlerantwort, kein `try!`.
- `QueryRequest.encoded()`: gleicher Weg, sortierte Schlüssel, `since` fehlt bei nil.
- `parseArguments`: Liste von vorn; `--agents` höchstens einmal; `--since` höchstens einmal, Wert 1–12 ASCII-Ziffern
  (`0`–`9`, kein Vorzeichen); alles andere → nil.
- `run`: Aufruf falsch → exit 2, stderr `usage: headroom-query [--agents] [--since <unix seconds>]`.
  `lstat(socketPath)`: `ENOENT` → 3; jeder andere `lstat`-Fehler (`EACCES`, `ENOTDIR`, `ELOOP`, …) → 1
  (Review Befund 9); kein `S_ISSOCK` oder `st_uid != getuid()` → 1. `socket(AF_UNIX, SOCK_STREAM, 0)`,
  `SO_NOSIGPIPE`, `SO_SNDTIMEO`/`SO_RCVTIMEO` = Restzeit; `connect`: `ENOENT`/`ECONNREFUSED` → 3, sonst 1.
  Anfrage ganz schreiben, `shutdown(SHUT_WR)`, bis EOF lesen, Gesamtfrist `timeout` (Uhr vor jeder Runde
  prüfen) → überschritten → 1. Mehr als `maxResponseBytes` → 1, stdout leer. Leer → 1. Kein JSON-Objekt → 1,
  stdout leer. Objekt mit Schlüssel `error` → stdout = Antwort, exit 1. Sonst stdout = Antwort, exit 0.
  Deskriptor in jedem Pfad schließen (`defer`).

**Vorbild:** `SessionDirectory.read(pid:)` (`AgentSessions.swift`, Funktion `read(pid:)`: Lesegrenze + 1 Byte).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K2); `QueryProtocol.swift` (Gerüst);
`QueryProtocolTests.swift`; `QueryTestSockets.swift`; `AgentSessions.swift` Funktion `read(pid:)`.

**Fertig wenn:** `swift test --filter QueryProtocolTests` → `Executed 30 tests, with 0 failures`
(28 + die zwei K1d-Tests: tropfender Server, Lesegrenze); `swift build` →
`Build complete!`.

**Grenzen:** Keine Tests ändern; keine Grenzwerte ändern; kein `Process`, keine Shell; nichts in `Sources/Headroom/`.
**Stoppsignal:** Ein Test verlangt etwas, das dem Vertrag widerspricht → nicht raten, melden.

**Regeln:** „Für alle Karten“, besonders „Fest“, „Format V1“, „Kein Protokoll von Inhalten“.

**Zweitblick nach Diff:** Z2.

**Größe:** 2 Dateien; ≤ 45 Aufrufe.

---

## K3 – Server (`QueryServer`)

**Ziel:** Headroom kann einen Unix-Socket (0600, nur eigener Nutzer) bedienen, der jede Anfrage begrenzt, prüft und
nie hängen bleibt.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1b, K2, Z1, Z2 (ohne hohen Befund).

**Abnahme:** `swift test --filter QueryServerTests` grün; Diff-Stichprobe: `chmod` vor `listen`; `unlink` nur nach
`(st_dev, st_ino)`-, `S_ISSOCK`- und Besitzer-Vergleich bzw. nur bei verwaistem `S_ISSOCK` nach zwei Probe-`connect`;
`O_NONBLOCK` je Verbindung gelöscht; `stop()` wartet begrenzt (`serverDeadline + 0.5`); `grep -rnE "AF_INET|URLSession|NWListener|CFSocket|getaddrinfo" Sources/` leer.

**Dateien:** geändert `Sources/Headroom/QueryServer.swift`. Nicht anfassen: alles andere.

**Lösung (fest), `start()`:**
1. Pfadlänge (UTF-8) > `maxPathBytes` → `.pathTooLong`.
2. Elternordner (Regel siehe „Vertrag“, Z1 Befund 9): fehlt → **nur dieser letzte Ordner** mit 0o700 anlegen
   (`mkdir`), Großeltern muss existieren. Dann `lstat`: Ordner (kein Symlink), `st_uid == ownUID` (ein fremder `ownUID`
   → `.unsafeDirectory`), `st_mode & 0o022 == 0` → sonst `.unsafeDirectory`. **Nicht** „genau 0700“ verlangen: 0700
   und 0755 → weiter; 0770, 0775, 0777 (und jedes Gruppen-/Welt-Schreibrecht) → `.unsafeDirectory`, nichts angelegt.
3. Pfad vorhanden (`lstat`, folgt keinem Symlink): kein `S_ISSOCK` oder fremder Besitzer → `.pathOccupied` – auch ein
   Symlink auf einen verwaisten oder laufenden Socket (Link und Ziel bleiben, nie `.otherServerRunning`). Socket: Probe-`connect`;
   gelingt er → `.otherServerRunning`. `ECONNREFUSED` kann unter macOS auch „Warteschlange eines lebenden Servers
   voll“ heißen (Review Befund 8) → 100 ms warten (`usleep(100_000)`), zweiter Probe-`connect`: gelingt er →
   `.otherServerRunning`; wieder `ECONNREFUSED` → verwaist, `unlink`. Jede andere errno bei einem der beiden
   Probe-`connect` → `.failed(errno)`, **ohne** Löschen. Probe-Deskriptoren in jedem Pfad schließen.
4. `socket(AF_UNIX, SOCK_STREAM, 0)`, `FD_CLOEXEC`, `bind`, `chmod(path, 0o600)`, dann `lstat`-Prüfung (Socket, eigener
   Besitzer, Modus 0o600) – sonst schließen, eigene Datei entfernen, `.failed(errno)`. Erst danach
   `listen(backlog)`, `O_NONBLOCK`. `(st_dev, st_ino)` merken.
5. `stopping = false` (hinter dem `NSLock` des Servers), neues `DispatchSemaphore(value: 0)` für diesen Lauf;
   `DispatchSource.makeReadSource` auf der seriellen Queue; Cancel-Handler schließt den Deskriptor und ruft danach
   `semaphore.signal()`.
- **Je Ereignis:** `accept` bis `EAGAIN`; **vor jedem** `accept` `stopping` (unter Lock) prüfen – gesetzt →
  Schleife verlassen (wartende Verbindungen schließt der Kern mit dem Deskriptor; Review Befund 3). Je Verbindung:
  `FD_CLOEXEC`, `SO_NOSIGPIPE`, ausdrücklich blockierend: `accept` erbt unter macOS `O_NONBLOCK` vom lauschenden
  Socket → `let flags = fcntl(fd, F_GETFL); fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)` (Review Befund 5).
  `peerUID(fd)` ≠ `ownUID` oder nil → sofort schließen, nichts senden (auch keine `not-json`-Antwort; unter 1 s).
  Verbindungen kommen **nacheinander** dran (Verbindungs-Grenze im Vertrag: je ≤ 2 s, 16 wartend). Frist `serverDeadline` ab `accept`; vor jedem
  `read`/`write` `SO_RCVTIMEO`/`SO_SNDTIMEO` auf die Restzeit; Restzeit ≤ 0 → schließen. `EAGAIN`/`EWOULDBLOCK` beim
  blockierenden `read`/`write` = Zeitlimit abgelaufen → schließen. Lesen bis `\n`, EOF oder `maxRequestBytes + 1`
  Bytes; mehr als 4096 Bytes ohne `\n` → sofort abbrechen (`too-large` oder schließen, unter 1 s, nicht die 2 s abwarten),
  genau 4096 Bytes inklusive `\n` → beantworten. An `parse` geht nur der Teil bis einschließlich zum **ersten** `\n`; Bytes danach (auch im selben
  `read`) werden verworfen (Review Befund 12). Dann `QueryRequest.parse(…, now: now())`; Fehler →
  `QueryResponse.error(e)`, sonst `respond(request)`. Ganz schreiben (Teilschreiben fortsetzen, `EPIPE`/Zeitlimit →
  abbrechen), schließen. Kein SIGPIPE (`SO_NOSIGPIPE`), auch wenn der Testprozess `SIGPIPE` auf `SIG_DFL` hat.
- `stop()` (Review Befunde 3 und 10; Z1 Befund 8: mit offener stummer oder tropfender Verbindung kehrt es in ≤ 3 s
  zurück und der Client sieht EOF/Reset): unter Lock `stopping = true` setzen und Source/Semaphor übernehmen (nil →
  schon gestoppt, zurück: idempotent); `source.cancel()`; dann `semaphore.wait(timeout: .now() + serverDeadline +
  0.5)` – höchstens so lange, damit Beenden nie an einer laufenden Verbindung hängt (der Cancel-Handler läuft erst,
  wenn die Queue die aktuelle Verbindung fertig hat; ein Zeitablauf ist kein Fehler, der Handler schließt später).
  `stop()` wird nie auf der Server-Queue gerufen (sonst wartet es die volle Frist). Danach die Datei nur entfernen,
  wenn `lstat` dieselben `(st_dev, st_ino)` liefert **und** `S_ISSOCK` **und** `st_uid == ownUID`; sonst nichts
  löschen (auch kein fremder Socket mit anderem Inode). Ein abgewiesener Server (`.otherServerRunning`, `.pathOccupied`,
  `.unsafeDirectory`) löscht beim `stop()` nichts.
- `now`: nur die eingespeiste Uhr (`since` wird gegen `now()` geprüft, nie gegen `Date()`).
- `peerUID(of:)`: `getpeereid`; Fehler → nil.
- Speicher: Lesepuffer je Verbindung ≤ 4097 Bytes, danach frei; kein Zustand je Verbindung über das Schließen hinaus.

**Vorbild:** `SessionDirectory.read(pid:)` (`AgentSessions.swift`, `open … O_NOFOLLOW` + `fstat` + Lesegrenze) für
den vorsichtigen Umgang mit Pfaden.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K3); `QueryServer.swift` (Gerüst); `QueryServerTests.swift`;
`QueryTestSockets.swift`; `QueryProtocol.swift` (nur `parse`, `error`, `QueryLimits`).

**Fertig wenn:** `swift test --filter QueryServerTests` → `Executed 27 tests, with 0 failures`; `swift test` →
alle außer `QueryStateTests` und den drei K1c-Tests in `AgentSamplerTests` grün.

**Grenzen:** Keine Tests ändern, keine Grenzwerte ändern; kein `umask` (prozessweit, Rennen mit anderen Fäden);
kein Timer; kein Log mit Inhalten; nichts außerhalb `QueryServer.swift`. **Stoppsignal:** Ein Test lässt sich nur
grün bekommen, indem eine Sicherheitsregel fällt (Modus, Peer-Prüfung, Löschregel) → nicht raten, melden.

**Regeln:** „Für alle Karten“, besonders „Fest“, „Nie löschen“, „Leicht“.

**Zweitblick nach Diff:** Z3.

**Größe:** 1 Datei (+ Tests lesen); ≤ 45 Aufrufe.

---

## K4 – Anbindung: `QueryState`, Fernbedarf im Takt, Server im App-Leben

**Ziel:** Headroom öffnet beim Start den Socket, antwortet mit `system` und auf `--agents` mit der Agentenliste;
Agenten werden für Fernanfragen nur gemessen, solange in den letzten 30 s gefragt wurde (DASH §5).

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1c, K3, Z3 (ohne hohen Befund).

**Abnahme:** `swift test` → `Executed 307 tests, with 4 tests skipped and 0 failures`; Diff-Stichprobe: in
`MonitorModel.swift` nur die vier genannten Stellen; `tickAgents` ruft `run(keepReport:remote:expanded:system:)`; der
Server-`respond` fängt nur `QueryState` ein, nicht `MonitorModel`; `QueryState.agents(report:)` liest kein
`subagents`/`model` (E21).

**Dateien:**
- geändert `Sources/Headroom/QueryState.swift` – Inhalt laut Vertrag und „Abbildung (fest)“; Zustand hinter
  einem `NSLock`; Handler außerhalb des Locks rufen.
- geändert `Sources/Headroom/AgentSampler.swift` (467 Zeilen – nur `AgentCadence` und die beiden `run`-Formen) –
  `mode(itemShown:dashboardOpen:remoteDemand:)`: `dashboardOpen && itemShown` → `.foreground`, sonst
  `itemShown || remoteDemand` → `.background`, sonst `.off`; die 2-Argument-Form bleibt unverändert.
  `run(keepReport:remote:expanded:system:)`: `let result = measure(keepReport: keepReport, expanded: expanded,
  system: system)` einmal; Rückgabe `(result.0, keepReport ? result.1 : nil, remote ? result.1 : nil)` (bei
  `keepReport` false ist der Bericht unannotiert, weil `measure` dann nicht `annotate`/`attachLoad` ruft).
  `run(keepReport:expanded:system:)` ruft die neue Form mit `remote: false` und gibt `(summary, report)` zurück.
  `measure`, `countAgents`, `runForQuit`, `stop`, `dropTranscripts` unverändert.
- geändert `Sources/Headroom/MonitorModel.swift` (1 531 Zeilen – nur diese Anker):
  a) `// MARK: Innereien`: `let queryState = QueryState()`.
  b) `start()`: am Anfang `queryState.setDemandHandler { [weak self] in guard let self else { return }; Task {
     @MainActor in self.remoteAgentsDemanded() } }` – erst binden, dann übergeben, wie beim `pressureTimer` in
     `start()` (dort steht, warum `self?` direkt im Task unter Swift 5.9 ein Fehler ist; Review Befund 2).
  c) `tickPressure()`: direkt nach `sample = fresh`: `queryState.update(system: QueryState.system(sample: fresh,
     cpu: cpuReading, cores: ProcessInfo.processInfo.processorCount))`.
  d) `// MARK: Agenten`:
     - `updateAgentCadence()`: `mode(itemShown: showAIItem, dashboardOpen: agentsDashboardOpen, remoteDemand:
       queryState.agentsDemanded(now: Date()))`; im Zweig „aus“ (nach `applyAgents(summary: nil, report: nil)`)
       zusätzlich `queryState.update(agents: nil, apps: nil)`. Sonst unverändert (Timer `.common`, `previous == .off`
       → `tickAgents()`).
     - `tickAgents()`: ganz am Anfang `let wasOff = agentCadence == .off; updateAgentCadence(); if wasOff { return }`
       (war der Takt aus, hat `updateAgentCadence` beim Anschalten schon gemessen bzw. bleibt er aus – kein doppelter
       Lauf); danach der bestehende Rumpf: `guard let agentSampler`, Scharfschaltungs-Prüfung und `system`-Auswahl
       unverändert; `let remote = queryState.agentsDemanded(now: Date())`;
       `let result = agentSampler.run(keepReport: agentsDashboardOpen && showAIItem, remote: remote, expanded:
       expandedAgentChats, system: system)`; `applyAgents(summary: result.summary, report: result.report)`
       unverändert; dann `if let fresh = result.remote { let mapped = QueryState.agents(report: fresh);
       queryState.update(agents: mapped.agents, apps: mapped.apps) } else { queryState.update(agents: nil, apps: nil) }`.
       `keepReport` ist `agentsDashboardOpen && showAIItem` (= Takt `.foreground`): Hält nur der Fernbedarf den Takt
       wach (AI-Item aus), liest auch ein offenes Dashboard keine Transkripte – wie bisher, als der Takt dann aus war (E15).
     - Neu `func remoteAgentsDemanded()`: `let wasOff = agentCadence == .off; updateAgentCadence();
       if !wasOff && !queryState.hasAgents { tickAgents() }`.
- geändert `Sources/Headroom/HeadroomApp.swift` – `applicationDidFinishLaunching`: nach `let model =
  MonitorModel.shared` (die Wartezeit auf ältere Instanzen ist dann vorbei) `startQueryServer(state:
  model.queryState)`: `private(set) static var queryServer: QueryServer?`; Server mit
  `QueryPaths.defaultSocket()` und `respond: { state.response(for: $0) }`; Ergebnis per `NSLog("Headroom query
  socket: %@", "\(result)")`; bei `.otherServerRunning` bis zu 3 Versuche im Abstand von 2 s
  (`DispatchQueue.main.asyncAfter`). `applicationWillTerminate`: `Self.queryServer?.stop()` **nach**
  `flushPersistence()`.
- nicht anfassen: `applyAgents` (setzt `agentGroups` und `menuBar.aiWorking` – bleibt so; bei verstecktem AI-Item
  zeigt die Menüleiste nichts, `setItem(…, visible: showAIItem)`), `agentsDashboardOpened/Closed` (außer dass sie
  `updateAgentCadence` weiter rufen), `toggleAgentChat`, `// MARK: Beenden`, `quitLeftRunning`, `runForQuit`, alle
  Ansichten.

**Vorbild:** `updateAgentCadence`/`tickAgents` (`MonitorModel.swift`, `// MARK: Agenten`) für Takt und Freigabe;
`AgentSummary` für „nur behalten, was gebraucht wird“.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K4); `QueryState.swift`; `QueryStateTests.swift`;
`AgentSampler.swift` Z. 1–245 (Summary, Takt, `run`, `measure`, `stop`, `dropTranscripts`); `AgentClassifier.swift`
Z. 8–64; `MonitorModel.swift` Z. 179–265, 432–470, 586–680, 1004–1154; `HeadroomApp.swift` ganz (121);
`QueryProtocol.swift` (nur Typen).

**Fertig wenn:** `swift test --filter QueryStateTests` → `Executed 14 tests, with 0 failures`;
`swift test --filter AgentSamplerTests` → `Executed 11 tests, with 0 failures`; `swift test` → `Executed 307 tests,
with 4 tests skipped and 0 failures`; `swift build -c release` → `Build complete!`.

**Grenzen:** Keine Tests ändern; Takt-Zahlen (15/5/3 s) und `AgentCadence.interval/tolerance` unverändert; keine
Transkripte für Fern; keine Oberfläche, keine Einstellung. **Stoppsignal:** Swift verlangt für den Server-Zugriff
eine Änderung an der Actor-Isolation von `MonitorModel` (`@MainActor`) → nicht umbauen, melden. Der Takt würde ohne
Fernbedarf je laufen, obwohl das AI-Item aus ist → melden.

**Regeln:** „Für alle Karten“, besonders „Hauptfaden-Grenze“, „E15 bleibt“, „E21 und Format V1“, „Leicht“.

**Zweitblick nach Diff:** Z4.

**Größe:** 4 Dateien; ≤ 50 Aufrufe.

---

## K5 – Bundle, Gerätecheck, Speichermessung

**Ziel:** `headroom-query` liegt signiert im Bundle; das echte Programm antwortet richtig, öffnet keinen
Netzwerk-Port, und der Socket kostet belegt keinen Speicher über der M-L1-Grundlinie.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** Z4 (ohne hohen Befund). Läuft allein (Build + 10 min Messung).

**Abnahme:** `docs/architektur/messung-mc1.md` lesen (Tabelle, alle Prüfpunkte mit Ergebnis); `git diff build.sh`.

**Dateien:**
- geändert `build.sh`: nach dem Kopieren des Daemons `cp .build/release/HeadroomQuery
  "$APP/Contents/MacOS/headroom-query"`; signieren **vor** `Headroom` und dem Bundle (`codesign --force --sign -
  "$APP/Contents/MacOS/headroom-query"`), Kommentar Deutsch (warum im Bundle: fester Pfad für SSH, NETZ §2).
- neu `docs/architektur/messung-mc1.md` (Ergebnisse).
- nicht anfassen: alles andere.

**Schritte (fest):**
1. `./build.sh` → Exit 0. Laufendes Headroom per `osascript -e 'quit app "Headroom"'` beenden, neues per
   `open "/Users/gab/Documents/LLM/Ram Monitor Mac/Headroom.app"`; PID per `pgrep -x Headroom`.
2. `ls -l "$HOME/Library/Application Support/Headroom/collector.sock"` → beginnt mit `srw-------`.
3. `Q="./Headroom.app/Contents/MacOS/headroom-query"`: `$Q; echo $?` → JSON mit `system`, `agents` null, Exit 0.
   `$Q --agents`, 3 s warten, `$Q --agents` → zweites `agents` ist ein Array. Ausgabe **nicht** ins Protokoll
   kopieren (Chat-Titel sind privat) – nur Schlüssel und Anzahl notieren.
4. `$Q --since -1; echo $?` → 2. `$Q --since 99999999999; echo $?` → 1, Antwort `bad-since`.
   `head -c 5000 /dev/zero | tr '\0' 'x' | nc -U "$HOME/Library/Application Support/Headroom/collector.sock"` →
   `too-large`; danach `$Q` wieder Exit 0.
5. `lsof -nP -a -p <pid> -i` → keine Zeile. `grep -rnE "AF_INET|AF_INET6|URLSession|NWListener|NWConnection|CFSocket|getaddrinfo" Sources/` → leer.
6. Speicher: 5 min ohne Anfragen warten, `scripts/measure-ml1.sh <pid> docs/architektur/messung-mc1 t5min`;
   dann 5 min `while true; do $Q --agents >/dev/null; sleep 3; done` (im Hintergrund, danach beenden),
   `scripts/measure-ml1.sh <pid> docs/architektur/messung-mc1 abfrage5min`. Footprint und CPU % je Messpunkt in die
   Tabelle, Vergleich mit M-L1 (24,9 MB nach 5 min) und M-A1e (`messung-ma1e.md`: 24,2 MB geschlossen nach 5 min).
   Das Dashboard vor und während beider Messungen **nicht** öffnen: nach einmaligem Öffnen bleibt der Footprint bei
   ~36 MB (M-A1e-Messung) und die Zahl wäre nicht vergleichbar.
7. Headroom beenden → `$Q; echo $?` → 3; Socketdatei weg. Headroom wieder öffnen (Nutzerzustand wie vorher).

**Vorbild:** `docs/architektur/messung-ml1.md` (Aufbau, Tabelle, Einheit MiB) und `scripts/measure-ml1.sh`.

**Lesepaket:** diese Datei („Für alle Karten“, K5); `build.sh`; `docs/architektur/messung-ml1.md` Z. 1–25;
`docs/architektur/messung-ma1e.md` Z. 15–39; `scripts/measure-ml1.sh`.

**Fertig wenn:** `./build.sh` → `==> Fertig`; Schritte 2–7 erfüllt und im Protokoll; Footprint ohne Anfragen
≤ 26,9 MB (M-L1 + 2 MB) und mit Abfrageschleife ≤ 3 MB über dem Wert ohne Anfragen.

**Grenzen:** Kein Code außer `build.sh`. Keine Chat-Titel, Projektnamen oder Pfade ins Protokoll. Daemon und
`HeadroomChargeDaemon`-Installation unberührt. **Stoppsignal:** Footprint über den Grenzen, `lsof` zeigt einen
Netzwerk-Socket, Socket nicht 0600 oder Exit-Code weicht ab → nicht reparieren, Zahlen melden (Zurück zum Nutzer).

**Regeln:** „Für alle Karten“; PROJECT-STATE §3 „Measure a call the way the app makes it“ (Release-Bundle, nicht
Debug).

**Zweitblick nach Diff:** Z5.

**Größe:** 2 Dateien; ≤ 40 Aufrufe (Wartezeiten mit Monitor/Hintergrund, nicht mit `sleep` im Vordergrund).

---

## Zweitblick (Risiko-Muster; je Diff, `zweitblick` opus hoch, nichts ändern, Bericht hoch/mittel/niedrig mit Datei + Anker)

- **Z1 – nach K1a–K1c (Tests):** Deckt jeder Pflichtpunkt NETZ §5 „Socket“ einen Test (0600, fremder Nutzer,
  > 4 KB, kein JSON, `since` negativ/Zukunft, Dienst läuft weiter)? Fehlen Angriffsfälle (Symlink/Datei am Pfad,
  Drip, stummer Client, SIGPIPE, fd-Leck, Pfadlänge, Typverwechslung Bool/Zahl)? Kann ein Test zufällig vom Stub
  erfüllt oder still übersprungen werden? Hängt ein Test ohne Zeitlimit? Prüfen Tests 21/22 das echte `getpeereid` ohne Ersatz? Muss vor K3 fertig sein.
- **Z2 – nach K2:** Größe vor Parsen? Bool/Zahl/Gleitkomma sauber getrennt? Antwort immer kodierbar (NaN)?
  Client: Argument-Injektion, Lesegrenze, Gesamtfrist, Exit-Codes laut Vertrag, `SO_NOSIGPIPE`, Deskriptor in
  jedem Pfad zu, `lstat`-Besitzerprüfung.
- **Z3 – nach K3:** Fenster zwischen `bind` und `chmod` vor `listen` geschlossen? Peer-Prüfung vor jedem Lesen?
  Kann `stop`/`start` je etwas anderes als den eigenen bzw. verwaisten Socket löschen? Blockiert ein Client die
  Queue länger als `serverDeadline`? Ist `O_NONBLOCK` je Verbindung gelöscht, wartet `stop()` höchstens
  `serverDeadline` + 0,5 s, prüft die accept-Schleife `stopping`? Lecks, SIGPIPE, Inhalte im Log, ein Schreibweg aus der Anfrage?
- **Z4 – nach K4:** Fasst der Server-Faden `MonitorModel` an? Liest der Fernbedarf Transkripte (E15)? Endet der Takt
  30 s nach der letzten Anfrage bei ausgeschaltetem AI-Item, und wird die Liste dann freigegeben? Kann der
  Demand-Handler einen Stau von Ticks auslösen (oder `tickAgents` doppelt laufen)? Gelangt etwas aus `subagents`
  (`description`, E21), `model`/`effort` oder `load` in `QueryState` oder die Antwort? Liest ein nur vom Fernbedarf
  gehaltener Takt (AI-Item aus) Transkripte? Startreihenfolge mit der Einzelinstanz-Regel in
  `applicationDidFinishLaunching`?
- **Z5 – nach K5, ganzer M-C1-Diff:** Gesamtsicht für die Abnahme „`zweitblick` ohne hohen Befund“: `build.sh`
  (Signierreihenfolge), keine Netzwerk-APIs, Protokoll ohne private Inhalte, Speicherzahlen plausibel.

Hoher Befund → Fix-Karte vor der nächsten Karte, Nutzer informieren; zweimal hoch → Plan neu (Plan §5).

## Nutzer prüft am Gerät (nach K5)

- **Anderer Nutzer kann nicht verbinden** (Review Befund 6; `headroom-query` als `nobody` scheitert schon im
  Client an `lstat`/`EACCES` und prüft den Server daher nicht):
  `ls -l "$HOME/Library/Application Support/Headroom/collector.sock"` → beginnt mit `srw-------`, Besitzer = eigener
  Nutzer; `sudo -u nobody nc -U "$HOME/Library/Application Support/Headroom/collector.sock"` → „Permission denied“,
  keine Antwort. Die Peer-UID-Prüfung im Server (`getpeereid`) decken K1b Tests 21/22 und Test 5 ab.
- Headroom läuft eine Stunde normal; Menüleiste und Dashboard unverändert.

## Offen

| # | Punkt | Stand / Vorschlag |
|---|---|---|
| O1 | NETZ §5 nennt für M-C1 noch Ringpuffer, `history.bin`, `projectHistory`; der Plan M-C1 nur `system` und `--agents` | **Entschieden (Hauptchat, 2026-11-16):** `history` bleibt in M-C1 `null` (Plan vor Konzept). Karten folgen dem Plan: `history`/`projectHistory` stehen als `null` in der Antwort (Format V1 bleibt gültig), `--since` wird geprüft, liefert aber nichts. Verlauf als eigener Meilenstein, wenn eine Ansicht ihn braucht (DASH §9: v1 zeichnet ihn nicht). |
| O2 | Form der Fehlerantwort steht nicht im Konzept | **Entschieden (Hauptchat, 2026-11-16):** so lassen. Festgelegt: `{"error":"<code>","v":1}\n`, Codes `too-large`, `not-json`, `bad-version`, `bad-since`, `bad-agents`; Exit-Codes 0/1/2/3 (nur 3 steht im Konzept). Ergänzung, keine Umdeutung. |
| O3 | „left running“ hat im Format V1 kein Feld (`tool` müsste umgedeutet werden) | **Entschieden (Hauptchat, 2026-11-16):** nicht in `agents`; falls der Fern-Abschnitt (M-N1) sie zeigen soll, dort Feld `kind` ergänzen. |
| O4 | NETZ §2: „Headroom auf diesem Mac liest den eigenen Sammler ebenfalls über den Socket“ | nicht umgesetzt: lokal bleibt die Messung im Prozess (leichter, keine Kodierung je Takt). |
| O5 | DASH §5 „Fern: `system` + Zahl busy (AI-Item an, Dashboard zu)“ – Format V1 hat kein busy-Feld | M-N1 fragt dafür mit `--agents` alle 15 s und zählt selbst; das hält auch den Bedarf (30 s) wach. Kein neues Feld. Seit M-A1e zählt die Menüleiste „n agents“ = arbeitende Chats **+ laufende Subagenten**; die Subagenten-Zahl kann M-N1 aus V1 nicht zählen → O11. |
| O6 | Socket ist immer offen, ohne Schalter; Settings-Text „Nothing leaves this Mac“ stimmt in M-C1 noch (nur lokaler Socket) | **Entschieden (Hauptchat, 2026-11-16):** Socket immer offen ohne Schalter; Settings-Text und ggf. Schalter in M-N1 (Settings → Remote). |
| O7 | NETZ: „`HeadroomAgents` wird in M-C1 entfernt“ | schon erledigt (kein Ziel in `Package.swift`, kein Ordner); keine Karte. |
| O8 | Socketname `collector.sock` stammt aus der Sammler-Zeit | beibehalten (Konzept NETZ §2 fest). |
| O9 | Anderer Nutzer nur mit `sudo` prüfbar | Gerätetest beim Nutzer (oben, `nc -U` + `ls -l`, Review Befund 6); in Tests über injizierte `peerUID`, das echte `getpeereid` (K1b Tests 21/22, Review Befund 1) und Modus 0600. |
| O10 | `sinceFutureSlack = 5` s gegen NETZ §5 „Fernuhr ± 1 h“: eine ferne Uhr, die bis zu 1 h vorgeht, bekäme `bad-since` (Review Befund 7) | Konstante bleibt 5 s. M-N1 nimmt `since` nur aus dem letzten `at` der fernen Antwort (also aus der Uhr des fernen Rechners) oder lässt `since` weg, solange `history` `null` ist. In M-N1 festhalten. |
| O11 | M-A1e brachte `model`/`effort` (`ModelInfo`), `runningAgents` und `subagents` (mit `description`) an `AgentChat`; Format V1 (NETZ §2) und Plan M-C1 kennen dafür kein Feld | M-C1 erweitert V1 **nicht** (Regel „E21 und Format V1“). `description` nie über den Socket (E21, fest). Ob M-N1 `model`, `effort` und eine Subagenten-Zahl braucht (neue Schlüssel, alte bleiben), entscheidet der Nutzer mit dem M-N1-Plan. |

Review eingearbeitet: 1–12

## Abgleich M-A1e: erledigt (HEAD 0bb45a8)

Geprüft gegen `AgentClassifier.swift` (`AgentChat`, `AgentReport`), `AgentWork.swift` (`ModelInfo`, `SubagentInfo`),
`AgentSampler.swift` (`run(keepReport:expanded:system:)`, `measure`, `countAgents`, `dropTranscripts`),
`MonitorModel.swift` (`// MARK: Innereien`, `start()`, `tickPressure()`, `// MARK: Agenten`, `applyAgents`,
`aiWorking`), `HeadroomApp.swift`, Testhelfer in `AgentsLayoutTests.swift`/`AgentSamplerTests.swift`, `messung-ma1e.md`.
Unverändert seit `503a8fa` und daher ohne Anpassung: `Package.swift`, `build.sh`, `HeadroomApp.swift`,
`AgentSessions.swift` (`AgentText`, `read(pid:)`), `MemorySampler.swift`, `SystemSamplers.swift`, `AgentSessionTests.swift`;
alle in der Abbildung genutzten Felder (`kind`, `project`, `title`, `status`, `footprint`, `cpuPercent`, `memberPIDs`,
`cpuMeasured`, `AgentApp`) bestehen unverändert. `AgentSort`, Compute-Spalte, `AgentChat.agents`, `aiBusy` kamen in
den Karten nicht vor.

Änderungen:
- Kopf: Stand `0bb45a8`, 233 Tests (4 skipped).
- Reihenfolge „Zahlen“: 28 + 22 + **14** + 3 = 67 neue Tests, nach K4 **300** (vorher 66 / 240); nach K1d 74 / **307**.
- Für alle Karten: „Nicht anfassen“ um `AgentWork.swift`, `AgentLoad.swift`, `AgentsLayout.swift` und die
  M-A1e-Teile von `AgentSampler.swift` ergänzt; „E15 bleibt“ um `attachLoad`/Agent-Transkripte und die Zählung (E23)
  ergänzt; neue Regel „E21 und Format V1“ (kein `description`/`model`/`effort`/`runningAgents`/`load` in `QueryAgent`,
  V1 nicht erweitert).
- Vertrag: Abbildung um „sonst nichts“ ergänzt; `AgentSampler.run` jetzt
  `run(keepReport:remote:expanded:system:)` (ohne Standardwert für `remote`), bestehendes
  `run(keepReport:expanded:system:)` und `runForQuit()` bleiben.
- K1c: Gerüst mit neuer Signatur; `AgentChat`-Bau (Pflicht-`init` + `var`-Felder); neuer Test 14
  `testAgentsNeverCarryAgentDetails` (E21); Sampler-Test 2 prüft zusätzlich `agentTailReads` 0, `load` nil,
  `subagents` leer, `model` nil; Vorbild-/Lesepaket-Bereiche neu (`AgentsLayoutTests` Z. 1–34, `AgentSampler` Z. 1–135,
  `AgentClassifier` Z. 1–64, `AgentWork` Z. 1–7/63–68); „Executed 14 tests“.
- K4: `AgentSampler`-Umbau an der neuen `run`-Form; `MonitorModel` 1 531 Zeilen, Anker an den heutigen `tickAgents`
  (Scharfschaltung, `system`-Werte, `expandedAgentChats`) angepasst; `keepReport: agentsDashboardOpen && showAIItem`
  (nur Fernbedarf → keine Transkripte); `tickAgents` beginnt mit `wasOff`-Rücksprung (kein Doppellauf);
  `applyAgents`/`aiWorking`/`toggleAgentChat`/`runForQuit` ausdrücklich unberührt; Lesepaket-Bereiche neu;
  Fertig wenn 14 / 12 / 300 Tests (nach K1d: 14 / 11 / 307).
- K5: Vergleich zusätzlich mit M-A1e (24,2 MB), Dashboard während der Messung zu lassen; Lesepaket `messung-ma1e.md`.
- Z4: Fragen zu E21, Doppellauf und Transkripten bei nur Fernbedarf ergänzt.
- Offen: O5 ergänzt (Subagenten in der Menüleistenzahl), neu O11 (`model`/`effort`/Subagenten-Zahl erst mit M-N1).

## Nachtrag zweitblick zum Abgleich (2026-11-16, 2 niedrig, angenommen)
- **K1c Test 14:** `report.load = AgentLoad(other: [LoadPart(label: "loadpart-zz", percent: 5)])` setzen, `activity`/`role` mit Werten, `childCPUPercent = 7`; zusätzlich prüfen, dass `"loadpart-zz"` nicht im Antworttext steht.
- **K4 d):** `measuredByUpdate` bleibt unverändert; mit verstecktem AI-Item ist das Dashboard nicht erreichbar (MenuBarController Z. 807). Keine Änderung nötig.
