# M-A1a – Karten: Agenten messen (ohne Oberfläche)

Quelle: `docs/architektur/ai-dashboard.md` §2 (E2–E5, E7), §3, §4 „M-A1a“, §5; Regeln
`docs/CONCEPT-AGENT-LITE.md` §3 (Reihenfolge fest), `docs/CONCEPT-AI-DASHBOARD.md` §5 (Takt).
Stand des Codes: Commit `400b5ab`. Geprüft am 2026-11-16 an echten Dateien: 30 Sitzungsdateien, alle mit
`status` (`busy`/`idle`) und `procStart`; `procStart` = `ps -o lstart` in UTC (Beispiel
`Sat Nov 14 20:49:20 2026` ↔ lstart `Sat Nov 14 21:49:20 2026` CET). Neben jeder `<pid>.json` liegt
eine `<pid>.<hash>.key` – **nie lesen**. Codex läuft als `…/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`
(`app-server`, `exec-server`; Argumente sind über `ProcessCore` nicht sichtbar).

## Reihenfolge

```
K1 (Tests + Fixtures, rot; Package) ──► K2 (Sitzungen, Projekte, Klassifizierer) ──► K3 (Sampler + Takt im Modell) ──► K4 (Gerätemessung)
```
- Streng nacheinander: jede Karte braucht die Typen der vorigen; alle bauen im selben `.build`
  (SwiftPM sperrt), also nie zwei Testläufe gleichzeitig.
- K4 („Package-Abhängigkeit“ aus den Kartenhinweisen) geht in **K1** auf: die Tests brauchen
  `import ProcessCore`, und der Fixture-Ordner muss im Testziel ausgeschlossen sein. Die alte
  Nummer K4 trägt hier die Gerätemessung.
- Zwischen K1 und K2 baut das Testziel `HeadroomTests` nicht (gewollt rot). K2 direkt danach starten.

## Für alle Karten (Regeln, die jeder Ausführer kennt)

- **Nicht anfassen:** `Sources/Headroom/ProcessScanner.swift`, `Notifier.swift`, der Abschnitt
  `// MARK: Beenden` in `MonitorModel.swift` (Beenden-Pfad), `Sources/HeadroomAgents/`, `build.sh`,
  `Codex Image *.png`. Nichts committen.
- **E4 Namensgleichheit:** Headroom hat eigene `ProcessIdentity` und `ByteFormat`. In jeder Datei, die
  `import ProcessCore` enthält, heißt es **immer** `ProcessCore.ProcessIdentity`; `ByteFormat` dort
  nicht verwenden. (In Headroom-Dateien gewinnt sonst still der Headroom-Typ, in Testdateien ist der
  Name mehrdeutig.)
- **Sitzungsdateien:** nur `~/.claude/sessions/<pid>.json` adressieren, nie das Verzeichnis auflisten,
  nie `.key`; höchstens 64 KB je Datei (Größe vor dem Lesen prüfen), höchstens 200 gelesene Dateien je Lauf.
- **Prozent:** Rohwert `cpuPercent` wie `top`; Anzeige-Prozent nur über `Share.percent(cpuPercent:cores:)`
  (`Bands.swift`, E7). Speicher in Byte (`ri_phys_footprint`), 1024er-Einheiten.
- **Texte aus fremden Quellen** (Sitzungstitel, Prozess- und Ordnernamen): immer durch `AgentText.clean`
  (Steuerzeichen raus, 60 Zeichen).
- Kein Netzwerkcode, keine Shell-Aufrufe, keine neuen Abhängigkeiten. Keine Fremd-UID-Prozesse
  (Plan §5: braucht der Klassifizierer welche → anhalten, melden).
- App-Texte Englisch, Kommentare Deutsch (sie tragen das *Warum*).
- Swift 5.9-Sprachmodus: **keine nachgestellten Kommas in Argumentlisten**, kein `if`/`switch` als
  Ausdruck, keine Swift-6-Mittel. Tests nie mit `UserDefaults.standard`.
- Testlauf im Repo-Wurzelordner `/Users/gab/Documents/LLM/Ram Monitor Mac`; Pfad mit Leerzeichen
  immer in Anführungszeichen. Der erste Lauf baut alle Ziele (dauert).

## Vertrag (gilt für K1, K2, K3 – Namen und Signaturen genau so)

**`Sources/ProcessCore/ProcessTable.swift`** (K2) – in `public struct ProcessSnapshot` ein öffentlicher
Initialisierer, sonst nichts:
```swift
public init(identity: ProcessIdentity, ppid: pid_t, uid: uid_t, name: String, path: String,
            cwd: String?, footprint: UInt64, cpuPercent: Double)
```

**`Sources/Headroom/AgentSessions.swift`** (K2, `import Foundation`):
```swift
enum AgentStatus: String, Equatable { case busy, idle }

/// Texte aus fremden Quellen: Zeilenumbruch/Tab → Leerzeichen, übrige Steuer- und Formatzeichen
/// (CharacterSet.controlCharacters, z. B. U+202E) entfernen, Ränder trimmen, auf 60 Characters kürzen
/// (ohne Auslassungszeichen – kürzt die Ansicht).
enum AgentText {
    static let maxLength = 60
    static func clean(_ raw: String) -> String
}

/// Nur die Felder, die Headroom braucht. `cwd` der Datei wird bewusst nicht übernommen (Plan §3).
struct SessionFile: Equatable {
    let pid: pid_t
    let procStart: String?
    let status: AgentStatus?      // anderer Wert/fehlend → nil
    let title: String?            // "name" durch AgentText.clean; leer → nil
    /// nil: kein JSON-Objekt, "pid" fehlt oder ≠ expectedPID.
    static func parse(_ data: Data, expectedPID: pid_t) -> SessionFile?
    /// E5: Leerraum-Folgen → ein Leerzeichen, trimmen; DateFormatter en_US_POSIX,
    /// "EEE MMM d HH:mm:ss yyyy", Zeitzone UTC. Unlesbar → nil.
    static func procStartSeconds(_ text: String) -> Int64?
    /// |procStartSeconds − startedAtMicroseconds / 1_000_000| ≤ 1. procStart fehlt/unlesbar → false.
    /// `startedAt` (ms) der Datei wird nie benutzt.
    func matches(startedAtMicroseconds: Int64) -> Bool
}

/// Zugriff auf ein Sitzungsverzeichnis (E2: injiziert, Tests zeigen auf Fixtures).
struct SessionDirectory {
    static let maxFileBytes = 65_536
    let url: URL
    /// ~/.claude/sessions über FileManager.default.homeDirectoryForCurrentUser
    static var live: SessionDirectory { get }
    func fileURL(pid: pid_t) -> URL                // url/"<pid>.json"
    func modificationDate(pid: pid_t) -> Date?
    /// nil: fehlt, Größe > maxFileBytes (vor dem Lesen per Attribut, nach dem Lesen nochmals
    /// data.count), unlesbar, parse == nil.
    func read(pid: pid_t) -> SessionFile?
}
```

**`Sources/Headroom/AgentProjects.swift`** (K2, `import Foundation`):
```swift
struct AgentProject: Hashable { let path: String; let name: String }

enum ProjectResolution: Equatable {
    case project(AgentProject)
    case scratchpad(slug: String)   // /private/tmp/claude-<uid>/<slug>[/…]
}

final class ProjectResolver {
    init(uid: uid_t = getuid(), fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
    /// Reihenfolge: 1. Scratchpad (Präfix "/private/tmp/claude-<uid>/") → .scratchpad(slug: erster Pfadteil danach).
    /// 2. Ab "/.claude/worktrees/" abschneiden. 3. Git-Wurzel: Ordner selbst und höchstens 6 Ebenen
    /// darüber, erster mit fileExists("<ordner>/.git"); "/" nie prüfen. 4. Sonst der (gekürzte) Ordner.
    /// name = AgentText.clean(letzter Pfadteil). Ergebnis je cwd zwischengespeichert.
    func resolve(_ cwd: String) -> ProjectResolution
    /// Cache auf diese cwds beschränken (Sampler ruft je Lauf).
    func retain(cwds: Set<String>)
    /// Wie ~/.claude/projects: jedes Zeichen außer ASCII-Buchstabe/-Ziffer → "-".
    static func slug(_ path: String) -> String
}
```

**`Sources/Headroom/AgentClassifier.swift`** (K2, `import Foundation`, `import ProcessCore`):
```swift
enum AgentTool: String, Equatable { case claude, codex, agy }

struct AgentChat: Equatable, Identifiable {
    enum Kind: Equatable { case chat(AgentTool), leftRunning }
    let id: String
    let kind: Kind
    let project: AgentProject?
    let title: String
    let status: AgentStatus?          // nur Claude Code mit gültiger, passender Datei
    let rootPID: pid_t
    let rootStartMicroseconds: Int64
    let memberPIDs: [pid_t]           // aufsteigend
    let footprint: UInt64             // Summe ri_phys_footprint
    let cpuPercent: Double            // Summe, roh wie top
    func compute(cores: Int) -> Double   // Share.percent(cpuPercent: cpuPercent, cores: cores) (E7)
}

struct AgentApp: Equatable { let name: String; let memberPIDs: [pid_t]; let footprint: UInt64; let cpuPercent: Double }

struct AgentReport: Equatable {
    var chats: [AgentChat]            // footprint absteigend, Gleichstand id aufsteigend
    var apps: [AgentApp]              // nach name
    var cpuMeasured: Bool = true      // false im ersten Lauf einer ProcessTable (setzt der Sampler)
    var busyCount: Int { get }        // chats mit status == .busy
    var footprint: UInt64 { get }     // Summe der chats (ohne apps)
    var cpuPercent: Double { get }    // Summe der chats (ohne apps)
}

enum AgentClassifier {
    static let appNames: Set<String> = ["Claude", "ChatGPT", "Gemini", "Antigravity"]
    /// PIDs, deren cwd gebraucht wird (nur diese liest der Sampler).
    static func cwdCandidates(in processes: [ProcessSnapshot]) -> Set<pid_t>
    static func classify(_ processes: [ProcessSnapshot], sessions: [pid_t: SessionFile],
                         projectSlugs: Set<String>, resolver: ProjectResolver) -> AgentReport
}
```

**Regeln des Klassifizierers** (LITE §3, Reihenfolge = Vorrang; K2 setzt genau das um):
- **Begriffe.** *Bundle* eines Prozesses = erster Pfadteil von `path`, der auf `.app` endet (ohne
  `.app`, Groß/klein genau). *Wurzel*: `name == "claude"` (Claude Code); `name == "agy"`; `name == "codex"`
  und `path` enthält **nicht** `/ChatGPT.app/` (eigenständiges Codex). *Codex-Server*: `name == "codex"`
  und `path` enthält `/ChatGPT.app/`.
- **Regel 1 (Chats).** Jeder Prozess gehört zur **nächsten** Wurzel oder zum nächsten Codex-Server auf
  dem Weg über `ppid` nach oben (sich selbst eingeschlossen; Zyklen abbrechen). Gehört er zu einer Wurzel,
  ist er Mitglied dieses Chats.
  - Claude: Sitzung gilt nur, wenn `sessions[pid]` existiert **und** `matches(startedAtMicroseconds:)`.
    Dann `status` und `title` aus der Datei; Titel fehlt → wie ohne Datei. Ohne gültige Datei:
    `status nil`, `title` = `AgentText.clean(letzter Teil des cwd)`, ohne cwd `"Claude Code"`.
  - `project` aus dem cwd der Wurzel (`resolve`; Scratchpad siehe unten); cwd nil oder `"/"` → nil.
  - Codex/agy: `title` = Projektname, ohne Projekt `"Codex"` bzw. `"Antigravity"`; `status nil`.
  - `id`: `"claude:<pid>:<startµs>"`, `"codex:<pid>:<startµs>"`, `"agy:<pid>:<startµs>"`.
- **Regel 2 (Codex-Server).** Der Server selbst gehört zur App-Grundlast seines Bundles (`ChatGPT`).
  Seine Nachfahren werden nach **eigenem** cwd geteilt: Projekt vorhanden → Chat
  `kind .chat(.codex)`, `id "codex:<projekt.path>"` (Projekte über mehrere Server zusammengelegt),
  `title` = Projektname, `rootPID`/`rootStartMicroseconds` = Server des Mitglieds mit kleinster PID.
  cwd nil oder `"/"` → App-Grundlast des Servers.
- **Scratchpad** (Regel 1 und 2): `.scratchpad(slug)` → das Projekt einer Wurzel aus Regel 1 dieses
  Laufs mit `slug(project.path) == slug` oder `slug` beginnt mit `slug(project.path) + "--claude-worktrees-"`;
  sonst `AgentProject(path: "/private/tmp/claude-<uid>/<slug>", name: "scratchpad")`.
- **Regel 3 (Waisen, „left running“).** Nicht zugeordneter Prozess mit `ppid == 1`, keine Wurzel, kein
  Server, `path` nicht leer, ohne `.app/`, nicht beginnend mit `/System/`, `/usr/libexec/`, `/usr/sbin/`,
  `/sbin/`, `/Library/Apple/`; cwd vorhanden und ≠ `"/"`; Projekt (`resolve`, Scratchpad wie oben)
  **bekannt** = Projekt einer Wurzel aus Regel 1 dieses Laufs **oder** `slug(project.path) ∈ projectSlugs`.
  Dann Chat `kind .leftRunning`, `id "left:<pid>:<startµs>"`, `title "left running: <name>"`
  (bereinigt), `status nil`. Nicht zugeordnete Nachfahren gehören zur nächsten Waise darüber.
- **Regel 4 (App-Grundlast).** Übrige Prozesse: nächster Vorfahr (sich selbst eingeschlossen) mit Bundle;
  liegt dieses Bundle in `appNames` → `AgentApp` dieses Namens. Server-Nachfahren ohne Projekt → App des
  Servers. Chat-Mitglieder sind nie in einer App.
- **Regel 5.** Alles andere fehlt im Bericht. Keine PID kommt zweimal vor.
- `cwdCandidates`: Wurzeln aus Regel 1, alle Nachfahren eines Codex-Servers (nicht der Server), und die
  Waisen-Kandidaten aus Regel 3 (Prüfung ohne cwd). Sonst niemand.

**`Sources/Headroom/AgentSampler.swift`** (K3, `import Foundation`, `import ProcessCore`):
```swift
/// Bleibt bei geschlossenem Dashboard erhalten (DASH §5).
struct AgentSummary: Equatable {
    let busyCount: Int
    let footprint: UInt64
    let cpuPercent: Double?           // nil = noch nicht gemessen (wie F4 aus M-F1)
    init(report: AgentReport)         // cpuPercent = report.cpuMeasured ? report.cpuPercent : nil
}

enum AgentCadence: Equatable {
    case off, background, foreground
    /// !itemShown → .off; dashboardOpen → .foreground; sonst .background
    static func mode(itemShown: Bool, dashboardOpen: Bool) -> AgentCadence
    var interval: TimeInterval? { get }   // off nil, background 15, foreground 3
    var tolerance: TimeInterval { get }   // off 0, background 5, foreground 0.3
}

/// Ein Besitzer, Hauptfaden. Hält die ProcessTable, solange er lebt (CPU-Vorlauf).
final class AgentSampler {
    static let maxSessionReadsPerRun = 200
    init(sessions: SessionDirectory = .live,
         projectsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true),
         resolver: ProjectResolver = ProjectResolver(),
         scan: @escaping (ProcessTable) -> [ProcessSnapshot] = { $0.scan() },
         currentDirectory: @escaping (pid_t) -> String? = { ProcessTable.currentDirectory($0) })
    private(set) var sessionFileReads: Int    // Zähler, nur für Tests
    var isTableAlive: Bool { get }
    func run(keepReport: Bool) -> (summary: AgentSummary, report: AgentReport?)
    /// Tabelle und alle Zwischenspeicher weg (AI-Item aus).
    func stop()
}
```

---

## K1 – Tests und Fixtures zuerst (rot), Package-Abhängigkeit

**Ziel:** Das Verhalten des Klassifizierers steht als Test fest, bevor Code entsteht – mit Sitzungsdateien
aus **echten** Dateien (Format, `procStart` gegen `ps -o lstart`), anonymisiert. Dazu hängt Headroom an
`ProcessCore`.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** nichts.

**Abnahme:** `swift build` → `Build complete!`; `swift build --build-tests 2>&1 | grep "error:"` nennt nur
`AgentSessionTests.swift`, `AgentClassifierTests.swift` oder `AgentFixtures.swift`;
`grep -rlF "$HOME" Tests/HeadroomTests/Fixtures` leer; eine Sitzungs-Fixture lesen (nur erlaubte Felder).

**Dateien:**
- geändert `Package.swift`: Ziel `Headroom` → `dependencies: ["ChargeLimitShared", "ProcessCore"]`;
  `HeadroomTests` → `dependencies: ["Headroom", "ChargeLimitShared", "ProcessCore"]` und
  `exclude: ["Fixtures"]`. Kommentar am Ziel `ProcessCore` („hängt (noch) nicht daran“) anpassen. Sonst nichts.
- neu `Tests/HeadroomTests/AgentFixtures.swift` (Lade-Hilfe), `Tests/HeadroomTests/AgentSessionTests.swift`,
  `Tests/HeadroomTests/AgentClassifierTests.swift`
- neu `Tests/HeadroomTests/Fixtures/agents.json`, `Fixtures/sessions/50001.json`, `50002.json`, `50003.json`,
  `40001.json`, `50001.0000000000000000000000000000000000000000000000000000000000000000.key`
- nicht anfassen: alles unter `Sources/`, übrige Tests.

**Vorbild:** `Tests/HeadroomTests/ShareTests.swift` (Testform), `Tests/ProcessCoreTests/ProcessCoreTests.swift`
(`ProcessTreeTests`: feste Prozesslisten).

**Lesepaket:** diese Datei (Abschnitte „Für alle Karten“, „Vertrag“, K1); `Package.swift`;
`Sources/ProcessCore/ProcessTable.swift` Z. 1–45; `Tests/HeadroomTests/ShareTests.swift`;
`Tests/ProcessCoreTests/ProcessCoreTests.swift` Z. 31–74.

**Vorgehen:**
1. **Sitzungs-Fixtures aus echten Dateien.** Ordner `/tmp/headroom-ma1a/` anlegen, dort (nicht im Repo)
   `fixtures.py` schreiben und mit `python3 -I /tmp/headroom-ma1a/fixtures.py "<Repo>/Tests/HeadroomTests/Fixtures/sessions"` ausführen. Das Skript:
   - liest nur `glob(os.path.expanduser("~/.claude/sessions/[0-9]*.json"))` (nie `.key`, nie auflisten
     und filtern), wählt nach PID aufsteigend die ersten zwei mit `status == "idle"` und die erste mit
     `"busy"` (gibt es keine busy-Datei: dritte idle nehmen und später von Hand `"busy"` setzen, in
     „Herkunft“ notieren);
   - je Datei: `lstart = subprocess.run(["ps","-o","lstart=","-p",str(pid)], …).stdout`, Leerraum
     zusammenziehen; `local = int(time.mktime(time.strptime(lstart, "%a %b %d %H:%M:%S %Y")))` (ps zeigt Ortszeit);
     `utc = calendar.timegm(time.strptime(" ".join(procStart.split()), …))`; **|local − utc| > 1 → abbrechen**
     (E5 gilt nicht – melden);
   - schreibt je Datei eine neue mit **nur** diesen Feldern: `pid` (neu: idle₁ → 50001, busy → 50002,
     idle₂ → 50003), `procStart` und `startedAt` (echt, unverändert), `status` (echt), `name`
     (`"Chat A"`/`"Chat B"`/`"Chat C"`), `cwd` (`/Users/test/Projects/Shooter/src/game`,
     `/Users/test/Projects/Sprachapp`, `/Users/test/Projects/Shooter`), `entrypoint`, `kind` (echt);
   - druckt je Datei: neue PID, `procStart`, lstart, `local * 1_000_000 + 400_000` (= Start in µs für agents.json).
2. Von Hand: `40001.json` = `{"pid": 40001, "procStart": "Sun Nov 15 16:03:46 2026", "status": "bu`
   (abgeschnitten, kein gültiges JSON); `50001.000…000.key` mit Inhalt `NOT A SESSION FILE`.
3. **`agents.json`** genau in dieser Form:
   ```json
   { "herkunft": { "erzeugt": "<Datum>", "50001": "<procStart> | ps lstart <lstart> (<TZ>)", "50002": "…", "50003": "…" },
     "existing": ["/Users/test/Projects/Shooter/.git", "/Users/test/Projects/Sprachapp/.git", "/Users/test/Projects/Old/.git"],
     "projectSlugs": ["-Users-test-Projects-Old"],
     "starts": { "50001": <A>, "50002": <B>, "50003": <C> },
     "scenarios": { "<name>": [ { "pid": 1000, "ppid": 1, "start": 1794600000001000, "name": "Claude",
                                  "path": "/Applications/Claude.app/Contents/MacOS/Claude", "cwd": null,
                                  "footprintMiB": 300, "cpu": 5 } ] } }
   ```
   `start` = für 50001/50002/50003 der gedruckte Wert (A/B/C), sonst `1794600000000000 + pid * 1000`.
   `<CC>` = `/Users/test/Library/Application Support/Claude/claude-code/2.1.321/ddbdf2b334e1/claude.app/Contents/MacOS/claude`.
   Szenarien (pid · ppid · name · path · cwd · MiB · cpu):
   - **claudeWithChildren:** 1000·1·Claude·`/Applications/Claude.app/Contents/MacOS/Claude`·null·300·5 ·
     1001·1000·`Claude Helper (Renderer)`·`/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)`·null·500·10 ·
     1010·1000·disclaimer·`/Applications/Claude.app/Contents/Helpers/disclaimer`·null·1·0 · 1020·1000·disclaimer·(gleich)·null·1·0 ·
     1030·1000·node·`/opt/homebrew/bin/node`·null·40·1 · 50001·1010·claude·`<CC>`·`/Users/test/Projects/Shooter/src/game`·150·20 ·
     2001·50001·zsh·`/bin/zsh`·`/Users/test/Projects/Shooter`·2·0 · 2002·2001·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Shooter`·400·150 ·
     2003·2002·`Google Chrome for Testing`·`/Users/test/Library/Caches/ms-playwright/chromium-1200/chrome-mac/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing`·null·500·30 ·
     50002·1020·claude·`<CC>`·`/Users/test/Projects/Sprachapp`·100·80 · 3000·1·Finder·`/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder`·null·60·0
   - **sessionMissingOrBroken:** 50004·1·claude·`<CC>`·`/Users/test/Projects/Shooter`·90·0 · 40001·1·claude·`<CC>`·`/Users/test/Projects/Sprachapp`·80·0
   - **pidReused:** 50003·1·claude·`<CC>`·`/Users/test/Projects/Shooter`·70·0 mit `start` = C + 3 600 000 000 ·
     50001·1·node·`/opt/homebrew/bin/node`·`/Users/test/Downloads/tool`·30·0 mit `start` = A
   - **codexServer:** 4000·1·ChatGPT·`/Applications/ChatGPT.app/Contents/MacOS/ChatGPT`·null·200·2 ·
     4010·4000·codex·`/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`·`/`·50·1 ·
     4011·4010·zsh·`/bin/zsh`·`/Users/test/Projects/Shooter`·3·0 · 4012·4011·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Shooter/web`·120·40 ·
     4013·4010·zsh·`/bin/zsh`·`/Users/test/Projects/Sprachapp`·3·0 · 4014·4010·python3·`/usr/bin/python3`·null·10·0 ·
     4015·4010·zsh·`/bin/zsh`·`/private/tmp/claude-501/-Users-test-Projects-Shooter/x`·4·0 ·
     4016·4010·zsh·`/bin/zsh`·`/private/tmp/claude-501/-Users-test-Projects-Nowhere/x`·5·0 ·
     4020·4000·`Codex (Aperitif)`·`/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/157.0.8103.78/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)`·null·80·1 ·
     4098·1·Terminal·`/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal`·null·70·0 · 4099·4098·zsh·`/bin/zsh`·`/Users/test`·2·0 ·
     4100·4099·codex·`/opt/homebrew/bin/codex`·`/Users/test/Projects/Sprachapp`·40·5 · 4101·4100·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Sprachapp`·60·10 ·
     7000·1·agy·`/Users/test/.local/bin/agy`·`/Users/test/Projects/Shooter`·20·0 · 7002·7000·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Shooter`·30·3
   - **orphans:** 50001·1·claude·`<CC>`·`/Users/test/Projects/Shooter`·150·0 (start A) ·
     6000·1·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Shooter/web`·58·0 ·
     6001·6000·esbuild·`/Users/test/Projects/Shooter/node_modules/@esbuild/darwin-arm64/bin/esbuild`·`/Users/test/Projects/Shooter/web`·10·0 ·
     6100·1·node·`/opt/homebrew/bin/node`·`/Users/test/Projects/Old`·25·0 · 6200·1·node·`/opt/homebrew/bin/node`·`/Users/test/Downloads/x`·15·0 ·
     6300·1·cloudd·`/System/Library/PrivateFrameworks/CloudDocsDaemon.framework/Versions/A/Support/cloudd`·null·30·0 ·
     6400·1·Gemini·`/Applications/Gemini.app/Contents/MacOS/Gemini`·null·18·0 ·
     6500·1·python3·`/opt/homebrew/bin/python3`·`/private/tmp/claude-501/-Users-test-Projects-Shooter/tmp`·12·0
4. **`AgentFixtures.swift`** (`enum AgentFixtures`): Ordner über `URL(fileURLWithPath: #filePath)`
   (`…/Fixtures`), nicht `Bundle.module`. `snapshots(_ scenario: String) -> [ProcessSnapshot]`
   (Initialisierer aus dem Vertrag, `uid: getuid()`, footprint = MiB × 1 048 576),
   `start(_ scenario: String, pid: pid_t) -> Int64`, `realStart(_ pid: pid_t) -> Int64` (aus `starts`), `directory: SessionDirectory` (Fixtures/sessions),
   `sessions(for: [ProcessSnapshot]) -> [pid_t: SessionFile]` (`directory.read` für **jede** PID, Treffer
   behalten), `resolver() -> ProjectResolver` (`uid: 501`, `fileExists: existing.contains`), `projectSlugs`.
   `ProcessCore.ProcessIdentity` voll qualifiziert.
5. **`AgentSessionTests`** (15 Tests): `testParsesRealFixture` (50001: idle, „Chat A“, procStart = Wert
   aus der Datei) · `testBusyStatus` (50002) · `testMissingBrokenAndMismatchedGiveNil` (59999 fehlt; 40001;
   Temp-Ordner mit `50005.json` und `"pid": 50006`) · `testOversizedFileIsIgnored` (Temp: 70 000 Byte gültiges
   JSON → nil; 60 000 Byte → Titel mit 60 Zeichen) · `testOnlyPidJsonIsAddressed` (`fileURL(pid: 50001).lastPathComponent
   == "50001.json"`; `.key` daneben stört `read(pid: 50001)` nicht) · `testProcStartIsUTC`
   (`"Sun Nov 15 16:03:46 2026"` → 1794758626; `"Sun Nov  1 09:05:07 2026"` → 1793523907; `"garbage"`, `""` → nil) ·
   `testMatchesWithinOneSecond` (Basis 1794758626 s: +0,4 s, ±1 s → true; +2 s, +3600 s → false; procStart nil → false) ·
   `testRealProcStartMatchesPsLstart` (50001/50002/50003: `read(pid)!.matches(startedAtMicroseconds: realStart(pid))` → true) · `testCleanText` (`"Fix\nbug\u{7}"` → `"Fix bug"`; `" \t Title "` → `"Title"`; 80 × „x“ → 60;
   `"Café ✓"` gleich; `"\u{202E}evil"` → `"evil"`) · `testWorktreeBelongsToProject`
   (`/Users/test/Projects/Sprachapp/.claude/worktrees/agent-abc/src` → Sprachapp) · `testGitRootSearchStopsAfterSixLevels`
   (`Shooter/a/b/c/d/e/f` → Shooter; `Shooter/a/b/c/d/e/f/g` → der Ordner selbst) · `testWithoutGitTheCwdIsTheProject` ·
   `testScratchpadSlug` (uid 501: `/private/tmp/claude-501/-Users-test-Projects-Shooter/x` → `.scratchpad("-Users-test-Projects-Shooter")`;
   `claude-502` → `.project` des Ordners) · `testSlugEncoding` (`/Users/test/Projects/Ram Monitor Mac` →
   `-Users-test-Projects-Ram-Monitor-Mac`; `…/Sprachapp/.claude/worktrees/x` → `-Users-test-Projects-Sprachapp--claude-worktrees-x`) ·
   `testResolverCachesPerCwd` (zählende `fileExists`: zweites `resolve` desselben cwd ruft sie nicht).
   Temp-Ordner je Test unter `FileManager.default.temporaryDirectory`, am Ende löschen.
6. **`AgentClassifierTests`** (13 Tests), Erwartung in MiB:
   - `testClaudeRootCollectsItsChildren`: 2 Chats; erster `id "claude:50001:<A>"`, members [2001, 2002, 2003, 50001],
     1052 MiB, cpu 200, Projekt Shooter, „Chat A“, idle; zweiter 50002: 100 MiB, cpu 80, busy, „Chat B“, Sprachapp.
   - `testChatMembersLeaveTheAppBaseline`: apps == [Claude: [1000, 1001, 1010, 1020, 1030], 842 MiB, cpu 16];
     keine PID doppelt über Chats und Apps; 3000 nirgends.
   - `testBusyCountOnlyFromClaudeStatus`: claudeWithChildren 1; codexServer 0.
   - `testMissingOrBrokenSessionFile`: 50004 („Shooter“, status nil) vor 40001 („Sprachapp“, nil); busyCount 0.
   - `testReusedPidLosesTheSession`: 50003 status nil, Titel „Shooter“; dieselbe Liste mit 50003-Start = C + 900 000 µs
     → idle, „Chat C“; 50001 (node) kommt nirgends vor.
   - `testCodexServerSplitsByOwnCwd`: `"codex:/Users/test/Projects/Shooter"` members [4011, 4012, 4015], 127 MiB,
     cpu 40, rootPID 4010, Titel „Shooter“; `"codex:/Users/test/Projects/Sprachapp"` [4013], 3 MiB;
     `"codex:/private/tmp/claude-501/-Users-test-Projects-Nowhere"` [4016], Projektname „scratchpad“;
     App ChatGPT [4000, 4010, 4014, 4020], 340 MiB, cpu 4; 4098, 4099 nirgends.
   - `testStandaloneCodexIsItsOwnChat`: `"codex:4100:<start>"` [4100, 4101], 100 MiB, cpu 15, Sprachapp, status nil.
   - `testAgyIsARoot`: `"agy:7000:<start>"` [7000, 7002], 50 MiB, `.chat(.agy)`, Titel „Shooter“.
   - `testOrphanInKnownProjectIsLeftRunning`: `"left:6000:<start>"` [6000, 6001] 68 MiB Shooter, Titel
     „left running: node“; 6100 Projekt Old (über projectSlugs); 6500 Projekt Shooter (Scratchpad); Reihenfolge
     50001, 6000, 6100, 6500.
   - `testUnknownOrphanAndSystemProcessesAreIgnored`: 6200, 6300 nirgends; App Gemini [6400] 18 MiB.
   - `testCwdCandidates`: claudeWithChildren {50001, 50002}; codexServer {4011, 4012, 4013, 4014, 4015, 4016, 4100, 7000};
     orphans {50001, 6000, 6100, 6200, 6500}.
   - `testComputeUsesWholeMachine`: Chat A `compute(cores: 10)` == 20 (Genauigkeit 1e-9).
   - `testReportTotals`: claudeWithChildren `footprint` == 1152 MiB, `cpuPercent` == 280, `cpuMeasured` true.
7. `swift build` und `swift build --build-tests` laufen lassen, Fehlerliste prüfen.

**Fertig wenn:** `swift build` endet mit `Build complete!` und
`swift build --build-tests 2>&1 | grep "error:" | grep -v -e AgentSessionTests -e AgentClassifierTests -e AgentFixtures`
ist leer (rot nur wegen fehlender Typen); `grep -rlF "$HOME" Tests/HeadroomTests/Fixtures` leer;
`grep -rE "sessionId|messagingSocketPath|bridgeSessionId|pidDomain" Tests/HeadroomTests/Fixtures` leer.

**Grenzen:** Kein Produktivcode, keine Stubs, damit es kompiliert. Echte Titel, Pfade, Session-IDs kommen
nie ins Repo. **Stoppsignal:** `procStart` weicht mehr als 1 s von `ps -o lstart` ab, eine Sitzungsdatei hat
kein `status`, oder `Package.swift` baut mit der Abhängigkeit nicht → nicht raten, melden (mit den Werten).

**Regeln:** „Für alle Karten“; nur `<pid>.json` lesen; Hilfsskript nur in `/tmp/headroom-ma1a/`.

**Größe:** 5 Code-/Testdateien + 6 Fixture-Dateien, ≤ 45 Aufrufe.

---

## K2 – Sitzungsdateien, Projekte, Klassifizierer

**Ziel:** Die reinen Funktionen aus dem Vertrag, bis die K1-Tests grün sind. Ohne Takt, ohne Modell.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K1.

**Abnahme:** `swift test --filter "AgentSessionTests|AgentClassifierTests"`; Diff-Stichprobe
`ProcessTable.swift` (nur der Initialisierer); `grep -n "ProcessIdentity" Sources/Headroom/Agent*.swift`
zeigt nur `ProcessCore.ProcessIdentity`; `grep -n "contentsOfDirectory\|\.key" Sources/Headroom/AgentSessions.swift` leer.

**Dateien:**
- neu `Sources/Headroom/AgentSessions.swift`, `Sources/Headroom/AgentProjects.swift`, `Sources/Headroom/AgentClassifier.swift`
- geändert `Sources/ProcessCore/ProcessTable.swift`: nur `public init` in `ProcessSnapshot`
- nicht anfassen: Tests und Fixtures aus K1 (ein Test scheint falsch → Stoppsignal), alles andere.

**Vorbild:** `ProcessTree` in `Sources/ProcessCore/ProcessTree.swift` (reine Funktionen über Listen,
Zyklenschutz); `AgentsMeter` in `Sources/HeadroomAgents/AgentsApp.swift` (Sitzungsdatei lesen).

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, „Regeln des Klassifizierers“, K2);
`Sources/ProcessCore/ProcessTable.swift`; `Sources/ProcessCore/ProcessTree.swift`;
`Sources/HeadroomAgents/AgentsApp.swift` Z. 1–60; `Sources/Headroom/Bands.swift` Abschnitt `enum Share`;
`Tests/HeadroomTests/AgentFixtures.swift`, `AgentSessionTests.swift`, `AgentClassifierTests.swift`,
`Fixtures/agents.json`.

**Vorgehen:** erst `AgentSessions.swift` + `AgentProjects.swift`, dann Klassifizierer. Elternkarte einmal je
Lauf (`[pid_t: ProcessSnapshot]`), Zuordnung über Vorfahren-Weg mit Besucht-Menge. Summen selbst über die
Mitglieder bilden (nicht `ProcessTree.total` – K4 vergleicht unabhängig). `DateFormatter` einmal statisch.

**Fertig wenn:** `swift test --filter "AgentSessionTests|AgentClassifierTests"` →
`Executed 28 tests, with 0 failures`; danach `swift test` gesamt ohne Fehler (Snapshot-Tests dürfen
übersprungen werden).

**Grenzen:** Keine Takt-, Modell- oder Anzeigeteile. Kein Lesen fremder UIDs. **Stoppsignal:** ein K1-Test
lässt sich nur durch Änderung des Tests oder einer Regel aus dem Vertrag grün machen, oder Swift meldet
Mehrdeutigkeit, die sich nicht durch `ProcessCore.`-Qualifizierung löst → nicht raten, melden.

**Regeln:** „Für alle Karten“; Kommentar je Regel mit dem Warum (z. B. Codex-Server: bedient alle Threads,
darum nach eigenem cwd).

**Größe:** 4 Dateien, ≤ 45 Aufrufe.

---

## K3 – AgentSampler und Takt-Zustand im Modell (ohne Anzeige)

**Ziel:** Ein Messlauf auf `ProcessTable` mit Zwischenspeichern (cwd nur für Kandidaten, Sitzungsdatei nach
mtime) und der Takt nach DASH §5 im Modell – Zahl busy und Summen liegen bereit für M-A1b.

**Ausführer:** `umsetzer` sonnet hoch
**Hängt ab von:** K2.

**Abnahme:** `swift test --filter AgentSamplerTests`; Diff-Stichprobe `MonitorModel.swift` (nur die unten
genannten Anker, `// MARK: Beenden` und `popoverOpened`/`popoverClosed` unberührt).

**Dateien:**
- neu `Sources/Headroom/AgentSampler.swift` (`AgentSummary`, `AgentCadence`, `AgentSampler` laut Vertrag)
- neu `Tests/HeadroomTests/AgentSamplerTests.swift` (zuerst schreiben, rot laufen lassen)
- geändert `Sources/Headroom/MonitorModel.swift` (Datei > 1 000 Zeilen – nur diese Anker):
  - nach `@Published private(set) var runaways` (≈ Z. 214): `@Published private(set) var agentSummary: AgentSummary?`
    und `@Published private(set) var agentReport: AgentReport?` (nur bei offenem Dashboard gefüllt).
  - nach `@Published var showBattery` (≈ Z. 340–345): `@Published var showAIItem: Bool { didSet { defaults.set(showAIItem, forKey: "showAIItem"); updateAgentCadence() } }`
  - Innereien nach `private var processTimer: Timer?` (≈ Z. 411): `agentSampler: AgentSampler?`,
    `agentTimer: Timer?`, `agentCadence = AgentCadence.off`, `agentsDashboardOpen = false`.
  - `private init()` nach `showBattery = defaults.object(forKey: "showBattery") …` (≈ Z. 513):
    `showAIItem = defaults.object(forKey: "showAIItem") as? Bool ?? true`.
  - `start()` (≈ Z. 539–567): **nicht** ändern. Der Aufruf `updateAgentCadence()` in `start()` kommt erst
    in M-A1b mit dem sichtbaren AI-Item – bis dahin misst die App nicht unsichtbar im Hintergrund
    (Entscheidung Hauptchat 2026-11-16). `showAIItem.didSet` darf `updateAgentCadence()` aufrufen.
  - neuer Abschnitt `// MARK: Agenten` direkt vor `// MARK: Fenster` (≈ Z. 947):
    `func agentsDashboardOpened()` (offen = true, Takt neu, sofort `tickAgents()`),
    `func agentsDashboardClosed()` (offen = false, `agentReport = nil`, Takt neu),
    `private func updateAgentCadence()` (Modus aus `AgentCadence.mode(itemShown: showAIItem, dashboardOpen: agentsDashboardOpen)`;
    unverändert → nichts; `.off` → Timer weg, `agentSampler?.stop()`, `agentSampler = nil`, `agentSummary = nil`,
    `agentReport = nil`; sonst Sampler anlegen falls nil, Timer mit `interval`/`tolerance` neu wie
    `scheduleProcessTimer` (Closure: `guard let self` dann `Task { @MainActor in self.tickAgents() }`),
    beim Wechsel von `.off` sofort `tickAgents()`),
    `private func tickAgents()` (`run(keepReport: agentsDashboardOpen)`; nur bei `!=` zuweisen).
- nicht anfassen: `ProcessScanner.swift`, `// MARK: Beenden`, `popoverOpened`/`popoverClosed`,
  `MenuBarController.swift`, Views. Die Aufrufer von `agentsDashboardOpened/Closed` kommen in M-A1b.

**Vorbild:** `AgentsMeter.measure()` in `Sources/HeadroomAgents/AgentsApp.swift` (mtime-Cache, Aufräumen je
Lauf); `scheduleProcessTimer` und `showBattery` in `MonitorModel.swift`.

**Lesepaket:** diese Datei („Für alle Karten“, „Vertrag“, K3); `Sources/HeadroomAgents/AgentsApp.swift`
Z. 1–60; `Sources/Headroom/AgentSessions.swift`; `Sources/Headroom/AgentClassifier.swift` (nur
Typen und Signaturen); `Sources/ProcessCore/ProcessTable.swift` Z. 45–150; `MonitorModel.swift`
Z. 155–220, 319–350, 386–420, 470–577, 940–960.

**Ablauf eines Laufs (`run`):** Tabelle anlegen, falls nil (dann `cpuMeasured = false` für diesen Lauf) →
`scan(table)` → `AgentClassifier.cwdCandidates` → cwd über `currentDirectory` nur für Kandidaten, Cache je
`ProcessCore.ProcessIdentity` (auch Fehlschläge merken) → Snapshots mit cwd neu bauen (Vertrags-Init) →
für jede `claude`-PID: `modificationDate`, bei neuer Identität oder geänderter mtime `read` (zählt
`sessionFileReads`; höchstens `maxSessionReadsPerRun` je Lauf, Rest im nächsten Lauf) → `projectSlugs`
aus Namen von `projectsDirectory` (`contentsOfDirectory`, nur bei geänderter Ordner-mtime neu; fehlt → leer) →
`classify` → Caches auf lebende Identitäten bzw. gesehene cwds (`resolver.retain`) kürzen →
`(AgentSummary(report:), keepReport ? report : nil)`.

**Tests zuerst – `AgentSamplerTests`** (6 Tests; Sitzungs- und Projektordner als Temp-Ordner; Fake-`scan`
liefert feste Snapshots, die echte `ProcessTable` wird trotzdem angelegt):
- `testCadence`: `mode(false, true) == .off`, `mode(true, false) == .background` (15 s, Toleranz 5),
  `mode(true, true) == .foreground` (3 s, 0,3); `.off.interval == nil`.
- `testFirstRunHasNoCPUYet`: echter `scan`; Lauf 1 `summary.cpuPercent == nil`, `report?.cpuMeasured == false`;
  Lauf 2 `cpuPercent != nil`.
- `testReportOnlyWhenAsked`: `keepReport: false` → `report == nil`; `true` → nicht nil.
- `testStopReleasesTable`: nach Lauf `isTableAlive`; `stop()` → false; nächster Lauf wieder `cpuPercent == nil`.
- `testSessionFilesReadOncePerMtimeAndCapped`: Fake mit `claude`-PID 50001 (Start A aus `AgentFixtures`),
  Fixture `50001.json` in den Temp-Ordner kopiert: zwei Läufe → `sessionFileReads == 1`; mtime um +10 s
  setzen → 2. Danach 250 `claude`-PIDs mit je einer Datei: ein Lauf liest 200, der nächste die übrigen 50.
- `testCwdOnlyForCandidates`: zählendes `currentDirectory`; Fake: claude-Wurzel, ihr Kind, Finder
  (ppid 1, `/System/…`) → gefragt nur die Wurzel; zweiter Lauf fragt nicht erneut.
- Zusätzlich im selben File `final class AgentLiveCheck` mit `testPrintChatsForFootprintComparison`:
  ohne `HEADROOM_AGENTS_LIVE=1` → `XCTSkip`; sonst echter `AgentSampler()`, zwei Läufe (Zeit des zweiten
  messen), je Chat eine Zeile `AGENTCHECK <id, Leerzeichen → _> <footprint> <pid,pid,…>`; den Chat, dessen
  `memberPIDs` `getpid()` enthält, stattdessen als `AGENTCHECK_SKIP <id>` (seine Testprozesse enden vor dem
  Vergleich); am Ende
  `AGENTCHECK_TIME <ms>` per `print`. Wird in K4 benutzt.

**Fertig wenn:** `swift test --filter AgentSamplerTests` → `Executed 6 tests, with 0 failures`; `swift test`
gesamt ohne Fehler; `swift build` → `Build complete!`.

**Grenzen:** Keine Anzeige, kein `Metric.agents`, kein Statusitem, keine Settings-Zeile (alles M-A1b). Kein
Hintergrundfaden (Hauptfaden wie M1). **Stoppsignal:** `MonitorModel` lässt sich nur über die genannten Anker
hinaus ändern, oder ein Lauf braucht `ProcessScanner` → nicht raten, melden.

**Regeln:** „Für alle Karten“; Takt fest (15 s/5 s, 3 s); beim Schließen nur Bericht freigeben, Sampler und
`ProcessTable` bleiben, solange `showAIItem` an ist.

**Größe:** 3 Dateien, ≤ 45 Aufrufe.

---

## K4 – Gerätemessung: Summe je Chat gegen `footprint` (< 5 %)

**Ziel:** Einmal am echten Mac belegen, dass die Summe je Chat stimmt – unabhängig gemessen mit
`footprint`, nicht über `ProcessTree.total`.

**Ausführer:** `handgriff` haiku hoch
**Hängt ab von:** K3.
**Aufrufgrenze:** 12. **Stand-Datei:** `/tmp/headroom-ma1a/K4-stand.md` (nach jedem Schritt eine Zeile anhängen).

**Abnahme:** Chat liest `/tmp/headroom-ma1a/vergleich.txt`: jede Zeile mit Abweichung < 5 %, dazu die Laufzeit.

**Dateien:** neu nur `/tmp/headroom-ma1a/vergleich.sh`, `agentcheck.txt`, `vergleich.txt`, `K4-stand.md`. Im Repo nichts.

**Vorbild:** M1-Messung in `docs/CONCEPT-AGENT-LITE.md` §10 „Plausibilität der Summe“ (nur lesen, nicht ändern).

**Lesepaket:** nur diese Karte.

**Vorgehen:**
1. `cd "/Users/gab/Documents/LLM/Ram Monitor Mac" && HEADROOM_AGENTS_LIVE=1 swift test --filter AgentLiveCheck 2>&1 | grep '^AGENTCHECK' > /tmp/headroom-ma1a/agentcheck.txt`
2. `/tmp/headroom-ma1a/vergleich.sh` genau so schreiben und mit `/bin/bash /tmp/headroom-ma1a/vergleich.sh` ausführen:
   ```bash
   #!/bin/bash
   # Summe je Chat aus Headroom gegen footprint derselben PIDs (unabhängig gemessen).
   in=/tmp/headroom-ma1a/agentcheck.txt; out=/tmp/headroom-ma1a/vergleich.txt; : > "$out"
   grep -e '^AGENTCHECK_TIME' -e '^AGENTCHECK_SKIP' "$in" >> "$out"
   grep '^AGENTCHECK ' "$in" | while read -r _ id app pids; do
     ext=0
     for p in ${pids//,/ }; do
       b=$(footprint -f bytes "$p" 2>/dev/null | sed -nE 's/.*Footprint: ([0-9]+) B.*/\1/p' | head -1)
       ext=$((ext + ${b:-0}))
     done
     dev=$(awk -v a="$app" -v e="$ext" 'BEGIN { if (e == 0) print "n/a"; else printf "%.2f", (a - e) / e * 100 }')
     echo "$id app=$app footprint=$ext abweichung=${dev}%" >> "$out"
   done
   cat "$out"
   ```
3. Liegt eine Zeile bei ≥ 5 % oder `n/a`: Schritte 1–2 **einmal** wiederholen (Prozesse ändern sich laufend).

**Fertig wenn:** `vergleich.txt` hat eine Zeile je Chat (der eigene Chat steht als `AGENTCHECK_SKIP`), alle `abweichung` betragsmäßig < 5 %; Bericht an den
Chat mit dem ganzen Inhalt von `vergleich.txt` (Zahlen im Bericht, Plan §4).

**Grenzen:** Nichts im Repo ändern, keine Prozesse beenden, keine Sitzungsdateien öffnen. **Stoppsignal:**
nach der Wiederholung noch eine Zeile ≥ 5 % oder `n/a`, keine `AGENTCHECK`-Zeile, oder der Test wird
übersprungen → nicht raten, beide Läufe in die Stand-Datei und melden.

**Regeln:** Pfad mit Leerzeichen in Anführungszeichen; keine Shell-Experimente über die Befehle oben hinaus.

**Größe:** 0 Repo-Dateien, ≤ 12 Aufrufe.

---

## Abdeckung M-A1a (Abnahme aus Plan §4)

| Punkt | Karte |
|---|---|
| Claude-Wurzel mit Kindern; Claude Code unter `…/claude-code/<ver>/<hash>/claude.app` mit Eltern in `Claude.app`, nie doppelt | K1 `testClaudeRootCollectsItsChildren`, `testChatMembersLeaveTheAppBaseline` → K2 |
| Sitzungsdatei fehlt/kaputt | K1 `testMissingOrBrokenSessionFile`, `testMissingBrokenAndMismatchedGiveNil` → K2 |
| PID wiederverwendet mit anderem `procStart` (echte Dateien + `ps -o lstart`) | K1 Fixtures + `testReusedPidLosesTheSession`, `testRealProcStartMatchesPsLstart` → K2 |
| Codex-Server mit zwei cwd | K1 `testCodexServerSplitsByOwnCwd` → K2 |
| Waise mit ppid 1 in bekanntem Projekt | K1 `testOrphanInKnownProjectIsLeftRunning` → K2 |
| App-Grundlast, Rest ignoriert | K1 `testChatMembersLeaveTheAppBaseline`, `testUnknownOrphanAndSystemProcessesAreIgnored` → K2 |
| Grenzen Sitzungsdateien (64 KB, 200 je Lauf, nie `.key`) | K1 + K3 Tests |
| CPU „noch nicht gemessen“ statt 0 % | K3 `testFirstRunHasNoCPUYet` |
| cwd nur für Kandidaten | K1 `testCwdCandidates`, K3 `testCwdOnlyForCandidates` |
| Takt aus / 15 s / 3 s, `ProcessTable` lebt mit dem AI-Item | K3 |
| `swift test` grün | K2, K3 |
| Gerät: Summe je Chat gegen `footprint` < 5 % | K4 |

Nicht in M-A1a: `Metric.agents`, AI-Item, `AgentsView`, Settings-Zeile, Abbau `HeadroomAgents`, Quit an
„left running“ (alles M-A1b).
