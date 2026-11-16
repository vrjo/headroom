# M-N1 – Karten: Fernabfrage per SSH

Quelle: `docs/architektur/ai-dashboard-mn1.md` (Detailkonzept, gilt; E1–E10, §4–§10) + `ai-dashboard-mn1-review.md`;
`docs/architektur/ai-dashboard.md` M-N1; `docs/CONCEPT-HEADROOM-NETZ.md` §3 (Nutzerentscheid 3), §5.
Stand des Codes: Commit `63c313f` (M-C1 fertig), `swift test` → 313 Tests grün (Skip-Zahl wie heute, laut M-C1 4).
Risiko: **hoch (Sicherheit)** – Risiko-Muster: Tests zuerst (K1a–K1d, rot), `zweitblick` nach jedem Diff (Z0–Z7).
Installation auf `mbp` ist **nie** Teil einer Karte: Nach Z5 fragt der Hauptchat den Nutzer einmal ausdrücklich
(Konzept §9). Den Gerätetest macht der Nutzer (Konzept §11, Liste in `messung-mn1.md`).
**Fassung 2:** die 16 Befunde aus `ai-dashboard-mn1-karten-review.md` sind eingearbeitet (Tabelle „Befunde“ am Ende).

## Abweichungen vom Konzept (am Code geprüft, Entscheidung steht in den Karten)

1. **`AgentRow` gibt es schon** (`AgentsLayout.swift`: `.chat(AgentChat)`, `.agent`, `.more`). Statt eines neuen Typs
   `AgentRow { local | remote }` bekommt der bestehende Typ den Fall `.remote(RemoteAgentRow)`; `.chat` ist die lokale
   Zeile. Quit läuft heute über `AgentChatRow.showsQuit`/`quitButton` (`AgentsView.swift`, `section.isLocal &&
   chat.kind == .leftRunning`). **Neu** ist `AgentsLayout.quitTarget` (nur `.chat`, nur lokal, nur `.leftRunning`); K6
   führt den Quit-Knopf darüber.
2. **Klammerbremse:** `QueryRequest.parse` zählt **alle** `[`/`{` der Zeile (≤ 64), nicht die Tiefe. Eine Antwort mit
   200 Agenten hat > 400 Klammern. `QueryDecode` zählt deshalb die **Schachtelungstiefe** außerhalb von Strings (≤ 64).
3. **Erzeugungsreihenfolge der Items** (`MenuBarController.install`): rechts nach links, gestaffelt – Batterie 0 s,
   Temperatur 0,35 s, Watt 0,7 s, Punkte 1,05 s, AI 1,4 s (AI bewusst zuletzt, „damit die vier bestehenden Items ihre
   Plätze behalten“; AppKit merkt Positionen nach Erzeugungsreihenfolge). Konzept E9 (Fern-Plätze **vor** den lokalen)
   wird umgesetzt: Plätze 2, 1, 0 bei 0 / 0,35 / 0,7 s, alle lokalen Items je +1,05 s später. Folge: die gemerkten
   Positionen der lokalen Items verschieben sich **einmalig**. AppKit merkt Lage **und** Sichtbarkeit nach
   Erzeugungsindex (`com.headroom.app`: `NSStatusItem Preferred Position Item-<n>`, `NSStatusItem VisibleCC Item-<n>`):
   die Fern-Plätze erben Lage/Sichtbarkeit der bisherigen lokalen Items, die lokalen die fremder Indizes.
   **[E] Nutzer entschied: Fern-Gruppe rechts von Headroom (Fern zuerst).** Das einmalige Zurücksetzen ist akzeptiert und
   wird angekündigt (K8: Gerätetest-Hinweis und Übergabe „Items danach mit Cmd-Ziehen neu ordnen“). Bei Platzmangel
   weichen die Fern-Items, nie zuerst das Punkte-Item (K5).
4. **`AgentText.clean`** ist `static func clean(_ raw: String) -> String` mit fester `maxLength = 60` in
   `AgentSessions.swift`; Steuer- und Formatzeichen (Cc/Cf: Bidi, Zero-Width) entfernt sie schon, Zl/Zp nicht. Neu
   `QueryText.clean(_:maxLength:)` in `HeadroomQueryCore`; `AgentText.clean` bleibt mit gleicher Signatur als dünner
   Aufruf darauf (keine Aufrufstelle ändert sich).
5. `DotLayout.cells(style:order:visible:)` und `MonitorModel.quitLeftRunning(_ chat: AgentChat)` (prüft
   `chat.kind == .leftRunning`) stehen wie im Konzept – keine Abweichung.
6. **`model`/`effort` fern meist `null`:** `AgentChat.model` wird nur bei offenem Dashboard des **Fern**rechners gefüllt
   (E20), Fernanfragen lesen keine Transkripte (E15, `run(keepReport:remote:)`). Gesendet wird, was da ist; `subagents`
   (= `runningAgents`, E23) ist immer gezählt. Die Fernzeile zeigt Modell/Stufe nur, wenn vorhanden (im Review bestätigt: so lassen, Thema M-L2).
7. **Settings:** „AI agents“ ist eine Zeile in `MENU BAR`, kein Abschnitt. `REMOTE` wird eine eigene Gruppe direkt nach
   `MENU BAR`. Konzept §8 nennt noch „Feld Add host“ – E2 (kein freies Feld) gilt, es gibt keines.
8. **Datenschutz-Text:** `SettingsView` (`PRIVACY`), `README.md` und `PROJECT-STATE.md` §3 sagen „no networking code“.
   Bleibt wahr (kein Socket-Code), aber Remote startet `/usr/bin/ssh`. K7 ergänzt den Hinweis, K8 README/PROJECT-STATE.
9. **Item-Test am Fake-Controller** (§10D „Zähler am Fake-Controller“) ist headless nicht möglich (`NSStatusBar`). Getestet
   wird der reine Plan `RemoteSlots` (Erzeugungsreihenfolge, Platzbelegung, Sichtbarkeit); die echte Leiste prüft der
   Nutzer am Gerät.
10. Lokales `WattsImage` zeigt ohne Netzteilwert oben „—“; das Fern-Bild zeigt dann einzeilig nur den Systemwert
    (Konzept §6) – gewollter Unterschied.

## Reihenfolge

```
K0 ──► Z0 ──► K1a ─┐
             K1b ─┴──► K1c ──► K1d ──► Z1 ──► K2 ──► Z2 ──► K3 ──► Z3 ──► K4 ──► Z4 ──┬──► K5 ──► Z5 ──► K6 ──┐
                                                                                     └──► K7 ─────────────────┴► Z67 ──► K8
```
- **Nacheinander:** K0 vor allem (Format + `QueryText`, die Tests von K1a bauen darauf). K1c nach K1a **und** K1b (braucht
  `RemoteSnapshot`, `RemoteTransport`). K1d nach K1c (braucht `RemoteHostState`). K2 nach Z1. K3 nach Z2 (zur Entlastung
  des Prüfers, Dateien wären getrennt). K4 nach Z3. K5 und K7 nach Z4. **K6 nach Z5** (Befund 6: K5 und K6 ändern beide
  `SnapshotTests.swift`, K5 setzt `agentsTab` für K6 – nicht sauber trennbar). Z67 nach K6 und K7. K8 nach Z67.
- **Parallel möglich:** K1a ∥ K1b (getrennte Dateien). K7 ∥ K5 und K7 ∥ K6 (K7 ändert nur `SettingsView.swift`; K5:
  `MenuBarController`, `RemoteMenuBar`, `SnapshotTests`; K6: `AgentsLayout`, `AgentsView`, `SnapshotTests`).
  `MonitorModel` fasst nach K4 keine Karte mehr an.
- **Rechenlast:** alle Karten bauen im selben `.build` (SwiftPM sperrt). Nie zwei `swift build`/`swift test`
  gleichzeitig. Scheitert ein Build an einer Datei **außerhalb** der eigenen Karte (paralleler Kollege): nicht anfassen,
  2 Minuten warten, neu bauen; nach dem dritten Mal melden. K8 (`./build.sh`, 10+ min Messung) läuft allein.
- **Schnitt:** „K1 Tests rot“ ist in **K1a–K1d** geteilt (je ≤ 5 Dateien). Jede K1-Karte legt das Gerüst ihrer Typen ohne
  Logik an (Signaturen genau wie im Vertrag), damit alles baut und nur die neuen Tests rot laufen. **Ausnahme (Befund 6):**
  K1d baut die reinen Funktionen `RemoteSlots` (ganz), `RemoteMenuBar.cellSteps` und `AgentsLayout.storageKey` schon
  vollständig.
- **Zwischenstände (gewollt):** nach K0 alles grün (320). Nach K1a–K1d rot nur: `QueryDecodeTests`, `RemoteHostListTests`,
  `SSHCommandTests`, `SSHRunnerProcessTests`, `RemoteMonitorTests`, `RemoteMenuBarTests`, `RemoteAgentsLayoutTests`.
  **Im Gerüst schon grün (erwartet, Befund 7):** nur `RemoteMenuBarTests` 6 `testSlotPlan`, 7 `testCellsLikeLocal`,
  8 `testStepsFromSystem`, 12 `testNoHostsNoSlotVisible` (ihre Funktionen sind ab K1d fertig). Jeder andere neue Test ist im
  Gerüst rot, weil er eine Positivkontrolle hat; ist er es nicht → melden.
  Nach K2 grün `QueryDecodeTests`; nach K3 zusätzlich `RemoteHostListTests`, `SSHCommandTests`, `SSHRunnerProcessTests`;
  nach K4 `RemoteMonitorTests` (App fragt ab, aber ohne Item/Ansicht); nach K5 `RemoteMenuBarTests`; nach K6
  `RemoteAgentsLayoutTests`; nach K7 Settings bedienbar. Alte Tests bleiben in jedem Zwischenstand grün.
- **Zahlen:** 313 → K0 +7 = **320** → K1a +22 = 342 → K1b +15 = 357 → K1c +21 = 378 → K1d +14 = 392 → K5 +1 (Snapshot,
  übersprungen) = 393 → K6 +1 (Snapshot, übersprungen) = **394**. K2, K3, K4, K7, K8: +0. Skip-Zahl steigt um 2.
  Ende: `Executed 394 tests, with <Skip heute + 2> tests skipped and 0 failures`.

## zweitblick (Hauptchat startet ihn, Stufe hoch, „(Kartenplan Geld/Sicherheit)“)

| Prüfung | nach | Schwerpunkt |
|---|---|---|
| Z0 | K0 | E21: nur `model`/`effort`/`subagents`, Whitelists, nie `description`; Golden-Tests; `QueryText` lokal unverändert |
| Z1 | K1a–K1d | Testen die Tests §10 A–D vollständig und streng? Sollwerte gegen Vertrag; keine echte ssh-Verbindung in Tests |
| Z2 | K2 | Angreifereingabe: Reihenfolge §4, kein Absturz, Tiefe, Grenzen, keine Rohtexte |
| Z3 | K3 | Argumentliste, zwei Türen (auch `exitMaster`), Umgebung, Include-Regeln, PID-Reuse/SIGKILL, Pipes, Zombies, Enkel hält Pipe → Abschluss genau einmal, Startfehler/Signal-Ende |
| Z4 | K4 | ein Timer, ≤ 1 Abfrage je Host, Wachhund, Grau-Regel, Ruhe bei Schlaf/Sperre, `-O exit` nur mit Merker, `shutdown` ≤ 2 s ohne Hauptfaden-Warten, Defaults-Tür (nie still zurückschreiben), Reserve-Funktionen |
| Z5 | K5 | Item-Reihenfolge, Bilder ohne Cache, Neuzeichnen nur bei geänderter `drawKey`, Platzmangel: Fern weicht vor Punkten, keine Fern-Texte außer bereinigten im Tooltip |
| Z67 | K6+K7 | Fern-Zeile nie Quit, IDs nie aus Fern-Text, `frozen` nur lokal, Reserve nur über `growAgentReserve`, Pfadfeld nicht speicherbar bei Verstoß, Texte |

Hoher Befund → Fix-Karte vor der nächsten Karte; zweimal hoch in M-N1 → Plan neu (Plan §5).

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Fest (Konzept E1–E10):** Hosts nur literale Aliase aus `~/.ssh/config`, Regex `^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$`,
  geprüft in `RemoteHostList` **und** `SSHCommand` (zwei Türen). Fernpfad `^/[A-Za-z0-9._/ +-]{1,200}$`, keine `..`-Teile,
  zwei Türen. `Process` nur mit `executableURL = /usr/bin/ssh` und Argument-**Array**, nie Shell-String, nie `sh -c`.
  Kein freies Host-Eingabefeld. Kein `--since` in M-N1. Nur lesend: über ssh läuft nur `headroom-query`.
- **Kein Netzwerk-Code:** verboten in `Sources/`: `AF_INET`, `AF_INET6`, `PF_INET`, `URLSession`, `NWListener`,
  `NWConnection`, `CFSocket`, `getaddrinfo`. Neue `Process`-Starts **nur** in `Sources/Headroom/SSHRunner.swift`.
- **Kein Protokoll von Inhalten:** stdout/stderr von ssh, Fern-Texte, Aliase und Pfade nie loggen (`print`, `NSLog`,
  `os_log`, `note(...)` im Menüleisten-Tagebuch), nie in Testmeldungen. stderr wird nur verworfen; der Typ
  `TransportResult` hat **kein** stderr-Feld.
- **Fern-Daten sind Angreifereingabe:** Die Oberfläche sieht nur `RemoteSnapshot` (bereinigt). Anzeige-IDs fern nur
  `remote:<alias>:<index>`, nie aus Fern-Text. Fern-Zeilen nie `AgentChat`, nie Quit.
- **E21 bleibt:** nie `description`, nie Subagent-Namen über Socket oder ssh.
- **Leicht (hartes Kriterium):** ein Timer für alle Hosts, höchstens eine laufende Abfrage je Host, keine Abfrage ohne
  aktive Hosts oder bei Schlaf/Sperre, kein Fern-Verlauf, Watt-/Gruppenbilder **nie** cachen (34-MB-Lehre, siehe
  `WattsImage`), Punkte über `StatusDot.image(for:)` (Cache ≤ 64, unverändert). Ziel Footprint geschlossen ≤ 30 MB.
- **Tests:** nie echtes `ssh`, nie `/usr/bin/ssh` starten; Prozesstests nur mit `/bin/sh`, `/bin/sleep`, `/bin/cat`,
  `/bin/dd`, im Skript **nur absolute Pfade** (die Umgebung ist `[:]`, es gibt kein PATH; Shell-Einbauten `echo`, `exit`,
  `kill`, `trap` sind erlaubt). Kein `!`-Erzwingen und kein ungeschützter Index in Tests (ein Absturz im Gerüst reißt den
  ganzen xctest-Lauf mit): `try XCTUnwrap(...)`, vor `a[i]` erst `XCTAssertEqual(a.count, n)` und `guard a.count > i`.
  Jeder Negativtest hat eine **Positivkontrolle** im selben Test (der gültige Fall gelingt), damit er im Gerüst rot ist.
  Nie `UserDefaults.standard`, nie `MonitorModel.shared`. Temp-Ordner nur über `FileManager.default.temporaryDirectory`
  + UUID, Teardown löscht **nur** ihn. Tests aus K0/K1a–K1d sind ab Z1 fest: spätere Karten ändern sie nicht; hält eine
  Karte einen Test für falsch → nicht ändern, melden (Test, Sollwert, Begründung).
- **Nicht anfassen (alle Karten, außer ausdrücklich genannt):** `ProcessScanner.swift`, `LeftRunningQuit.swift`,
  der Abschnitt `// MARK: Beenden` und `quitLeftRunning` in `MonitorModel.swift`, `AgentSampler.swift`,
  `AgentClassifier.swift`, `AgentTranscript.swift`, `QueryServer.swift`, `QueryClient.swift`,
  `Sources/HeadroomQuery/`, `Sources/HeadroomChargeDaemon/`, `Sources/ChargeLimitShared/`, `Package.swift`,
  `Codex Image *.png`, `docs/` (Ausnahme K8). Nichts committen, nichts löschen außer eigenen Test-Temp-Ordnern.
- **Swift 5.9-Sprachmodus:** keine nachgestellten Kommas in Argumentlisten, kein `if`/`switch` als Ausdruck, keine
  Swift-6-Mittel. App-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*).
- **Testlauf** im Repo-Wurzelordner, Pfad in Anführungszeichen: `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && …`.
  Gesamtlauf: `swift test 2>&1 | tail -3`; rot-Liste: `swift test 2>&1 | grep -E "error: -\[|failed \("`.
- **Stoppsignal (alle):** Braucht eine Karte einen Netzwerk-Port, eine Shell, ein freies Host-Feld, ein Format-`v` ≠ 1,
  eine Änderung an Quit-/Beenden-Pfad oder eine Datei aus „Nicht anfassen“ → nicht raten, anhalten, melden.

## Vertrag (gilt für K0–K8 – Namen und Signaturen genau so)

**`Sources/HeadroomQueryCore/QueryText.swift`** (K0, neu, `public`):
```swift
public enum QueryText {
    /// \n \r \t → Leerzeichen; entfernt Cc, Cf (Bidi, Zero-Width) und Zl/Zp (U+2028/U+2029); trimmt;
    /// kürzt auf maxLength Graphem-Cluster und danach auf höchstens 4 × maxLength Unicode-Scalars.
    public static func clean(_ raw: String, maxLength: Int) -> String
}
```
`AgentText` (`AgentSessions.swift`) bleibt: `static let maxLength = 60`, `static func clean(_ raw: String) -> String`
= `QueryText.clean(raw, maxLength: maxLength)`.

**Format-Erweiterung `QueryProtocol.swift`** (K0; `v` bleibt 1, jeder Schlüssel steht immer drin, fehlend = `null`):
```swift
public struct QuerySystem {  // neu, am Ende, mit Standardwert im init:
    public var gpuPct: Double?      // 0–100 Anteil der Maschine
    public var dcInWatts: Double?   // Netzteil
    public init(cpuPct:cores:ramUsed:ramTotal:pressure:swapUsed:watts:, gpuPct: Double? = nil, dcInWatts: Double? = nil)
}
public struct QueryAgent {   // neu, am Ende, mit Standardwert:
    public var model: String?       // nur opus|sonnet|haiku|fable
    public var effort: String?      // nur low|medium|high|xhigh|max
    public var subagents: Int       // laufende Subagenten
    public init(tool:project:chat:status:ram:cpuPct:procs:, model: String? = nil, effort: String? = nil, subagents: Int = 0)
}
```
JSON-Schlüssel `system`: `cpuPct, cores, ramUsed, ramTotal, pressure, swapUsed, watts, gpuPct, dcInWatts`;
Agent: `tool, project, chat, status, ram, cpuPct, procs, model, effort, subagents`. Nicht-endlich → `null`.

**`QueryState`** (K0): `static func system(sample: MemorySample, cpu: CPUSampler.Reading,
gpu: GPUSampler.Reading = GPUSampler.Reading(), cores: Int) -> QuerySystem` mit `gpuPct = gpu.available ?
gpu.utilization : nil`, `dcInWatts = sample.dcInWatts`. `static func modelAlias(_ display: String?) -> String?` (erstes
Wort klein, nur aus der Liste); `static func effortValue(_ raw: String?) -> String?` (nur aus der Liste);
`agents(report:)` setzt `model`, `effort` aus `chat.model`, `subagents = min(max(chat.runningAgents, 0), 10_000)`.

**`Sources/HeadroomQueryCore/QueryDecode.swift`** (K1a Gerüst, K2 Inhalt; nur Foundation, alles `public`):
```swift
public enum RemoteErrorCode: String, Equatable {
    case tooLarge = "too-large", notJSON = "not-json", badVersion = "bad-version"
    case badSince = "bad-since", badAgents = "bad-agents", unknown
}
public enum RemoteFailure: Equatable {
    case badResponse, badVersion, serverError(RemoteErrorCode)
    case notRunning, notInstalled, unreachable, timeout, failed, unsafeSSHDirectory
}
public struct RemoteSystem: Equatable {
    public var cpuPct: Double?; public var gpuPct: Double?; public var cores: Int?
    public var ramUsed: UInt64?; public var ramTotal: UInt64?
    public var pressure: Int?   // nur 1, 2 oder 4 (`PressureLevel.rawValue`: normal/warning/critical), sonst nil
    public var swapUsed: UInt64?; public var watts: Double?; public var dcInWatts: Double?
}
public struct RemoteAgent: Equatable {
    public var tool: String; public var project: String?; public var chat: String; public var status: String?
    public var ram: UInt64?; public var cpuPct: Double?; public var procs: Int?
    public var model: String?; public var effort: String?; public var subagents: Int?
}
public struct RemoteApp: Equatable { public var name: String; public var ram: UInt64?; public var cpuPct: Double? }
public struct RemoteSnapshot: Equatable {
    public var host: String; public var receivedAt: Date; public var clockDiffers: Bool
    public var system: RemoteSystem?; public var agents: [RemoteAgent]?; public var apps: [RemoteApp]?
}
public enum QueryDecode {
    public static let maxDepth = 64, textLimit = 80, hostLimit = 40, maxApps = 200
    public static let clockSlack: TimeInterval = 3600
    /// Ganze Zuordnung Ausgang → Ergebnis (Konzept §4, §5). `truncated` = Runner hat > maxResponseBytes gesehen.
    public static func outcome(exitCode: Int32?, timedOut: Bool, truncated: Bool, stdout: Data,
                               receivedAt: Date) -> Result<RemoteSnapshot, RemoteFailure>
}
```
Zuordnung (fest): `timedOut` → `.timeout`; `exitCode == nil` (nicht eingesammelt/abgebrochen) → `.failed`;
3 → `.notRunning`; 127 → `.notInstalled`; 255 → `.unreachable`; 0 → Prüfung §4 (Snapshot, `.badResponse` oder
`.badVersion`; `truncated` oder > `maxResponseBytes` → `.badResponse`); 1 → ist stdout ein gültiges
`{"error":<String>,"v":1}` → `.serverError(code)` (unbekannt → `.unknown`), sonst `.failed`; jeder andere Code → `.failed`
(nie dekodiert). Zahlen außerhalb der Bereiche §4.6 → Feld `nil`; `cpuPct` nur, wenn `cores` gültig. `pressure`: erlaubt
ist genau die Menge {1, 2, 4} (Draht = `PressureLevel.rawValue`, `MemorySampler.swift`, `QueryState.system`); 0, 3 und
alles andere → `nil`, 4 bleibt 4 (Befund 1).
Texte über `QueryText.clean` (80; `host` 40); `chat` kein String → Zeile weg; `tool` ∉ {claude, codex, agy} → Zeile weg;
Fehlendes, nicht-String- oder nach `clean` leeres `host` → `.badResponse`; Zusatzschlüssel in einer Fehlerantwort (Exit 1) sind erlaubt
(nur der Enum-Wert geht weiter); eine Zahl, die `JSONSerialization` ablehnt (z. B. `1e400`), macht die ganze Antwort zu `.badResponse` (Parsergrenze, Z2); eine Antwort mit Exit 0, die den Schlüssel `error` enthält → `.badResponse`
(ein Fehler kommt nur mit Exit 1; Z1-Befund). `v` nur als ganze Zahl 1 (`1.0` → `.badVersion`); Bool in Zahlfeldern → Feld `nil`.
`status` ∉ {busy, waiting, idle} → `nil`; `model`/`effort` außerhalb der Whitelists → `nil`. Höchstens 200 Agenten,
200 Apps. `clockDiffers = |at − receivedAt| > clockSlack` (fehlt `at` → false). `history`/`projectHistory` nie gelesen.

**`Sources/Headroom/RemoteHostList.swift`** (K1b Gerüst, K3 Inhalt):
```swift
enum RemoteHostList {
    static let maxHosts = 3
    static let maxIncludeDepth = 3
    static let maxConfigBytes = 256 * 1024
    static let defaultRemotePath = "/Applications/Headroom.app/Contents/MacOS/headroom-query"
    static func isValidAlias(_ alias: String) -> Bool
    static func isValidRemotePath(_ path: String) -> Bool
    /// Rein: Aliase aus Host-Zeilen (Muster mit * ? ! übersprungen) und Include-Argumente, in Reihenfolge.
    static func parse(_ text: String) -> (hosts: [String], includes: [String])
    /// Liest <sshDirectory>/config samt Includes (nur unter sshDirectory, Tiefe ≤ 3, ≤ 256 KB, Besitzer ownUID).
    static func aliases(sshDirectory: URL, ownUID: uid_t = getuid()) -> [String]
    /// Defaults-Tür: nur Array von Strings; gültig, in `available`, ohne Dubletten, höchstens maxHosts, Reihenfolge stored.
    static func enabled(stored: Any?, available: [String]) -> [String]
    /// Defaults-Tür: nur [String: String]; Paare mit gültigem Alias und gültigem Pfad.
    static func paths(stored: Any?) -> [String: String]
    /// ~/.ssh existiert, ist Ordner (kein Symlink), st_uid == ownUID, (mode & 0o022) == 0.
    static func sshDirectoryIsSafe(_ url: URL, ownUID: uid_t = getuid()) -> Bool
}
```

**`Sources/Headroom/SSHRunner.swift`** (K1b Gerüst, K3 Inhalt):
```swift
struct SSHInvocation: Equatable { let executable: URL; let arguments: [String]; let environment: [String: String] }
struct TransportResult: Equatable { var exitCode: Int32?; var stdout: Data; var truncated: Bool; var timedOut: Bool }
final class TransportHandle { func cancel() }   // beendet die laufende Abfrage (wie Frist, ohne timedOut)
protocol RemoteTransport: AnyObject {
    /// completion genau einmal, beliebiger Faden.
    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle
}
enum SSHCommand {
    static let executable = URL(fileURLWithPath: "/usr/bin/ssh")
    static let controlPathOption = "ControlPath=~/.ssh/hr-%C"
    /// len(home) + 9 + 40 + 17 ≤ 103
    static func connectionReuse(home: String) -> Bool
    static func remoteCommand(path: String, agents: Bool) -> String?   // "'<path>'" + (agents ? " --agents" : ""); nil bei ungültigem Pfad
    static func query(alias: String, remotePath: String, agents: Bool, home: String,
                      environment: [String: String]) -> SSHInvocation?   // nil: Alias oder Pfad ungültig (zweite Tür)
    static func exitMaster(alias: String, home: String, environment: [String: String]) -> SSHInvocation?
        // nil ohne Reuse **oder** bei ungültigem Alias (zweite Tür, gleiche Regex wie `query`)
    /// Nur PATH=/usr/bin:/bin, HOME=home, SSH_AUTH_SOCK (falls im Vater gesetzt), LANG=C.
    static func childEnvironment(parent: [String: String], home: String) -> [String: String]
}
final class SSHRunner: RemoteTransport {
    init(killGrace: TimeInterval = 1,
         signal: @escaping (pid_t, Int32) -> Int32 = { Darwin.kill($0, $1) })
}
```
Golden-Argumente `query` (Reuse an), genau:
`["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "-o", "ServerAliveInterval=2", "-o", "ServerAliveCountMax=2",
"-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no", "-o", "LogLevel=ERROR", "-o", "ClearAllForwardings=yes",
"-o", "ForwardAgent=no", "-o", "ForwardX11=no", "-o", "PermitLocalCommand=no", "-o", "RequestTTY=no",
"-o", "ControlMaster=auto", "-o", "ControlPersist=10m", "-o", "ControlPath=~/.ssh/hr-%C", "--", <alias>, <remoteCommand>]`.
Reuse aus: die letzten drei `-o`-Paare werden zu `"-o", "ControlMaster=no", "-o", "ControlPath=none"`.
`exitMaster`: `["-o", "BatchMode=yes", "-o", "ControlPath=~/.ssh/hr-%C", "-O", "exit", "--", <alias>]`, Frist 2 s.
Runner (fest): `run` startet den Prozess **synchron im Aufruf** (`Process.run()` vor der Rückkehr; `shutdown` verlässt
sich darauf). stdin `/dev/null`; die Schreibseiten beider Pipes schließt der Vater direkt nach `run()`. stdout und stderr
auf je eigenem Hintergrundfaden **gleichzeitig** gelesen: Schleife `poll(fd, POLLIN, 100 ms)` + `read(2)`, jede Runde
prüft den Merker `stopReading` (unter Lock); jeder Lesefaden schließt **sein** fd selbst (nie ein fd schließen, auf dem
ein anderer Faden gerade liest). stdout bis `QueryLimits.maxResponseBytes + 1`, dann `truncated = true`, Lesen endet,
SIGTERM; stderr: ≤ 4 KB behalten, Rest gelesen und verworfen, nie herausgegeben. Frist: SIGTERM, nach `killGrace`
SIGKILL – beide **nur** über `signal` und **nur unter Lock, solange `reaped == false`** (`terminationHandler` setzt
`reaped`). Abschluss: nach `terminationHandler` **und** EOF beider Pipes; kommt EOF nicht (Enkelprozess, z. B.
ProxyCommand unter dem ControlPersist-Master, hält die Pipe), setzt der Runner **0,5 s nach `terminationHandler`**
bzw. spätestens bei Frist + `killGrace` `stopReading` und schließt **trotzdem** ab (Befund 3). Completion **genau einmal**
(Merker `completed` unter Lock), auf einem Hintergrundfaden, nie synchron im Aufrufer von `run`. Wirft `Process.run()`:
completion genau einmal mit `exitCode: nil` (Befund 11). `terminationReason == .uncaughtSignal` → `exitCode: nil` (sonst
würde SIGQUIT = 3 zu `.notRunning`). Alle Deskriptoren werden geschlossen.

**`Sources/Headroom/RemoteMonitor.swift`** (K1c Gerüst, K4 Inhalt):
```swift
enum RemoteStatus: Equatable { case unknown, ok, stale, offline }
struct RemoteHostState: Equatable {
    let alias: String
    var status: RemoteStatus = .unknown
    var snapshot: RemoteSnapshot? = nil       // bleibt bei stale stehen
    var failure: RemoteFailure? = nil
    var consecutiveFailures = 0
    var everSucceeded = false
    var reuseOff = false
}
final class RemoteMonitor {   // Zugriffe nur vom Hauptfaden; Transport-Completion springt per DispatchQueue.main.async zurück
    static let idleInterval: TimeInterval = 15, dashboardInterval: TimeInterval = 5
    /// Wachhund (Befund 3): läuft eine Abfrage länger (Frist 5 + killGrace 1 + 2 s Rand), gibt `tick()` den Host frei.
    static let watchdogLimit: TimeInterval = 8
    init(transport: RemoteTransport,
         home: String = NSHomeDirectory(),
         environment: [String: String] = ProcessInfo.processInfo.environment,
         sshDirectorySafe: @escaping () -> Bool,
         workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
         clock: @escaping () -> Date = Date.init,
         startsTimer: Bool = true)
    var onUpdate: (([RemoteHostState]) -> Void)?
    private(set) var states: [RemoteHostState]
    var interval: TimeInterval? { get }   // nil (kein Host / keine Nachfrage / Pause), 15, 5
    var wantsAgents: Bool { get }          // true nur bei offenem Dashboard
    var isPaused: Bool { get }
    func configure(hosts: [String], paths: [String: String])   // abgewählt: cancel + exitMaster (nur mit Merker)
    func setDemand(itemsShown: Bool, dashboardOpen: Bool)
    func tick()                                                 // je Host höchstens eine laufende Abfrage; Wachhund
    func shutdown()                                             // Timer aus, cancel alles, exitMaster je Host mit Merker, ≤ 2 s
    static func reduce(_ state: RemoteHostState, _ result: Result<RemoteSnapshot, RemoteFailure>) -> RemoteHostState
    static func causeText(_ failure: RemoteFailure, alias: String, everSucceeded: Bool) -> String
}
```
Wachhund (fest): `tick()` prüft je Host mit laufender Abfrage `clock() − start > watchdogLimit` → `handle.cancel()`,
Ergebnis `.failure(.timeout)` durch `reduce`, Host frei, im selben `tick()` neue Abfrage. Jede Abfrage trägt eine
laufende Nummer je Host; eine spät eintreffende Completion mit alter Nummer wird verworfen (kein Zustandswechsel).
Merker `-O exit` (Befund 9): `RemoteMonitor` merkt sich je Alias, ob **diese Instanz** eine Abfrage mit Reuse an
gestartet hat (`private var startedMaster: Set<String>`). Nur für diese Aliase gibt es `exitMaster` (Abwählen,
`shutdown`); Grund: auch das Beenden einer doppelten Instanz läuft durch `applicationWillTerminate`.
`shutdown` (fest): läuft auf dem Hauptfaden; Timer aus; jede laufende Abfrage `cancel()`; je gemerktem Alias
`group.enter()`, `transport.run(exitMaster, timeout: 2)` mit einer Completion, die **direkt** `group.leave()` ruft (nicht
über den Hauptfaden – der wartet); dann `group.wait(timeout: .now() + 2)` – gesamt ≤ 2 s, danach Rückkehr auch ohne
Antwort.
Pause-Gründe (Menge): `NSWorkspace.willSleepNotification` / `didWakeNotification`, `screensDidSleepNotification` /
`screensDidWakeNotification`, verteilt `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`. Gegenstück entfernt den
Grund; ist die Menge leer → sofort `tick()`. Ein `DispatchSourceTimer` (Queue `com.headroom.remote`, `.utility`,
`leeway` 5 s), Ereignis springt auf den Hauptfaden. Ursache-Texte (Englisch, fest):
`notRunning` „Headroom is not running on <alias>“ · `notInstalled` „headroom-query not found – check the path“ ·
`unreachable` „Can’t reach <alias>“ + bei `!everSucceeded` „ – run ssh <alias> once in Terminal to trust this Mac“ ·
`timeout` „<alias> did not answer in time“ · `badResponse` „<alias> sent an answer Headroom can’t read“ ·
`badVersion` „Update Headroom on <alias>“ · `serverError` „<alias> refused the request“ · `failed` „Query failed“ ·
`unsafeSSHDirectory` „~/.ssh must be yours and not writable by others“.

**`MonitorModel`** (K4; Anker neben `let queryState = QueryState()`):
```swift
let remote: RemoteMonitor                                  // im private init mit SSHRunner()
@Published private(set) var remoteStates: [RemoteHostState] = []   // über remote.onUpdate
@Published private(set) var remoteHosts: [String]          // UserDefaults "remoteHosts", über RemoteHostList.enabled
@Published private(set) var remoteHostPaths: [String: String]  // "remoteHostPaths", über RemoteHostList.paths
@Published private(set) var availableRemoteHosts: [String] = []
@Published var agentsTab: String                           // "agentsTab": "all" | "local" | "host:<alias>", Standard "all"
@Published var remoteItemsYielded = false                  // K5 setzt: Fern-Items wichen dem Punkte-Item (Platzmangel)
func reloadAvailableRemoteHosts()                          // liest ~/.ssh/config neu (Start + Öffnen der Settings)
func setRemoteHost(_ alias: String, enabled: Bool)         // nur aus available, ≤ 3; einzige Stelle, die "remoteHosts" schreibt; R2-5: ändert nur den geschalteten Alias im **rohen gespeicherten Array** (nicht in der gefilterten Liste), damit ein kurz fehlender Config-Eintrag nicht verloren geht
func setRemotePath(_ path: String, for alias: String) -> Bool   // false = ungültig, nichts gespeichert
func growAgentReserve(visibleRows: Int, appsLine: Bool)    // Befund 4: Reserve wächst nur, auch aus der Ansicht
```
Defaults-Regel (Befund 14): Im `init` zuerst `availableRemoteHosts` bestimmen (`sshDirectoryIsSafe` → sonst `[]`, dann
`RemoteHostList.aliases`), danach `remoteHosts = RemoteHostList.enabled(stored:available:)` – **nur lesen**. `remoteHosts`
wird **nie** gefiltert zurückgeschrieben (nicht im `init`, nicht in `reloadAvailableRemoteHosts`), sondern nur in
`setRemoteHost` nach einer Nutzeraktion. Ebenso `remoteHostPaths` nur in `setRemotePath`.
Reserve (Befund 4): `private var agentVisibleRows = 0` (bei `agentsDashboardOpened`/`Closed` auf 0).
`growAgentReserve` setzt `agentVisibleRows = visibleRows` und `agentReserve = agentReserve.grown(to:
AgentsLayout.needed(visibleRows:appsLine:))` (nur bei Änderung zuweisen). `fitAgentListToScreen` rechnet `slots(reserve:
agentReserve, used: agentVisibleRows)` (statt `agentReport?.chats.count`); die lokale Reserve-Pflege in `applyAgents` und
`toggleAgentChat` bleibt unverändert (Reserve wächst nur). Die Reiterleiste (`tabBarHeight`) liegt
**außerhalb** des Listenrahmens; `ContentWindow.listCeiling` misst sie damit als Rand (`window.frame.height −
currentListHeight`) mit – kein zusätzlicher Zuschlag (wäre doppelt). Die Ansicht rechnet `slots` mit denselben Werten.
Nachfrage: `remote.setDemand(itemsShown: !remoteHosts.isEmpty, dashboardOpen: agentsDashboardOpen)` bei jeder Änderung
beider Werte. `HeadroomApp.applicationWillTerminate` ruft `MonitorModel.shared.remote.shutdown()` **als Letztes**, nach `flushPersistence()` und `queryServer?.stop()` (R2-1).

**`Sources/Headroom/RemoteMenuBar.swift`** (K1d Gerüst, K5 Inhalt):
```swift
enum RemoteSlots {
    static let count = 3
    static let creationOrder = [2, 1, 0]        // macOS setzt neu links ein → links nach rechts 0, 1, 2
    static func assignment(enabled: [String]) -> [String?]   // Platz i → Alias (Reihenfolge der aktivierten), Rest nil
}
@MainActor enum RemoteMenuBar {
    static let gap: CGFloat = 6                  // zwischen Punkten und Watt
    static func cellSteps(cells: [[Metric]], system: RemoteSystem?, status: RemoteStatus) -> [Int?]  // ab K1d fertig
    static func image(cells: [[Metric]], state: RemoteHostState) -> NSImage   // nie gecacht, jedes Mal neues Objekt
    static func tooltip(_ state: RemoteHostState) -> String
    static func drawKey(cells: [[Metric]], state: RemoteHostState) -> RemoteDrawKey
}
struct RemoteDrawKey: Equatable {   // Befund 13: Neuzeichnen nur bei Änderung; `receivedAt` gehört nicht hinein
    let steps: [Int?]; let watts: Int?; let dcInWatts: Int?; let status: RemoteStatus
}
```
`drawKey`: `steps = cellSteps(...)`, `watts`/`dcInWatts` = `Int((wert).rounded())` (fehlt → nil), `status`. In
`RemoteMenuBar.swift` kein `static var` (kein versteckter Cache).
Schritte: RAM = `LoadStep.step(for: Load.ram(usedFraction: ramUsed/ramTotal, pressure: PressureLevel(rawValue:)))`
(fehlt `pressure` → `nil`); CPU = `Load.cpu(percent: cpuPct / cores)`; GPU = `gpuPct.flatMap { Load.gpu(percent: $0,
available: true) }`; Rechenzelle = `Load.compute(cpu:gpu:)`; Zelle `[.ram]`/`[.cpu]`/`[.gpu]`/sonst Rechenzelle wie
`MenuBarController.step(of:in:)`. Bei `.unknown`/`.offline` alle `nil` (grau).

**`AgentsLayout.swift`** (K1d Gerüst, K6 Inhalt):
```swift
struct RemoteAgentRow: Equatable, Identifiable { let id: String; let host: String; let agent: RemoteAgent }  // id "remote:<alias>:<index>"
enum AgentRow { …bestehend…; case remote(RemoteAgentRow) }   // id = row.id
enum AgentsTab: Equatable { case all, local, host(String) }
extension AgentsLayout {
    static let maxAllRows = 8
    static let tabBarHeight: Double = 30
    static func remoteRows(alias: String, snapshot: RemoteSnapshot?) -> [RemoteAgentRow]
    static func tabs(enabledHosts: [String]) -> [AgentsTab]            // [] ohne Host, sonst [.all, .local, .host…]
    static func selectedTab(stored: String, enabledHosts: [String]) -> AgentsTab   // ungültig/fehlender Alias → .all
    static func storageKey(_ tab: AgentsTab) -> String                  // "all" | "local" | "host:<alias>"
    static func allRows(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow],
                        frozen: [String]?) -> (rows: [AgentRow], more: Int)    // ≤ 8 Zeilen, more = Rest
    static func toolCounts(local: [AgentChat], remote: [RemoteAgentRow]) -> [(tool: AgentTool, count: Int)]  // claude, codex, agy
    static func quitTarget(_ row: AgentRow, isLocal: Bool) -> AgentChat?  // nur .chat, isLocal, kind == .leftRunning
    static func needed(visibleRows: Int, appsLine: Bool) -> AgentsReserve  // rows = max(1, visibleRows)
}
```
`allRows` sortiert: Gruppe (lokal aus `groups`, fern: `busy` → working, `waiting` → waiting, sonst idle; „left running“
lokal zuletzt wie heute), dann Speicher absteigend (fern `ram ?? 0`), dann Name, dann id. `frozen` (Befund 16) gilt
**nur für lokale IDs**: IDs mit Präfix `remote:` darin werden ignoriert (sie bezeichnen Plätze, nicht Chats); die noch
vorhandenen lokalen Chats aus `frozen` stehen in dieser Reihenfolge vorn, danach alle übrigen Zeilen (lokal und fern)
frisch sortiert. `storageKey` ist ab K1d fertig (rein).
`AgentHostSection` bekommt am Ende `var remoteRows: [RemoteAgentRow]? = nil` und `var notice: String? = nil`.

**`SnapshotTests`**: nur neue Methoden anhängen (`testRenderRemoteGroup` K5, danach `testRenderAgentsTabs` K6 – K6 läuft
erst nach Z5), gleiche Schutzregel (Skip ohne `HEADROOM_SNAPSHOTS`/`CFFIXED_USER_HOME`).

---

## K0 – Format-Erweiterung und `QueryText`

**Ziel:** Fern-Gruppe und Fern-Zeilen brauchen `gpuPct`, `dcInWatts`, `model`, `effort`, `subagents`; `QueryDecode` braucht
die Textbereinigung im Core. Erst danach können die roten Tests gegen echte Antworten geschrieben werden.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts. **zweitblick:** Z0.

**Abnahme:** `swift test 2>&1 | tail -3` → `Executed 320 tests, … 0 failures`; Diff-Stichprobe `QueryState.agents`:
keine `description`, keine `subagents`-Namen; `AgentSessions.swift`: `AgentText.clean` ist ein Einzeiler.

**Dateien:**
- neu `Sources/HeadroomQueryCore/QueryText.swift` – laut Vertrag.
- geändert `Sources/Headroom/AgentSessions.swift` – nur `enum AgentText` (Wrapper, `import HeadroomQueryCore`).
- geändert `Sources/HeadroomQueryCore/QueryProtocol.swift` – `QuerySystem`, `QueryAgent`, `ResponseWire`-Kodierung.
- geändert `Sources/Headroom/QueryState.swift` – `system(...)`, `modelAlias`, `effortValue`, `agents(report:)`,
  Kopfkommentar „Abbildung“ (E7 erweitert, E21 bleibt) und der Doc-Kommentar über `agents(report:)` (er nennt heute
  `subagents`, `model` als verboten – neu: `model`/`effort` als Alias aus Whitelist, `subagents` nur als Zahl; nie
  `description`, nie Subagent-Namen/-Typen, `activity`, `role`, `childCPUPercent`, `load`).
- geändert `Sources/Headroom/MonitorModel.swift` – **nur** der Aufruf `QueryState.system(sample: fresh, cpu: cpuReading, …)`
  (Anker `queryState.update(system:`): `gpu: gpuReading` ergänzen.
- Tests: `Tests/HeadroomTests/QueryProtocolTests.swift` (`testResponseFieldsAndNulls`, `testResponseAgentFields`:
  Schlüsselmengen um die neuen Felder erweitert, neue Felder `NSNull`/`0`; neu `testResponseNewFieldsEncoded`),
  `Tests/HeadroomTests/QueryStateTests.swift` (neu `testSystemCarriesGPUAndDCIn`, `testAgentsMapModelEffortSubagents`;
  **geändert** der bestehende `testAgentsNeverCarryAgentDetails` (Befund 2): erwartete Schlüsselmenge genau
  `["tool", "project", "chat", "status", "ram", "cpuPct", "procs", "model", "effort", "subagents"]`; verbotene Texte nur
  noch `["private-task-zz", "umsetzer", "loadpart-zz", "description"]` – `"Opus"` und `"xhigh"` raus, weil `model`/`effort`
  jetzt erlaubt sind; Name und übriger Aufbau bleiben. Kein eigener `testAgentsNeverCarryDescription`), neu `Tests/HeadroomTests/QueryTextTests.swift` (4: `testRemovesLineAndParagraphSeparators`,
  `testCombiningFloodIsCapped` (`"a" + 10 000 × U+0301`, max 80 → ≤ 320 Scalars), `testLocalCleanUnchanged` (die fünf
  Fälle aus `AgentSessionTests` Z. ~122–126 über `QueryText.clean(_, maxLength: 60)` gleich), `testHostLimit40`).
- nicht anfassen: alles andere; `AgentSessionTests.swift` bleibt unverändert grün.

**Vorbild:** `QueryState.agents(report:)` (Bau) und `QueryProtocolTests.testResponseAgentFields` (Golden-Prüfung).
**Lesepaket:** dieser Abschnitt + „Vertrag“ + „Für alle Karten“; `Sources/HeadroomQueryCore/QueryProtocol.swift` (ganz,
306 Z.); `Sources/Headroom/QueryState.swift` (ganz); `Sources/Headroom/AgentSessions.swift` Z. 1–30;
`Sources/Headroom/AgentWork.swift` Z. 1–40 (`ModelInfo`, `ModelName`); `Tests/HeadroomTests/QueryProtocolTests.swift`
Z. 100–175; `Tests/HeadroomTests/QueryStateTests.swift` (ganz); `Sources/Headroom/SystemSamplers.swift` Z. 128–140.

**Schritte:** 1. Tests schreiben/erweitern (rot). 2. `QueryText` + Wrapper. 3. Felder + Kodierung (Schlüssel immer).
4. `QueryState`-Abbildung: `modelAlias("Opus 5.5") == "opus"`, `modelAlias("Gpt 5") == nil`, `effortValue("xhigh") ==
"xhigh"`, `effortValue("ultra") == nil`. 5. Aufruf in `MonitorModel`. 6. Gesamtlauf.

**Fertig wenn:** `swift test --filter "QueryProtocolTests|QueryStateTests|QueryTextTests|AgentSessionTests" 2>&1 | tail -1`
→ `… 0 failures`; Gesamtlauf `Executed 320 tests` (313 + 1 QueryProtocol + 2 QueryState + 4 QueryText).

**Grenzen:** `v` bleibt 1, kein Schlüssel umbenannt, kein `tempC`, `pressure` bleibt `sample.level.rawValue` (1/2/4).
Server/Client-Code unverändert. Stopp: Ein bestehender Server-/Client-Test wird durch die neuen Schlüssel rot und ist nicht
`testResponseFieldsAndNulls`/`testResponseAgentFields`/`testAgentsNeverCarryAgentDetails` → nicht anpassen, melden.

---

## K1a – `QueryDecode`-Tests rot, Gerüst

**Ziel:** Alle Regeln §4 als Tests, bevor die Prüfung steht (Konzept §10B).
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z0 · **parallel zu** K1b · **zweitblick:** Z1 (gesammelt).

**Abnahme:** `swift build` → `Build complete!`; rot-Liste nennt nur `QueryDecodeTests`; Gerüst gibt immer
`.failure(.failed)` zurück.

**Dateien:** neu `Sources/HeadroomQueryCore/QueryDecode.swift` (Gerüst: alle Typen vollständig mit `public init`,
`outcome` → `.failure(.failed)`, Kopfkommentar „Gerüst K1a, Inhalt K2 (M-N1)“); neu
`Tests/HeadroomTests/QueryDecodeTests.swift` (22 Tests). Sonst nichts.

**Tests** (Hilfe `valid(agents: Int)` baut die Antwort mit `QueryResponse(...).encoded()` aus K0; `now` fest
`Date(timeIntervalSince1970: 1_800_000_000)`, `at` = 1_800_000_000; `run(_ data, exit: 0)` ruft `outcome`):
1 `testDecodesValidResponse` (alle Felder, Strings gleich) · 2 `testOversizeRejected` (2 MB + 1 Byte → `.badResponse`;
`truncated: true` mit kleiner Antwort → `.badResponse`) · 3 `testBrokenJSONRejected` · 4 `testTwoLinesRejected` (zwei
gültige Objekte, `\n` mitten drin) · 5 `testEmptyRejected` · 6 `testRootArrayRejected` · 7 `testDepthLimit` (65 Ebenen →
`.badResponse`, 64 → kein Absturz; 200 Agenten + 200 Apps → Erfolg, beweist Tiefe statt Klammerzahl) ·
8 `testVersionVariants` (`v` 2, `"1"`, `true`, `1.5`, fehlt → `.badVersion`) · 9 `testNumbersOutOfRangeBecomeNil`
(`NaN`/`Infinity` als Literale ungültig → ganze Antwort `.badResponse`; negative, `1e300`, `cpuPct` > cores × 105,
`pressure` 0 und 3 → `nil`, `pressure` 1/2/4 → bleibt 1/2/4 (Positivkontrolle, Befund 1), `cores` 0/2000, `watts` 2001,
`procs` 100001, `subagents` 10001 → je Feld `nil`, Rest bleibt) ·
10 `testTextsCleanedAndCapped` (`\u0000`, `\n`, U+202E, U+2028, 10 000 Zeichen → bereinigt, `chat` ≤ 80, `host` ≤ 40) ·
11 `testUnknownToolDropsRow` · 12 `testStatusWhitelist` (`working` → nil) · 13 `testAgentAndAppLimit` (201 → 200) ·
14 `testErrorResponseExit1` (`{"error":"bad-since","v":1}` Exit 1 → `.serverError(.badSince)`) ·
15 `testUnknownErrorCode` (→ `.serverError(.unknown)`) · 16 `testOtherExitNeverDecoded` (gültige Antwort mit Exit 2 →
`.failed`; Exit 1 mit gültiger Nicht-Fehler-Antwort → `.failed`; Positivkontrolle: dieselbe Antwort mit Exit 0 → Erfolg) · 17 `testExitCodeMapping` (3, 127, 255, `timedOut`,
`exitCode nil`, 9) · 18 `testOldServerMissingNewFields` (ohne `gpuPct`/`dcInWatts`/`model`/`effort`/`subagents` → nil) ·
19 `testUnknownFieldsIgnored` (`history` mit Müll, Zusatzschlüssel → Erfolg) · 20 `testReceivedAtAndClock` (`at` ± 1 h + 1 s →
`clockDiffers`, ± 1 Jahr → `clockDiffers`, genau 3600 → false; `receivedAt` == übergebenes Datum) ·
21 `testFuzzNeverCrashes` (Positivkontrolle zuerst: unveränderte Antwort → Erfolg; dann 200 Varianten mit festem Seed
(eigener LCG im Test, kein `random()`): Byte ersetzen/löschen/verdoppeln → jedes Ergebnis ohne Absturz) ·
22 `testModelEffortWhitelist` (`"gpt"`, `"OPUS"`, `"ultra"` → nil).

**Vorbild:** `Tests/HeadroomTests/QueryProtocolTests.swift` (Aufbau, `JSONSerialization`-Prüfungen).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept `ai-dashboard-mn1.md` §4; `QueryProtocol.swift`
Z. 1–165; `QueryProtocolTests.swift` Z. 1–60.

**Fertig wenn:** `swift test 2>&1 | grep -E "error: -\[|failed \(" | grep -v QueryDecodeTests` leer;
`swift test --filter QueryDecodeTests 2>&1 | tail -1` → `Executed 22 tests, with 22 failures` (im Gerüst ist kein Test
ganz grün: jeder hat eine Positivkontrolle; ist einer grün → Positivkontrolle ergänzen). Gesamtlauf: `Executed 342 tests`.

**Grenzen:** Kein Inhalt in `QueryDecode`. Stopp: ein Sollwert lässt sich aus Vertrag/Konzept nicht eindeutig ableiten →
nicht raten, Test weglassen, melden.

---

## K1b – Host-Liste und SSH-Aufruf: Tests rot, Gerüst

**Ziel:** Konzept §10A (Alias, Aufruf, Pfad, Umgebung, ControlPath, Defaults, `~/.ssh`, Include) als Tests.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z0 · **parallel zu** K1a · **zweitblick:** Z1.

**Abnahme:** rot-Liste nennt nur `RemoteHostListTests`, `SSHCommandTests` (und ggf. `QueryDecodeTests` aus K1a);
`grep -n "usr/bin/ssh" Tests/HeadroomTests/*.swift` zeigt nur Vergleichswerte, keinen Start.

**Dateien:** neu `Sources/Headroom/RemoteHostList.swift`, `Sources/Headroom/SSHRunner.swift` (Gerüste: Konstanten
vollständig, Funktionen → `false`/`[]`/`nil`/`[:]`; `SSHRunner.run` ruft completion sofort mit
`TransportResult(exitCode: nil, stdout: Data(), truncated: false, timedOut: false)`); neu
`Tests/HeadroomTests/RemoteHostListTests.swift` (8), `Tests/HeadroomTests/SSHCommandTests.swift` (7).

**Tests – `RemoteHostListTests`:** 1 `testBadAliasesRejected` (`a;b`, `a b`, `-oProxyCommand=x`, `-a`, `$(x)`, `a'b`, `""`,
64 × `a`, `mäc`, `*`, `?`, `!x` → false; `mbp`, `hermes-server`, 63 × `a` → true) · 2 `testParseHostLinesOnly` (`Host mbp
other`, `host=x`, `  Host *.lan !y`, `Match host z`, `HostName ignored`, `ProxyCommand evil` → hosts `[mbp, other, x]`) ·
3 `testIncludeInsideSSHDirectory` (Temp-Ordner als sshDirectory: `Include conf.d/*`, Tiefe 3 gelesen) ·
4 `testIncludeOutsideSkipped` (`Include /etc/hosts`, `../x`, Symlink nach außen, Datei 256 KB + 1, Tiefe 4, Datei mit
`ownUID: getuid() + 1` → übersprungen; Positivkontrolle: dieselbe config hat zusätzlich `Include ok.conf` (im Ordner,
`Host inside`) → Ergebnis genau `["inside"]` plus die Hosts der config selbst) · 5 `testEnabledFromDefaults` (Nicht-Array, böser Alias, nicht in `available`,
Dublette, 4 Einträge → gefiltert, Reihenfolge stored, ≤ 3) · 6 `testPathsFromDefaults` (Nicht-Dictionary, böser Pfad,
böser Alias → verworfen; Positivkontrolle: `["mbp": "/Applications/Headroom.app/Contents/MacOS/headroom-query"]` bleibt
genau erhalten, auch gemischt mit bösen Paaren) · 7 `testRemotePathRule` (`'`, `;`, `$`, `` ` ``, `\`, `/a/../b`, `/a\nb`, `rel/x`, 201 Zeichen
→ false; Standardpfad, `/Users/x/Headroom 2.app/q`, 200 Zeichen → true) · 8 `testSSHDirectorySafety` (fehlt; Datei statt
Ordner; Symlink; 0o775; `ownUID + 1` → false; 0o700, 0o755 → true).
**Tests – `SSHCommandTests`:** 9 `testGoldenArguments` (Vertrag, Reuse an, `agents: false`; `executable` ==
`/usr/bin/ssh`) · 10 `testDoubleDashAndNoShell` (`--` direkt vor Alias; Alias genau einmal, Index = `--`+1; Fernbefehl
genau einmal, letzter; kein `-c`, kein `sh`, kein `bash`) · 11 `testSecondDoorRejects` (`query` mit bösem Alias bzw.
Pfad → nil, auch wenn `RemoteHostList` umgangen; Positivkontrolle: `mbp` + Standardpfad → nicht nil) · 12 `testChildEnvironment` (Vater mit `ANTHROPIC_API_KEY`,
`SSH_ASKPASS`, `DISPLAY`, `SSH_AUTH_SOCK` → genau 4 Schlüssel; ohne `SSH_AUTH_SOCK` → 3) ·
13 `testControlPathLength` (Heimordner 30 Zeichen: Reuse an und `30 + 9 + 40 + 17 ≤ 103`; 37 an; 38 aus →
Golden mit `ControlMaster=no`, `ControlPath=none`, ohne `ControlPersist`) · 14 `testRemoteCommand` (`agents: true` →
`'<pfad>' --agents`; nie `--since`; Argumente enthalten `UpdateHostKeys=no`, `LogLevel=ERROR`) ·
15 `testExitMaster` (Golden; Reuse aus → nil; böser Alias `-oProxyCommand=x` bzw. `a;b` → nil (zweite Tür, Befund 12)).

**Vorbild:** `QueryServerTests.testDirectoryModeRule` (Ordnerrechte, `ownUID`-Parameter).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §2 (E1–E6); `QueryServerTests.swift` nur
`testDirectoryModeRule` und `testForeignOwnerIsRefused` (per `grep -n` finden).

**Fertig wenn:** `swift build` grün; rot-Liste enthält genau die Klassen oben; `swift test --filter
"RemoteHostListTests|SSHCommandTests" 2>&1 | tail -1` → `Executed 15 tests, with 15 failures` (jeder Test hat eine
Positivkontrolle). Gesamtlauf nach K1a + K1b: `Executed 357 tests`.

**Grenzen:** Kein Inhalt in den Gerüsten, kein Prozessstart. Stopp: Test bräuchte root oder echtes `~/.ssh` → melden.

---

## K1c – Prozess- und Zustandstests rot, Gerüst `RemoteMonitor`

**Ziel:** Konzept §10C: echte Prozesse (Frist, SIGKILL, Pipes, PID) und Zustand/Takt mit Fake-Transport.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** K1a, K1b · **zweitblick:** Z1.

**Abnahme:** rot-Liste zusätzlich `SSHRunnerProcessTests`, `RemoteMonitorTests`; Laufzeit beider Klassen im Gerüst
≤ 90 s (Befund 8: dort laufen die Erwartungen in ihre Frist), nach K3/K4 ≤ 30 s.

**Dateien:** neu `Sources/Headroom/RemoteMonitor.swift` (Gerüst: Typen vollständig, `reduce` gibt `state` zurück,
`causeText` → `""`, `interval` → nil, `watchdogLimit` = 8, sonst leer); neu
`Tests/HeadroomTests/SSHRunnerProcessTests.swift` (9), `Tests/HeadroomTests/RemoteMonitorTests.swift` (12), darin
`FakeTransport` (zählt Aufrufe und `exitMaster`-Aufrufe anhand `arguments.contains("-O")`, zählt `cancel()` je Handle,
kann blockieren (nie antworten), liefert vorgegebene `TransportResult`s **auf einem Hintergrundfaden**
(`DispatchQueue.global().async`), damit `shutdown` nicht auf den Hauptfaden wartet) und Fake-`NotificationCenter`.
**Erwartungsfristen (Befund 8):** `RemoteMonitorTests` je `XCTestExpectation` 2 s; `SSHRunnerProcessTests` 6 s.

**Tests – `SSHRunnerProcessTests`** (`SSHInvocation(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c",
"<skript>"], environment: [:])` nur im Test; Frist im Test 1 s (außer Test 18), `killGrace` 0,5 s; `signal`-Hook zählt
Aufrufe und ruft echtes `kill`; im Skript nur absolute Pfade, Befund 15):
1 `testHangingProcessIsReaped` (`exec /bin/sleep 30` → `timedOut`, nach Frist + 2 s `kill(pid, 0)` → `ESRCH`; die PID liefert
der Hook) · 2 `testIgnoresTermGetsKill` (`trap '' TERM; while :; do :; done` → SIGKILL gezählt, eingesammelt) ·
3 `testStderrFloodDoesNotBlock` (`/bin/dd if=/dev/zero bs=1024 count=1024 1>&2 2>/dev/null; echo '{"v":1}'` – 1 MB auf
stderr, dann Antwort auf stdout, Exit 0 → `exitCode 0`, stdout == `{"v":1}\n`, in < 3 s) · 4 `testStdoutOverLimit`
(`/bin/dd if=/dev/zero bs=1048576 count=3 2>/dev/null` → `truncated`, stdout ≤ 2 MB + 1, Ende < 3 s) ·
5 `testNoSignalAfterExit` (`exit 0` sofort, Frist läuft ab → Hook-Zähler 0; Positivkontrolle `exitCode == 0`) ·
6 `testStdinIsDevNull` (`/bin/cat` → endet sofort, stdout leer, Exit 0) ·
18 `testGrandchildHoldingPipeStillCompletes` (Befund 3; Frist 5 s: `(/bin/sleep 30 &); echo ok` → completion genau einmal
in < 3 s, `exitCode 0`, stdout == `ok\n`, `timedOut == false`) · 19 `testLaunchFailureCompletesOnce` (Befund 11;
`executable` `/nonexistent/headroom-test` → completion genau einmal, `exitCode nil`; 1 s nach der ersten kein zweiter Aufruf;
Positivkontrolle im selben Test: `/bin/sh -c "exit 0"` → `exitCode 0`) · 20 `testSignalEndIsNil` (Befund 11;
`kill -QUIT $$` → `exitCode nil` (nicht 3); Positivkontrolle `exit 3` → `exitCode 3`).
**Tests – `RemoteMonitorTests`** (`startsTimer: false`, `tick()` von Hand, Uhr injiziert, Warten auf Hauptfaden mit
`XCTestExpectation`): 7 `testGrayOnlyAfterTwoFailures` (1 Fehlschlag → `.stale`, Snapshot bleibt gleich; 2 → `.offline`) ·
8 `testSuccessResets` · 9 `testCauseMapping` (Exit 3/127/255/`timedOut` → Ursache + Text; Trust-Zusatz nur ohne
`everSucceeded`) · 10 `testOneRunningPerHost` (blockierender Fake, zwei `tick()` → ein Aufruf) · 11 `testCadence` (keine
Hosts → nil, kein Aufruf bei `tick()`; Items → 15, `wantsAgents` false, Argumente ohne `--agents`; Dashboard → 5 und
`--agents`) · 12 `testPauseAndResume` (je Paar Schlaf, Bildschirmschlaf, Sperre: Pause → `tick()` ruft nichts;
Gegenstück → sofort ein Aufruf) · 13 `testDeselectCancelsAndExitsMaster` (Host mit gestarteter Abfrage abwählen → `cancel` 1, `exitMaster` 1; Host ohne je
gestartete Abfrage abwählen → `exitMaster` 0, Befund 9) · 14 `testShutdownExitsEveryHost` (zwei Hosts je ein `tick()`
→ `exitMaster` je Host genau 1; mit Fake, der auf `-O exit` nie antwortet, kehrt `shutdown()` nach ≤ 2,5 s zurück (Zeit
messen); Host ohne gestartete Abfrage → kein `exitMaster`) ·
15 `testUnsafeSSHDirectoryNoQuery` (`sshDirectorySafe: { false }` → kein Aufruf, `failure == .unsafeSSHDirectory`) ·
16 `testReceivedTimeIsLocal` (Fern-`at` + 1 Jahr: `snapshot.receivedAt` == injizierte Uhr) ·
17 `testInvalidPathFallsBackOrFails` (Pfad aus `configure` ungültig → Standardpfad in den Argumenten) ·
21 `testWatchdogFreesHost` (Befund 3; nie antwortender Fake, Uhr injiziert: `tick()` bei t0 → 1 Aufruf; t0 + 7 s → weiter
1; t0 + 9 s → `cancel` 1, `failure == .timeout`, 2 Aufrufe; danach liefert der Fake die **erste** Completion nach →
Zustand unverändert (alte Nummer verworfen)).

**Vorbild:** `Tests/HeadroomTests/QueryStateTests.swift` (Uhr-Injektion), `QueryServerTests` (Zeitgrenzen).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §5; `Sources/Headroom/SSHRunner.swift` (Gerüst);
`Sources/HeadroomQueryCore/QueryDecode.swift` (Gerüst); `QueryStateTests.swift` Z. 1–60.

**Fertig wenn:** `swift build` grün; `swift test --filter "SSHRunnerProcessTests|RemoteMonitorTests" 2>&1 | tail -1` →
`Executed 21 tests, with 21 failures` (jeder Test hat eine im Gerüst rote Positivkontrolle); alte Tests grün; Gesamtlauf
`Executed 378 tests`.

**Grenzen:** `/bin/sh -c` **nur** in Testdateien. Erwartungsfristen genau 2 s bzw. 6 s, nicht länger. Stopp: Ein
Prozesstest bleibt im Gerüst hängen statt rot zu enden, oder die Laufzeit überschreitet 90 s → melden.

---

## K1d – Oberflächen-Tests rot, Gerüste Layout und Menüleiste

**Ziel:** Konzept §10D als reine Tests (Liste All, Reiter, Quit nur lokal, Plätze, Punkte, Bilder ohne Cache).
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** K1c · **zweitblick:** Z1.

**Abnahme:** rot-Liste zusätzlich `RemoteMenuBarTests`, `RemoteAgentsLayoutTests`; `AgentsLayoutTests`/`AgentsViewTests`
grün (der neue `AgentRow`-Fall bricht kein `switch`: in `AgentsView` vorläufig `case .remote: EmptyView()`);
`grep -n "static var" Sources/Headroom/RemoteMenuBar.swift` leer.

**Dateien:** neu `Sources/Headroom/RemoteMenuBar.swift` (Gerüst: `RemoteSlots` **vollständig** – reine Konstanten und
`assignment` sind trivial; **`cellSteps` vollständig** nach der Vertragsregel „Schritte“ (Befund 6: K6 braucht sie, K5
und K6 laufen dadurch nicht über dieselbe Funktion; Zellzuordnung wie `MenuBarController.step(of:in:)`); `image` → neues
`NSImage(size: .zero)` je Aufruf, `tooltip` → `""`, `drawKey` → `RemoteDrawKey(steps: [], watts: nil, dcInWatts: nil,
status: .unknown)`; `RemoteDrawKey` vollständig); geändert `Sources/Headroom/AgentsLayout.swift` (Gerüst:
`RemoteAgentRow`, Fall `.remote`, `AgentsTab`, Extension laut Vertrag mit Stubs `[]`/`.all`/`(rows: [], more: 0)`/nil/
`AgentsReserve()`; **`storageKey` vollständig** (`"all"`/`"local"`/`"host:<alias>"`), weil K5 ihn beim Klick braucht); geändert `Sources/Headroom/AgentsView.swift` (nur
`case .remote: EmptyView()` im `switch` der Zeilen, `AgentHostSection` um `remoteRows`/`notice`); geändert
`Sources/Headroom/MenuBarImages.swift` (nur `static var cachedCount: Int { cache.count }` in `StatusDot`, Testzugang);
neu `Tests/HeadroomTests/RemoteMenuBarTests.swift` (8), `Tests/HeadroomTests/RemoteAgentsLayoutTests.swift` (6).

**Tests – `RemoteAgentsLayoutTests`:** 1 `testAllMixesLocalAndRemote` (5 lokal + 6 fern → 8 Zeilen, `more == 3`; Busy vor
Idle über beide Quellen; IDs fern `remote:mbp:<index>`) · 2 `testQuitOnlyLocalLeftRunning` (`quitTarget` für `.remote` →
nil auch mit `isLocal: true`; für `.chat(leftRunning)` mit `isLocal: false` → nil; lokal → Chat) · 3 `testTabs` (ohne Host
→ `[]`; `"host:gone"` → `.all`; `"local"` → `.local`; Speicher-Schlüssel rund) · 4 `testReserveNeverShrinksOnTabSwitch`
(`needed(visibleRows: 8…)` dann `2` → `grown(to:)` bleibt 8) · 5 `testToolCounts` (Reihenfolge claude, codex, agy) ·
14 `testFrozenOnlyLocal` (Befund 16; lokal `a`, `b` (beide idle, `a` größer), fern 2 Zeilen busy; `frozen = ["remote:mbp:1",
"b", "a"]` → erste Zeilen `b`, `a`, danach die Fern-Zeilen frisch sortiert (busy vor idle gilt für den Rest);
Positivkontrolle `frozen: nil` → Fern-busy vor lokal).
**Tests – `RemoteMenuBarTests`** (`@MainActor`; 6, 7, 8, 12 sind im Gerüst erwartet grün): 6 `testSlotPlan` (`creationOrder == [2,1,0]`; `assignment(["a","b"])
== ["a","b",nil]`; 4 Aliase → nur 3) · 7 `testCellsLikeLocal` (`DotLayout.cells` für `.two`/`.three` → gleiche Zellzahl
und Reihenfolge wie lokal; `cellSteps` Länge = Zellen) · 8 `testStepsFromSystem` (pressure 4 → RAM-Stufe wie lokal bei `.critical`; pressure 1 →
wie `.normal`; pressure `nil` → RAM-Schritt nil; `cpuPct` 800/`cores` 8 → CPU-Last 1; gpu 50; `.offline`/`.unknown` →
alle nil; Sollwerte über dieselben Funktionen `LoadStep.step`/`Load.ram` gerechnet, nicht als Zahl geraten) · 9 `testImageSizes` (ok mit dcIn: Breite = Zellen ×
13 + 6 + Wattbreite; ohne dcIn schmaler (einzeilig); ohne Watt: Breite = Zellen × 13; `.offline` → mit „—“;
`isTemplate == false`) · 10 `testNoCacheGrowth` (Befund 13: zweimal `image` mit **gleichem** Zustand → `!==` (kein
Watt-Bild-Cache); 100 Watt-Wechsel bei gleichen Stufen → `StatusDot.cachedCount` höchstens um die Zahl verschiedener
Schritt-Folgen gewachsen; Positivkontrolle `image(...).size.width > 0`) · 11 `testTooltip` (Alias in Zeile 1; `.offline` nennt Ursache-Text; `clockDiffers` → „clock differs“;
kein Fern-Rohtext) · 12 `testNoHostsNoSlotVisible` (`assignment([])` alle nil) · 13 `testDrawKeyIgnoresReceivedAt` (Befund 13; gleicher
Zustand, `receivedAt` + 15 s → gleicher Schlüssel; `watts` 12,1 → 12,4 gleich; 12,4 → 12,6 verschieden; Status
`.ok` → `.stale` verschieden; Schritte geändert → verschieden).

**Vorbild:** `Tests/HeadroomTests/AgentsLayoutTests.swift`, `Tests/HeadroomTests/LoadDotTests.swift`.
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §6, §7; `AgentsLayout.swift` (ganz, 193 Z.);
`AgentsView.swift` Z. 1–23 und 318–377; `MenuBarDots.swift` (ganz); `MenuBarImages.swift` Z. 99–220;
`MenuBarController.swift` Z. 360–382 (`step(of:in:)`); `AgentsLayoutTests.swift` Z. 1–60; `Bands.swift` Z. 181–300.

**Fertig wenn:** `swift build` grün; `swift test --filter "RemoteMenuBarTests|RemoteAgentsLayoutTests" 2>&1 | tail -1` →
`Executed 14 tests, with 10 failures` (grün genau 6, 7, 8, 12); Gesamtlauf `Executed 392 tests` mit Fehlern nur in den
sieben neuen Klassen.

**Grenzen:** `StatusDot`-Cache-Regeln nicht ändern (nur Lesezugriff). Kein `static var` in `RemoteMenuBar.swift`. Stopp:
`AgentRow`-Erweiterung bricht bestehende Tests, oder ein anderer Test als 6, 7, 8, 12 ist im Gerüst grün → melden, nicht
umbauen.

**Z1 (zweitblick auf K1a–K1d):** Vollständigkeit gegen §10 A–D, Sollwerte gegen Vertrag, keine echten ssh-Starts,
Testlaufzeiten. Befunde → Fix-Karte K1e (nur Tests), dann weiter.

---

## K2 – `QueryDecode`

**Ziel:** Fernantwort sicher prüfen (Konzept §4) – die einzige Tür, durch die Fern-Daten in die App kommen.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z1 · **zweitblick:** Z2.

**Abnahme:** `swift test --filter QueryDecodeTests` grün; Diff nur in `QueryDecode.swift`; kein `try!`, kein `as!`,
kein Erzwingen von Optionals.

**Dateien:** geändert `Sources/HeadroomQueryCore/QueryDecode.swift`. Nichts sonst (Tests nicht ändern).
**Schritte:** Reihenfolge §4 genau: Größe → eine Zeile (ein abschließendes `\n` erlaubt) → Tiefe (Zähler `{[` +1, `}]` −1
außerhalb von Strings, `\"` beachten, > 64 → `.badResponse`) → `JSONSerialization` → Wurzel Objekt → Exit-Zweig (Vertrag)
→ `v` ganzzahlig 1 (`QueryWire.integer`) → Felder einzeln. Zahlen über `NSNumber`: Bool-NSNumbers abweisen
(`CFGetTypeID == CFBooleanGetTypeID`), nicht endlich/negativ/außer Bereich → nil; `pressure` nur ganzzahlig und ∈ {1, 2, 4}
(Befund 1).
**Vorbild:** `QueryRequest.parse` und `QueryWire` in `QueryProtocol.swift`.
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §4; `QueryProtocol.swift` (ganz);
`QueryDecode.swift`; `QueryDecodeTests.swift`.

**Fertig wenn:** `swift test --filter QueryDecodeTests 2>&1 | tail -1` → `Executed 22 tests, with 0 failures`;
Gesamtlauf: Fehler nur noch in den sechs anderen neuen Klassen.

**Grenzen:** Kein `print`/Log, keine Rohtexte in Fehlern, kein AppKit. Stopp: Ein Test verlangt Verhalten gegen den
Vertrag → nicht ändern, melden.

---

## K3 – `RemoteHostList`, `SSHCommand`, `SSHRunner`

**Ziel:** Der einzige Prozessstart der App: feste Argumente, zwei Türen, Frist ohne Zombie und ohne fremde PID (E1–E6, §5).
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z2 · **zweitblick:** Z3.

**Abnahme:** die drei Testklassen grün; `grep -rn "Process()" Sources/Headroom` **neu** nur in `SSHRunner.swift` (ältere Starts: `ChargeLimitInstaller`, `ProcessScanner`,
`CloseEverything`); `grep -n "/bin/sh\|\"-c\"" Sources/Headroom/SSHRunner.swift Sources/Headroom/RemoteHostList.swift` leer; Diff-Stichprobe: `signal(` nur unter dem Lock mit `reaped`-Prüfung.

**Dateien:** geändert `Sources/Headroom/RemoteHostList.swift`, `Sources/Headroom/SSHRunner.swift`. Nichts sonst.
**Schritte:** 1. `RemoteHostList`: Zeilen `keyword[ \t=]+args` (Schlüsselwort ohne Groß/Klein), nur `Host`/`Include`;
Include: `~/` → sshDirectory-Eltern-Home, relativ → unter sshDirectory, Glob nur `*` im letzten Teil (`fnmatch`), danach
`realpath`-Präfix gleich sshDirectory (Symlink hinaus → weg), `lstat`: reguläre Datei, `st_uid == ownUID`,
≤ 256 KB; Tiefe zählt ab config = 0, > 3 weg; Zyklen über besuchte Pfade. 2. `SSHCommand` laut Golden. 3. `SSHRunner`:
`Process`, `terminationHandler` setzt `reaped` unter `NSLock`; zwei Lesefäden (`DispatchQueue.global(qos: .utility)`);
Frist mit `DispatchQueue.global().asyncAfter`; `TransportHandle.cancel` = gleicher Pfad wie Frist ohne `timedOut`.
4. Abschluss genau nach Vertrag „Runner (fest)“: Lesen mit `poll` + Merker `stopReading`, 0,5-s-Regel nach
`terminationHandler` (Enkel hält die Pipe, Befund 3), Merker `completed` (genau einmal), `Process.run()`-Fehler → einmal
`exitCode nil`, `.uncaughtSignal` → `exitCode nil` (Befund 11). 5. `SSHCommand.exitMaster` prüft den Alias mit
`RemoteHostList.isValidAlias` (zweite Tür, Befund 12).
**Vorbild:** `QueryClient.run` (`QueryClient.swift`: Frist, Lesegrenze, Aufräumen).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §2, §5 (Frist); `QueryClient.swift` (ganz,
206 Z.); beide Quell- und drei Testdateien (`RemoteHostListTests`, `SSHCommandTests`, `SSHRunnerProcessTests`).

**Fertig wenn:** `swift test --filter "RemoteHostListTests|SSHCommandTests|SSHRunnerProcessTests" 2>&1 | tail -1` →
`Executed 24 tests, with 0 failures` (8 + 7 + 9); Gesamtlauf `Executed 392 tests`, rot nur `RemoteMonitorTests`,
`RemoteMenuBarTests`, `RemoteAgentsLayoutTests`.

**Grenzen:** Kein Weiterreichen der Vater-Umgebung, kein PATH-Lookup, stderr nie nach außen, kein `close()` auf einem fd,
auf dem ein anderer Faden liest. Stopp: SIGKILL ginge nur ohne Lock oder per `waitUntilExit` + `kill`, oder Test 18 lässt
sich nur mit Schließen fremder fds grün bekommen → nicht so bauen, melden.

---

## K4 – `RemoteMonitor` und Anschluss im Modell

**Ziel:** Takt, Zustand, Fehlerregel und Ruhe (Konzept §5), dazu die Einstellungen im Modell, damit K5–K7 nur noch
Oberfläche sind.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z3 · **zweitblick:** Z4.

**Abnahme:** `RemoteMonitorTests` grün, Gesamtlauf rot nur `RemoteMenuBarTests`, `RemoteAgentsLayoutTests`; Diff in
`MonitorModel.swift` ≤ ~110 Zeilen, nur an den Ankern unten; `grep -n '"remoteHosts"' Sources/Headroom/MonitorModel.swift`:
`defaults.set` nur in `setRemoteHost` (Befund 14); `shutdown` wartet nie über `DispatchQueue.main` (Diff-Stichprobe).

**Dateien:** geändert `Sources/Headroom/RemoteMonitor.swift`; geändert `Sources/Headroom/MonitorModel.swift`
(**Datei > 1 500 Zeilen – nur diese Anker:** neben `let queryState = QueryState()` die Eigenschaften laut Vertrag; im
`private init()` Erzeugen von `remote` (mit `SSHRunner()`, `sshDirectorySafe: { RemoteHostList.sshDirectoryIsSafe(…) }`),
Lesen der Defaults, `onUpdate` → `remoteStates`; in `updateAgentCadence()` bzw. dort, wo `agentsDashboardOpen` gesetzt
wird, `remote.setDemand(...)`; neue Funktionen am Ende der Klasse unter `// MARK: Fernrechner (M-N1)`; in
`agentsDashboardOpened`/`agentsDashboardClosed` je eine Zeile `agentVisibleRows = 0`; in `fitAgentListToScreen` nur das
Argument `used:` (Vertrag „Reserve“)); geändert
`Sources/Headroom/HeadroomApp.swift` (nur `applicationWillTerminate`: `remote.shutdown()` **nach** `flushPersistence()` und `queryServer?.stop()` – Review 2, Befund 1: die neue Instanz wartet nur 2 s auf die alte, danach lädt sie den Verlauf; ein `shutdown` (bis 2 s) vor dem Sichern würde genau den Überschreib-Fehler aus `HeadroomApp.swift:42–44` wieder öffnen).
**Schritte:** `reduce`: Erfolg → `.ok`, `consecutiveFailures 0`, `everSucceeded true`, `failure nil`; Fehler → +1, 1 →
`.stale` (Snapshot bleibt), ≥ 2 → `.offline`; `.unsafeSSHDirectory` sofort `.offline`. `tick()`: je Host ohne laufende
Abfrage `SSHCommand.query(... agents: wantsAgents ...)`; nil → Zustand `.failed`; Completion → `QueryDecode.outcome(...,
receivedAt: clock())` → `reduce` → `onUpdate`. Timer nur, wenn `interval != nil`; Intervallwechsel stellt ihn um; ohne
Host/Pause aus. Wachhund, laufende Nummer je Host, Merker `startedMaster` und `shutdown` genau nach Vertrag (Befunde 3,
9). Modell: Reihenfolge im `init` und Defaults-Regel nach Vertrag (Befund 14: zuerst Host-Liste lesen, nie still
zurückschreiben); `growAgentReserve`, `agentVisibleRows`, `fitAgentListToScreen` nach Vertrag „Reserve“ (Befund 4);
`remoteItemsYielded` nur anlegen (setzt K5; `setRemoteHost` setzt ihn auf `false` zurück).
**Vorbild:** `MonitorModel.updateAgentCadence()` (Takt an/aus), `QueryState.setDemandHandler` (Faden-Sprung).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §5; `RemoteMonitor.swift`, `RemoteMonitorTests.swift`;
`MonitorModel.swift` nur Z. 230–250, 440–470, 520–600, 1010–1075, 1118–1180 und die Fundstellen von
`agentsDashboardOpen` (`grep -n`); `SharedViews.swift` Z. 200–212 (`listCeiling`); `AgentsLayout.swift` Z. 50–62,
145–165;
`HeadroomApp.swift` Z. 80–100.

**Fertig wenn:** `swift test --filter RemoteMonitorTests 2>&1 | tail -1` → `Executed 12 tests, with 0 failures`;
`swift build` grün; Gesamtlauf `Executed 392 tests`, rot nur in den zwei Oberflächen-Klassen.

**Grenzen:** `quitLeftRunning`, `// MARK: Beenden`, `AgentSampler`-Takt, `applyAgents`/`toggleAgentChat` unverändert;
kein Timer je Host; kein `group.wait` auf einer Completion, die über den Hauptfaden läuft. Stopp: Der
Anschluss bräuchte Änderungen außerhalb der genannten Anker in `MonitorModel` → Plan mit Zeilenbereichen melden.

---

## K5 – Menüleiste: drei Fern-Plätze

**Ziel:** Je aktivem Host eine Gruppe (Punkte + Watt) rechts der lokalen Items, ohne dynamisches Erzeugen (E9, §6).
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z4 · **parallel zu** K7 (K6 erst nach Z5) · **zweitblick:** Z5.

**Abnahme:** `RemoteMenuBarTests` grün; Diff-Stichprobe `install()`: Plätze 2, 1, 0 zuerst, lokale Zeiten je +1,05 s;
`removeItem`/`makeItem` für Fern-Plätze nur in `install`; `itemBlocks()` unverändert (Fern-Items zählen nicht zur
Segment-Übernahme); Neuzeichnen nur, wenn `RemoteMenuBar.drawKey` sich ändert; `checkDotsItem`: Fern-Items weichen vor dem
Neuanlegen der Punkte; `note(...)` ohne Alias.

**Dateien:** geändert `Sources/Headroom/RemoteMenuBar.swift` (Inhalt); geändert `Sources/Headroom/MenuBarController.swift`
(`remoteItems: [NSStatusItem]` (3), Anlage in `install()` über `makeItem(named: "remote.\(i)")` mit sofort
`setItem(_, visible: false)`, Zeiten 0 / 0,35 / 0,7 s, danach Batterie 1,05, Temperatur 1,4, Watt 1,75, Punkte 2,1,
AI 2,45 s (**R2-4:** das letzte lokale Item entsteht dadurch 1,05 s später; die Churn-Sperre von 5 s (`MenuBarController.swift:762`) reicht damit bis ≥ 7,45 s, die Start-Übernahme `scheduleAdopt` bei 6 s + 0,35 s würde still übersprungen – darum ihren Zeitpunkt um +1,05 s verschieben und im Abnahmetest/Gerätetest „Anordnung nach Start übernommen“ prüfen); Beobachter auf `model.$remoteStates`, `model.$remoteHosts`, `model.$dotStyle`/`$metricOrder`/`$visibleDots`
(Neuzeichnen); `isStatusWindow` um die Fern-Items; `@objc remoteClicked(_:)` öffnet die Blase wie `aiClicked`, setzt
vorher `model.agentsTab = AgentsLayout.storageKey(.host(alias))` (ab K1d fertig); `checkDotsItem` (Platzmangel, unten));
geändert `Tests/HeadroomTests/SnapshotTests.swift` (neu `testRenderRemoteGroup`: ok/stale/offline/unknown, mit und ohne
dcIn, als PNG).
**Neuzeichnen (Befund 13):** je Platz `private var lastDrawKey: [RemoteDrawKey?]` (3 Einträge, Instanz, nicht `static`).
Bei jedem Beobachter-Ereignis `drawKey(cells:state:)` bilden; nur wenn ≠ letztem Schlüssel → `image(...)` neu und
zuweisen. Tooltip/Barrierefreiheit-Label nur setzen, wenn der Text sich ändert (Muster `applyDotsTooltip`). Ein Wechsel
von `dotStyle`/`metricOrder`/`visibleDots` setzt `lastDrawKey` auf nil (neue Zellen).
**Platzmangel (Befund 5, [E] Fern rechts):** Das Punkte-Item darf nie zuerst weichen. In `checkDotsItem`, wenn
`hidden == true` und mindestens ein Fern-Item sichtbar ist und `model.remoteItemsYielded == false`: alle Fern-Items
`setItem(_, visible: false)`, `model.remoteItemsYielded = true`, `note("Punkte: versteckt — Fern-Items weichen")` (ohne
Alias) und `return` (kein Neuanlegen der Punkte in dieser Runde; die nächste Runde prüft erneut, erst dann greift die
bestehende Heilung). Solange `remoteItemsYielded == true`, blendet die Sichtbarkeitspflege keine Fern-Items ein. Zurück
auf `false` nur durch `setRemoteHost` (Nutzer ändert Hosts, K4) oder Neustart. Was macOS bei Platzmangel tatsächlich
verdrängt, ist headless nicht prüfbar – Gerätetest des Nutzers (K8).
**Aussehen (fest):** Bild = Punkte (`StatusDot.image(for: cellSteps)`, Zellbreite 13) · 6 pt · Watt. Watt zweizeilig wie
`TwoLineImage` (Schrift `MenuBarImages.doubleLineSize`, rechtsbündig, oben `"<dcIn>W"`, unten `"<watts>W"`, ganze Zahlen
gerundet); ohne `dcInWatts` einzeilig `"<watts>W"` (Schrift `singleLineSize`, senkrecht mittig); ohne `watts` kein
Watt-Teil; `.offline`/`.unknown` einzeilig „—“. Textfarbe `NSColor.labelColor`, **im** Zeichen-Closure gesetzt
(Bild `isTemplate = false` wegen farbiger Punkte, Text folgt so hell/dunkel). Höhe `MenuBarImages.height`. Kein
Kürzel/Name im Bild. `.stale` zeichnet den alten Snapshot. Tooltip = Barrierefreiheit-Label: Zeile 1 Alias,
dann „RAM <benutzt> of <gesamt>“, „CPU <n>%“, „GPU <n>%“, „<n> W“ (nur vorhandene), bei `.offline` der Ursache-Text, bei
`clockDiffers` „clock differs“.
**Vorbild:** `rebuildWattsItem()`/`redrawWatts` (Item-Pflege), `StatusDot.image(for:)`, `TwoLineImage.make`.
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §6; `MenuBarController.swift` Z. 1–160
(Aufbau, `makeItem`, `setItem`, `install`), 260–420 (`checkDotsItem`, `isStatusWindow`, `step(of:in:)`), 595–625, 720–745; `MenuBarImages.swift` Z. 1–100, 160–222;
`RemoteMenuBar.swift`, `RemoteMenuBarTests.swift`; `SnapshotTests.swift` Z. 55–80.

**Fertig wenn:** `swift test --filter RemoteMenuBarTests 2>&1 | tail -1` → `Executed 8 tests, with 0 failures`;
Gesamtlauf `Executed 393 tests` rot nur `RemoteAgentsLayoutTests` (K6 folgt nach Z5).

**Grenzen:** Keine Änderung an `StatusDot`/`WattsImage`/`TwoLineImage`, an `adoptMenuBarArrangement`/`itemBlocks`, an
den lokalen Item-Inhalten, an `cellSteps`/`RemoteSlots` (fertig aus K1d); in `checkDotsItem` nur der Fern-Zweig nach
`guard hidden else { return }` und vor `guard !healedThisEpisode`; kein `note(...)` mit Alias. Stopp: Layout-Rekursion oder Warnung beim Start im Testlauf
(`swift run` nicht nötig) bzw. die Zeitverschiebung bricht einen bestehenden Test → melden.

---

## K6 – Dashboard: Reiter, Liste All, Fern-Abschnitt

**Ziel:** Übersicht über alle Rechner (Konzept §7, Nutzerwunsch Plan M-N1): Reiter, gemeinsame Liste, Fern-Zeilen ohne
Quit.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z5 (Befund 6: gleiche `SnapshotTests.swift` wie K5) ·
**parallel zu** K7 · **zweitblick:** Z67.

**Abnahme:** `RemoteAgentsLayoutTests`, `AgentsLayoutTests`, `AgentsViewTests` grün; Diff-Stichprobe: `onQuit` wird nur
über `AgentsLayout.quitTarget` aufgerufen (`AgentChatRow.showsQuit`/`quitButton`); Fern-IDs nur aus `RemoteAgentRow.id`;
`agentReserve` nur über `model.growAgentReserve`; `allRows` ignoriert `remote:`-IDs in `frozen`.

**Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (Inhalt der Extension außer `storageKey` (fertig aus K1d);
`allRows` mit `frozen` nur für lokale IDs, Vertrag); geändert
`Sources/Headroom/AgentsView.swift` (`AgentsDashboard`: Reiterleiste unter dem Kopf, nur wenn `tabs` nicht leer;
`AgentsView`: Abschnitte aus `model.remoteStates`, `agentsTab`; neue `private struct RemoteAgentChatRow`;
`case .remote` statt `EmptyView`); geändert `Tests/HeadroomTests/SnapshotTests.swift` (neu `testRenderAgentsTabs`: All mit
3 lokalen + 3 Fern-Zeilen, Reiter mbp offline).
**Aussehen (fest):** Reiterleiste Höhe 30 (`AgentsLayout.tabBarHeight`), links bündig, Abstand 4; je Reiter Text 11 pt
`.medium`, Innenabstand 8 h / 3 v; gewählt `Nebula.ink` auf `RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10))`,
sonst `Nebula.mute`; darunter je Reiter eine 3-pt-Kapsel in Textbreite, geteilt nach `toolCounts` in
`AgentToolColor.claude/codex/agy` (leer: `Color.white.opacity(0.07)`); danach `Nebula.hair` 1 pt. Liste All: lokale Zeilen
wie heute (`AgentChatRow`), Fern-Zeilen gleiche Höhe 40 und Spalten; Rechnername in All als eigene Spalte 44 pt links
vom Titel, 10 pt, `Nebula.mute`, einzeilig, Ende abgeschnitten („This Mac“ lokal als „Mac“); danach höchstens
`AgentMoreRow(count:)` mit `more`. Fern-Zeile: Statuspunkt (busy = Scheibe in Werkzeugfarbe, waiting = wie lokal
waiting, sonst Ring), Werkzeug-Pille, Titel `project · chat` wie `AgentsLayout.label`, Untertitel `Modell · Stufe ·
n agents` (nur vorhandene Teile, „agents“ nur bei `subagents > 0`), Speicher-/CPU-Spalte über `MetricColumn` in
Werkzeugfarbe, CPU „—“ ohne Wert; nie aufklappbar, nie Quit. Fern-Abschnitt (Reiter `<alias>`): Kopf wie
`hostHeader` mit Alias, Punkten (Schritte aus `RemoteMenuBar.cellSteps` mit `DotLayout`-Zellen), Watt, RAM benutzt/gesamt;
kein Last-Block; `notice` statt Zeilen: `.unknown` „Waiting for first answer…“, `.offline` Ursache-Text, 12 pt
`Nebula.mute`, Höhe 40. **Höhe (Befund 4):** Die Ansicht zählt die sichtbaren Zeilen des gewählten Reiters
(`visibleRows` = gerenderte `AgentRow`s + 1 für `AgentMoreRow` + 1 für eine `notice`; leer → 1) und ruft bei
`onAppear` und `onChange(of: visibleRows)` `model.growAgentReserve(visibleRows:appsLine:)`; sie rechnet
`AgentsLayout.slots(reserve: model.agentReserve, used: visibleRows)` – dieselben Werte wie `fitAgentListToScreen`. Die
Reiterleiste liegt **über** dem Listenrahmen, nicht darin (sonst stimmt der Rand in `listCeiling` nicht). Kein direktes
Setzen von `agentReserve`. **R2-2:** Zusätzlich gibt es die reine Funktion `AgentsLayout.visibleRows(tab:report:remoteStates:)` (dieselbe Zählung wie die Ansicht, ohne SwiftUI); das Modell ruft sie in `agentsDashboardOpened` und bei jedem `agentsTab`-/Berichts-/`remoteStates`-Wechsel selbst, damit `agentVisibleRows` nicht von der Reihenfolge `onAppear` ↔ `syncAgentsDashboard` abhängt (sonst bleibt es nach `agentsDashboardOpened` bei 0 und die Fensterhöhe pendelt, vgl. `MonitorModel.swift:1026–1028`). Die Ansicht meldet weiter bei `onAppear`/`onChange` (Wachstum), die Funktion ist der Stand der Wahrheit. Test: Funktion für lokale/Fern-/All-Reiter, leer → 1, > 8 → 8 + More; Reihenfolge-Test (Öffnen setzt `agentVisibleRows` ohne `onAppear`).
**Vorbild:** `AgentChatRow`, `AgentHostSectionView.hostHeader`, `MetricColumn`.
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §7; `AgentsLayout.swift` (ganz);
`AgentsView.swift` (ganz, 710 Z.); `RemoteAgentsLayoutTests.swift`; `SnapshotTests.swift` Z. 75–120.

**Fertig wenn:** `swift test --filter "RemoteAgentsLayoutTests|AgentsLayoutTests|AgentsViewTests" 2>&1 | tail -1` →
`… 0 failures`; Gesamtlauf nach K5+K6 `Executed 394 tests, … 0 failures`.

**Grenzen:** Lokale Darstellung ohne Hosts bleibt Pixel-gleich (kein Reiter, keine Spalte). `MonitorModel` nicht ändern
(alles Nötige steht aus K4: `growAgentReserve`, `fitAgentListToScreen`). `testRenderRemoteGroup` (K5) nicht anfassen.
Stopp: Die Höhe springt beim Reiterwechsel, `agentReserve` müsste schrumpfen oder `growAgentReserve` reicht nicht →
melden.

---

## K7 – Settings → Remote

**Ziel:** Hosts aus der Config ein-/ausschalten (≤ 3), Status sehen, Fernpfad ändern – ohne freies Eingabefeld (E2, E6, §8).
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z4 · **parallel zu** K5 und K6 (nur `SettingsView.swift`) ·
**zweitblick:** Z67.

**Abnahme:** `swift build` grün, Gesamtlauf ohne neue Fehler; Diff nur `SettingsView.swift`; kein `TextField` außer dem
Pfadfeld; Speichern nur über `model.setRemotePath` (Rückgabe `false` → rot, nichts gespeichert).

**Dateien:** geändert `Sources/Headroom/SettingsView.swift` – neue Gruppe `group("REMOTE")` direkt nach `MENU BAR`;
`PRIVACY`-Hinweis ergänzt. `onAppear` der Seite ruft `model.reloadAvailableRemoteHosts()`.
**Aussehen (fest):** je Alias aus `availableRemoteHosts` eine `SettingRow(title: <alias>, note: <Status>, divider: true)`
mit `Switch`; Schalter gesperrt (wie der letzte Punkte-Schalter), wenn 3 aktiv und dieser aus. Status-Note: ok
„Connected“ (davor grüner Punkt 6 pt, `LoadColor` Stufe 0), sonst Ursache-Text aus `RemoteMonitor.causeText`, unknown
„Waiting for first answer…“, bei `reuseOff` zusätzlich „connection reuse off (home folder path too long)“. Unter jedem
aktiven Host ein Knopf „Advanced“ (eingeklappt), darin `SettingRow(title: "Path on that Mac")` mit `TextField`
(Monospace 11 pt, Breite 220), Rand rot (`Color(red: 1, green: 0.45, blue: 0.48)`) bei ungültigem Wert, Speichern bei
Enter. Keine Hosts in der Config: `Hint("No hosts in ~/.ssh/config. Add a Host entry there, then reopen Settings.")`.
Hinweise unter der Gruppe: „Headroom must be installed and running on that Mac.“ und „Headroom runs ssh <host> with your
ssh config. It only reads figures, it never changes anything there.“ Ist `model.remoteItemsYielded` wahr (Befund 5),
zusätzlich `Hint("Remote Macs are hidden in the menu bar to make room for Headroom's dots. Switch a Mac off and on again
to retry.")` direkt unter den Host-Zeilen. `PRIVACY` neu: „Nothing leaves this Mac. The
program contains no networking code. Remote (off unless you switch a Mac on) starts /usr/bin/ssh to read figures from
that Mac. Its local history and diagnostic files live in …“ (Rest des Satzes unverändert).
**Vorbild:** Zeile „Battery percentage“/„AI agents“ in `MENU BAR` (`SettingRow`, `Switch`, `Hint`).
**Lesepaket:** dieser Abschnitt, „Vertrag“, „Für alle Karten“; Konzept §8; `SettingsView.swift` (ganz, 448 Z.).

**Fertig wenn:** `swift build 2>&1 | tail -1` → `Build complete!`; Gesamtlauf `… 0 failures` (Zahl unverändert ggü. vorher).

**Grenzen:** Kein Feld für Hostnamen, kein Passwort-/Schlüsselfeld, keine Änderung an `MonitorModel`. Stopp: Die
Funktionen aus K4 reichen nicht → melden, nicht in `MonitorModel` nachbauen.

**Z67 (zweitblick auf K6+K7 zusammen):** Quit-Weg, IDs, Höhen, Pfadfeld, Texte.

---

## K8 – Abnahme, Messung A, Messanleitung B, Doku

**Ziel:** Belegen, dass M-N1 ohne Host leicht bleibt (Messung A), und die Gerätetests samt Messung B für den Nutzer
vorbereiten. **[E] Messung B macht der Nutzer** (Befund 10): kein Agent ruft `ssh` auf, auf `mbp` ist Headroom nicht
installiert. Keine Installation auf `mbp`.
**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Z67 (damit nach Z5 und K6/K7) · allein (Rechenlast) ·
**zweitblick:** nein (Doku und Messskript ohne Netz).

**Abnahme:** `docs/architektur/messung-mn1.md` mit Zahlen für A und der Anleitung B; `bash -n scripts/measure-mn1.sh` ohne
Ausgabe; `grep -n "ssh " scripts/measure-mn1.sh` zeigt nur das `pgrep`-Muster; Gesamtlauf `Executed 394 tests, … 0 failures`.

**Dateien:** neu `scripts/measure-mn1.sh` (Aufruf `scripts/measure-mn1.sh <pid> <minuten> <ordner>`: alle 30 s eine Zeile
`zeit,cpu,rss_kb,ssh_master` nach `<ordner>/reihe.csv` aus `ps -o %cpu=,rss= -p <pid>` und `pgrep -f "ssh .*hr-" | wc -l`;
am Ende `footprint <pid>` nach `<ordner>/footprint.txt`; startet selbst nie `ssh`, schreibt nur in `<ordner>`; `set -eu`,
Pfade gequotet); neu `docs/architektur/messung-mn1.md` (Rohdaten unter `docs/architektur/messung-mn1/`); geändert
`README.md` (Abschnitt um Z. 115 „no networking code“: ein Satz zu Remote/ssh, gleicher Wortlaut-Kern wie `PRIVACY`),
`docs/PROJECT-STATE.md` §3 (gleicher Satz), Status-Zeile M-N1 in `docs/architektur/ai-dashboard.md` („gebaut, Gerätetest
offen“).
**Schritte:** 1. `swift test` gesamt. 2. `./build.sh`, App starten. 3. Skript prüfen: `bash -n`, dann 1 Minute gegen die
laufende App (kein Host aktiv) → `reihe.csv` hat 2–3 Zeilen, `ssh_master` = 0. 4. Messung A (ohne Host): Skript 10 min.
5. `messung-mn1.md`: Tabelle A (CPU Mittel/Spitze, Footprint), Ziel < 0,3 % CPU und ≤ 30 MB; Tabelle B leer mit Vermerk
„Nutzer“. Abschnitt **„Messung B (Nutzer)“**: `defaults write com.headroom.app remoteHosts -array mbp`, App neu starten
(oder in Settings → Remote `mbp` einschalten); ohne Headroom auf `mbp` endet jede Abfrage mit Exit 127 je 15 s (misst die
ssh-Kosten); `scripts/measure-mn1.sh "$(pgrep -x Headroom)" 10 /tmp/mn1-b`; dazu `pgrep -fl "ssh .*hr-"` (genau ein
Master) und nach Beenden der App erneut (keiner); danach `defaults delete com.headroom.app remoteHosts` bzw. Schalter aus;
Werte in Tabelle B eintragen. Abschnitt **„Gerätetest (Nutzer, nach Installation mit Ja)“** = Konzept §11 Punkte 1–5
als Checkliste plus O1 (`target ssh`-Sitzungsdatei), „Takt 5 s offen messen“ und Befund 5: (a) „Nach dem ersten Start mit
M-N1 können die Headroom-Items einmalig an anderer Stelle stehen oder ausgeblendet sein (AppKit merkt Lage nach
Erzeugungsreihenfolge) – Items danach mit Cmd-Ziehen neu ordnen.“ (b) „Leiste voll machen (viele Items/schmaler
Bildschirm): die Punkte bleiben, die Fern-Gruppe verschwindet, Settings → Remote zeigt den Hinweis; notieren, was macOS
tatsächlich verdrängt.“ 6. Übergabe an den Hauptchat (Rückmeldung der Karte) nennt Satz (a) wörtlich.
**Vorbild:** `docs/architektur/messung-mc1.md` (Aufbau), `scripts/measure-ml1.sh` (Skriptstil).
**Lesepaket:** dieser Abschnitt; Konzept §11, §12; `docs/architektur/messung-mc1.md`; `scripts/measure-ml1.sh`;
`README.md` Z. 105–125; `docs/PROJECT-STATE.md` Z. 150–165.

**Fertig wenn:** `test -s "docs/architektur/messung-mn1.md" && grep -c "MB" docs/architektur/messung-mn1.md` ≥ 2, Tabelle A
hat Werte, Abschnitte „Messung B (Nutzer)“ und „Gerätetest“ stehen; `bash -n scripts/measure-mn1.sh` → keine Ausgabe.

**Grenzen:** Kein `ssh`, kein `scp`, kein `defaults write` für `remoteHosts`, keine Installation, kein LaunchAgent. Stopp:
Footprint > 30 MB oder CPU A ≥ 0,3 % → Zahlen eintragen, nichts optimieren, melden (Kandidat M-L2).

---

## Offen

1. ~~Item-Positionen~~ **entschieden [E]:** Fern-Gruppe rechts von Headroom (Fern-Plätze zuerst); einmaliges Zurücksetzen
   wird in K8 angekündigt. Nicht mehr offen.
2. ~~Modell/Stufe fern meist leer~~ **bestätigt im Review:** in M-N1 so lassen, Thema M-L2.
3. Hinweis an den Hauptchat (keine Planfrage): Installation auf `mbp` nach Z5 einmal ausdrücklich fragen (Konzept §9).
4. **Befund 9, Näherung:** Ob diese Instanz den ControlPersist-Master *selbst* gestartet hat, ist von außen nicht exakt
   feststellbar (ssh meldet es nicht ohne Log). Merker = „diese Instanz hat für den Host eine Abfrage mit Reuse gestartet“.
   Die doppelte Instanz ist damit abgedeckt (die neue beendet die ältere, bevor sie selbst abfragt; die ältere beendet
   ihren Master, die neue legt einen neuen an). Vorschlag: so lassen.
5. **Befund 4, Auslegung „plus `tabBarHeight`“:** Die Reiterleiste liegt außerhalb des Listenrahmens; `listCeiling`
   misst sie als Rand mit (`window.frame.height − currentListHeight`). Ein zusätzlicher Zuschlag in `fitAgentListToScreen`
   wäre doppelt und ist darum nicht vorgesehen. Vorschlag: so lassen; Z67 prüft es.
6. **Befund 5, Entwurf Platzmangel:** Fern-Items bleiben nach dem Weichen aus, bis der Nutzer in Settings einen Host
   umschaltet oder Headroom neu startet; neuer Hinweistext in K7 („Remote Macs are hidden in the menu bar to make room for
   Headroom's dots. Switch a Mac off and on again to retry.“). Vorschlag: so bauen, Nutzer prüft am Gerät (K8 (b)).

## Befunde des zweitblick → Karte

| Befund | Inhalt (kurz) | Karte / Stelle | erledigt |
|---|---|---|---|
| 1 hoch | `pressure` ∈ {1, 2, 4} | Vertrag `RemoteSystem` + Zuordnung; K1a Test 9; K1d Test 8; K2 Schritte; K0 Grenzen; Konzept §4.6 | ja |
| 2 hoch | bestehender E21-Test ändern, kein neuer | K0 Dateien/Abnahme/Fertig (320) | ja |
| 3 hoch | Enkel hält Pipe → trotzdem abschließen, Wachhund | Vertrag Runner + `watchdogLimit`; K1c Tests 18, 21; K3 Schritt 4; K4 Schritte | ja |
| 4 hoch | Reserve wächst nur im Modell | Vertrag `MonitorModel` (`growAgentReserve`, „Reserve“); K4; K6 Höhe | ja (Auslegung Offen 5) |
| 5 mittel | [E] Fern rechts; Punkte weichen nie zuerst | Abweichung 3; Vertrag `remoteItemsYielded`; K5 Platzmangel; K7 Hinweis; K8 Gerätetest (a)/(b); Konzept E9, §6 | ja (Entwurf, Offen 6) |
| 6 mittel | K5 ∥ K6 nicht trennbar | Reihenfolge (K6 nach Z5); K1d baut `cellSteps`, `storageKey`; Vertrag `SnapshotTests` | ja |
| 7 mittel | Gerüst-grüne Tests, `XCTUnwrap`, Positivkontrollen | Für alle Karten „Tests“; Zwischenstände; K1a 16/21; K1b 4/6/11; K1c 5/19/20; K1d 10, erwartet grün 6/7/8/12 | ja |
| 8 mittel | Erwartungsfristen 2 s / 6 s | K1c Dateien, Abnahme, Grenzen | ja |
| 9 mittel | `shutdown` ohne Hauptfaden-Warten; Merker `-O exit` | Vertrag Runner (synchroner Start) + `shutdown`/Merker; K1c Tests 13, 14; K4 | ja (Näherung, Offen 4) |
| 10 mittel | [E] Messung B = Nutzer | K8 neu (Skript, Messung A, Anleitung B) | ja |
| 11 niedrig | Startfehler, Signal-Ende → `nil` | Vertrag Runner; K1c Tests 19, 20; K3 Schritt 4 | ja |
| 12 niedrig | `exitMaster` zweite Tür | Vertrag `SSHCommand`; K1b Test 15; K3 Schritt 5 | ja |
| 13 niedrig | kein Watt-Cache, Neuzeichnen nach `drawKey` | Vertrag `RemoteDrawKey`; K1d Tests 10, 13; K5 Neuzeichnen | ja |
| 14 niedrig | Defaults nie still zurückschreiben | Vertrag „Defaults-Regel“; K4 Abnahme/Schritte | ja |
| 15 niedrig | absolute Pfade, `/bin/dd` | Für alle Karten „Tests“; K1c Tests 3, 4 | ja |
| 16 niedrig | `frozen` nur lokal | Vertrag `allRows`; K1d Test 14; K6 | ja |

Testzahlen: 313 → K0 320 → K1a 342 → K1b 357 → K1c 378 → K1d 392 → K5 393 → K6 **394** (2 Snapshot-Tests übersprungen).

## Zweiter Review (2026-11-16): Befunde 5 (hoch 0)

R2-1 `shutdown` nach `flushPersistence`/`stop()` (K4) · R2-2 `visibleRows` als reine Funktion im Modell (K4/K6) · R2-3 Konzept §4/§7/§8 nachgezogen · R2-4 `scheduleAdopt` +1,05 s (K5) · R2-5 `setRemoteHost` auf rohem Array (K4). Alle in den Karten vermerkt (Stichwort „R2-n“).

Karten: 12 · Offen: 4
