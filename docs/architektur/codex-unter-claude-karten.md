# M-X2 – Karten: Codex-/agy-Läufe unter dem startenden Claude-Chat

Quelle: `docs/architektur/codex-unter-claude.md` (Stand nach `zweitblick`, Befunde 6, hoch 0), §2 [E2]–[E4], §3 [E5]–[E7], §5, §6 [E9], §8.
Nutzer wörtlich: „Und nicht nochmal extra, also die müssen eigentlich aufklappbar sein unter dem Hauptchat.“
Stand des Codes: HEAD `36028c8`; M-Ü1 K1–K9 committet, K10 in Arbeit (`AgentsHeadValues`, `AgentsFeed` in `Sources/Headroom/AgentsFeed.swift`).
**Start erst nach dem Commit von M-Ü1 K10, vor M-Ü1 K11** (Konzept [E8]). Die Anker unten sind am Stand `36028c8` geprüft; K10 ändert
`MonitorModel.swift` und `struct AgentsView` – keine Karte hier fasst diese Bereiche an.
Risiko des Meilensteins: **mittel (Datenschutz)** – Headroom liest den Startblock fremder Prozesse, der Geheimnisse des Chats enthält.
Risiko-Muster für **K1** und **K4** (Tests zuerst, danach `zweitblick` auf den Diff); empfohlen nach K3b (Cache, Wiederholgrenze). Keine
Datei der Risiko-Pfadliste wird berührt.

## Entscheidungen der Kartenplanung (am Code geprüft, im Konzept nachgetragen)

1. **Laufzahl getrennt:** `AgentChat.runCount` (gefaltete Läufe) neben `runningAgents` (nur Claude-Subagenten). Alle Stellen, die „Agenten
   eines Chats“ meinen, lesen den neuen berechneten Wert `workingAgents = runningAgents + runCount`. Am Code gefunden (grep `runningAgents`):
   `AgentReport.subagentCount`, `AgentsCounting.header`, `AgentsLayout.signal`/`detail`/`pruneExpanded`/`keepExpanded`,
   `AgentsView` `chevron`, `QueryState.agents`. Nur `signal` unterscheidet (Warten/Fragen vor Läufen).
2. **`footprint`, `cpuPercent`, `memberPIDs` von `AgentChat` werden `var`** (K2), damit `RunNesting` den Eltern-Chat ändert, statt ihn
   Feld für Feld neu zu bauen (sonst ginge ein später ergänztes Feld still verloren).
3. **Reihenfolge der Agentenzeilen beim Falten:** Claude-Agenten, dann die Agenten der `codex-run:@p`-Zeile, dann der `agy-run:@p`-Zeile,
   je in ihrer Ordnung aus `classify` (Start, dann PID). Kein Zerlegen der `SubagentInfo.id`.
4. **`read(pid:)` unterscheidet über `nil`:** `nil` = Fehlschlag (wiederholbar, höchstens 3 Versuche), `ClaudeLaunch(pid: nil, sessionID: nil)`
   = gelesen, nichts gefunden (endgültig). Damit bleibt die Signatur aus dem Konzept.
5. **Sitzungs-ID-Pflicht als Parameter** `requireSessionMatch: Bool = false` an `classify`; K5 klärt [G1]; nur bei „stabil“ schaltet K5b sie ein.
6. **K3 geteilt** in K3a (Laufzahl in Signal, Zählung, Anzeige; 4 Quelldateien je wenige Zeilen) und K3b (Falten + Sampler): sonst 8 Dateien.
7. **Gerätetest ohne echte Codex-Kosten:** K5 nutzt Attrappen (`/bin/sleep`, kopiert als `codex`/`claude`) und beobachtet einen ohnehin
   laufenden Solo-Lauf, falls einer läuft. Das mbp-Update ist nicht Teil von K5 ([O3], Konzept §9).

## Vertrag (gilt für alle Karten; Namen genau so)

```swift
// K1 – Sources/ProcessCore/LaunchEnvironment.swift (neu)
public struct ClaudeLaunch: Equatable, Sendable {
    public let pid: pid_t?            // CLAUDE_PID, geprüft
    public let sessionID: String?     // CLAUDE_CODE_SESSION_ID, geprüft
    // K4 ergänzt: public var model: String? = nil; public var effort: String? = nil
    public init(pid: pid_t?, sessionID: String?)            // K4: init(pid:sessionID:model: = nil, effort: = nil)
}
public enum LaunchEnvironment {
    public static let maxBlock = 4_194_304, maxArgc: Int32 = 4096, maxEnvironment = 8192
    /// nil = Strukturfehler. ClaudeLaunch(pid: nil, sessionID: nil) = Block gültig, keine Variable.
    public static func parse(_ bytes: UnsafeRawBufferPointer) -> ClaudeLaunch?
    /// nil = sysctl-Fehler oder Strukturfehler.
    public static func read(pid: pid_t) -> ClaudeLaunch?
}

// K2 – Sources/Headroom/AgentClassifier.swift
// AgentChat: `var memberPIDs`, `var footprint`, `var cpuPercent` (statt let);
//            neu `var parentID: String? = nil`, `var runCount = 0` (nach childCPUPercent), `var workingAgents: Int { runningAgents + runCount }`
// AgentReport.subagentCount summiert workingAgents.
// AgentClassifier.launchCandidates(in: [ProcessSnapshot]) -> Set<pid_t>
// AgentClassifier.classify(_:sessions:projectSlugs:resolver:launches: [pid_t: ClaudeLaunch] = [:], requireSessionMatch: Bool = false)
// id gefalteter Gruppen: "<tool>-run:@<eltern-id>", parentID = <eltern-id>

// K3b – Sources/Headroom/RunNesting.swift (neu)
enum RunNesting { static func nest(_ report: AgentReport) -> AgentReport }
// AgentSampler: init(…, gpu:, launchEnvironment: @escaping (pid_t) -> ClaudeLaunch? = { LaunchEnvironment.read(pid: $0) })
//               private(set) var launchReads = 0; static let launchMaxAttempts = 3
```

## Reihenfolge

```
K1 ──► K2 ──► K3a ──► K3b ──► K4 ──► K5 ──► (K5b nur bei „[G1] stabil“) ──► M-Ü1 K11
```
- Alles nacheinander: K2 braucht `ClaudeLaunch` (K1); K3a braucht `runCount`/`workingAgents` (K2); K3b prüft die Kopfzeile mit dem neuen
  Signal (K3a); K4 ändert K1- und K2-Dateien; K5 misst den Endstand.
- **Rechenlast:** alle bauen im selben `.build`. Nie zwei `swift build`/`swift test` gleichzeitig. Scheitert ein Build an einer Datei
  außerhalb der eigenen Karte (paralleler Kollege): nicht anfassen, 2 min warten, neu bauen, nach dem dritten Mal melden. K5 (`./build.sh`)
  läuft allein.
- **Zwischenstände:** nach jeder Karte `swift test` ganz grün. Nach K2 ordnet `classify` zu, aber der Sampler übergibt noch keine `launches`
  (Verhalten wie heute). Nach K3a zeigen Signal/Zählung `runCount`, er ist aber überall 0. Erst nach K3b sieht der Nutzer die Faltung.

## Regeln für alle Karten (aus `CLAUDE.md`/`docs/PROJECT-STATE.md` §3, gelten wörtlich)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Swift 5.9, macOS 14. Keine neue Abhängigkeit, kein Netzwerk-Code, kein
  `TimelineView`, kein neuer Timer, keine neue Prozessabfrage außer dem einen `sysctl(KERN_PROCARGS2)` je Codex-/agy-Wurzel.
- **Leichtgewicht ist hartes Kriterium:** Lesen nur je neuer Identität, Ergebnis gecacht; dauerhaft bleiben nur `pid_t` und ≤ 64 Zeichen
  Sitzungs-ID (K4: ≤ 24 Zeichen Modell, eine Stufe) je lebendem Lauf.
- **Datenschutz (Konzept §6, E21):** Aus dem Startblock nur `CLAUDE_PID`, `CLAUDE_CODE_SESSION_ID` (K4: Modell, Stufe). Nichts sonst kopieren,
  loggen (`print`, `NSLog`, `os_log`, `Logger`), cachen oder berichten. `parentID`, `ClaudeLaunch`, Sitzungs-ID, Laufbeschreibungen bleiben
  lokal; `QueryState.agents` bekommt **keine neuen Felder**. ChatGPT-Codex (`/ChatGPT.app/`) und `claude`-Prozesse werden nie gelesen.
- **Testdaten erfunden** (z. B. `CLAUDE_PID=4242`, Sitzung `test-session-1`, Token `tok-FAKE-0000`, Mail `nobody@example.invalid`),
  nie aus `ps -E` kopiert. Testmeldungen geben keinen Puffer und keinen String aus dem Block aus: Vergleiche von `ClaudeLaunch` mit
  `XCTAssertTrue(a == b, "<fester Text>")`, nie `XCTAssertEqual` auf Strings aus dem Block.
- Farben: Zustand = Ampel, Menge = Weiß abgestuft, Warnung = ein Bernstein. Keine neue Farbe, keine neue Gestaltung (Agentenzeile wie für
  Claude-Subagenten). SwiftUI ändert nie selbst die Fenstergröße.
- Nicht committen (macht der Chat). Nur die in der Karte genannten Dateien ändern. Snapshots ansehen:
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mx2 swift test --filter SnapshotTests`,
  PNGs mit Read öffnen.

---

## K1 – Startumgebung lesen (Parser + `sysctl`-Hülle)

- **Ziel:** Aus dem Startblock eines Prozesses (`KERN_PROCARGS2`) genau `CLAUDE_PID` und `CLAUDE_CODE_SESSION_ID` lesen, streng und nur aus
  dem Umgebungsteil. Warum: Die Umgebung verbindet jeden Codex-Lauf mit dem startenden Chat (Konzept §0, Weg D); der Block enthält aber
  Token und Mail des Chats.
- **Ausführer:** `umsetzer` sonnet high. **Risiko-Muster:** Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff.
- **Abnahme:** `swift test --filter LaunchEnvironmentTests`; `LaunchEnvironment.swift` lesen (≤ 180 Zeilen): kein `String` außer für die zwei
  geprüften Werte, kein Log, `memset_s` vor `deallocate`, kein `!` auf Pufferdaten.
- **Dateien:** neu `Sources/ProcessCore/LaunchEnvironment.swift`, neu `Tests/ProcessCoreTests/LaunchEnvironmentTests.swift`. Sonst nichts
  (nicht `ProcessTable.swift`, nicht `Package.swift` – das Testziel `ProcessCoreTests` gibt es schon).
- **Vorbild:** `ProcessTable.scan` (sysctl mit `mib`, Größe erfragen, Fehler → leer) und `ProcessTable.currentDirectory` (eine Hülle je PID,
  Fehler → `nil`); Tests wie `Tests/ProcessCoreTests/ProcessCoreTests.swift`.
- **Lesepaket:** Vertrag oben; Konzept §6; `Sources/ProcessCore/ProcessTable.swift` Z. 1–60 und 85–185; `Tests/ProcessCoreTests/ProcessCoreTests.swift`.
- **Regeln (fest):**
  - Layout `KERN_PROCARGS2`: `Int32 argc` (nativ, `loadUnaligned`), Programmpfad bis NUL, Füll-NULs, `argc` Argumente je bis NUL, dann
    Umgebungseinträge je bis NUL bis zur **leeren** Zeichenkette (ein einzelnes NUL), danach der Apple-Teil.
  - `parse`: `bytes.count` < 4 oder > `maxBlock` → `nil`. `argc` < 0 oder > `maxArgc` → `nil`. Programmpfad ohne NUL im Puffer → `nil`. Danach
    alle NUL-Bytes überspringen (Füllung). Genau `argc` Zeichenketten überspringen – jede muss mit NUL im Puffer enden, sonst `nil`; ihr
    Inhalt wird **nicht** angesehen. Dann Umgebungseinträge: Pufferende erreicht → fertig (Ergebnis bis dahin); leere Zeichenkette → fertig,
    der Rest (Apple-Teil) wird nie angesehen; Eintrag ohne NUL im Puffer → `nil`; mehr als `maxEnvironment` Einträge → `nil`.
  - Name exakt per Bytevergleich am Eintragsanfang: `CLAUDE_PID=` bzw. `CLAUDE_CODE_SESSION_ID=`. Erster Eintrag mit diesem Namen entscheidet,
    auch wenn sein Wert ungültig ist (spätere Einträge zählen nicht).
  - `CLAUDE_PID`: 1–7 ASCII-Ziffern, erste ≠ `0`, Wert > 1 → `pid_t`; sonst `pid = nil`.
  - `CLAUDE_CODE_SESSION_ID`: 1–64 Bytes, jedes aus `A–Z a–z 0–9 -` → `String(decoding:as: UTF8.self)` nur aus diesen Bytes; sonst `nil`.
  - `read(pid:)`: `pid ≤ 0` → `nil`. Puffergröße = `kern.argmax` (einmal gelesen, `static let`; Fehler → 1 048 576). `mib = [CTL_KERN,
    KERN_PROCARGS2, pid]`; `UnsafeMutableRawPointer.allocate(byteCount:alignment: 4)`; `defer { memset_s(…); deallocate() }`; `sysctl ≠ 0` →
    `nil`; sonst `parse` über die gelieferte Größe. Kein Feld hält den Puffer.
  - Kein `print`/`NSLog`/`os_log`/`Logger`, kein `fatalError`, kein `precondition` auf Pufferdaten.
- **Testbefehl:** `swift test --filter LaunchEnvironmentTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** Hilfsfunktion `block(argc:path:args:env:apple:padding:) -> [UInt8]` baut künstliche Blöcke aus erfundenen Werten.
  `testReadsPidAndSessionFromEnvironment` (Umgebung mit `tok-FAKE-0000`-Token, Mail-Attrappe, `CLAUDE_PID=4242`, `CLAUDE_CODE_SESSION_ID=test-session-1`);
  `testWithoutVariablesGivesEmptyLaunch` (→ `ClaudeLaunch(pid: nil, sessionID: nil)`, nicht `nil`);
  `testIgnoresClaudePidInArguments` (`CLAUDE_PID=4242` nur als Argument → `pid nil`); `testIgnoresAppleStrings` (nur hinter der leeren
  Zeichenkette → `pid nil`); `testExactNameOnly` (`CLAUDE_PIDX=5`, `XCLAUDE_PID=5`, `claude_pid=5`); `testFirstOccurrenceWins` (`=abc` dann `=55`
  → nil; `=55` dann `=66` → 55); `testRejectsBadPidValues` (`0`, `1`, leer, `12a`, `-5`, `+5`, `0012`, `12345678`, ` 42`);
  `testAcceptsSevenDigitPid` (9999999); `testRejectsBadSessionIDs` (`a/b`, 65 Zeichen, leer, `a b`, UTF-8 `äöü`; 64 Zeichen gilt);
  `testStructureErrorsGiveNil` (leer, 3 Byte, argc −1, argc 4097, argc größer als vorhandene Zeichenketten, Pfad ohne NUL, Umgebungseintrag
  ohne NUL am Ende, 8193 Einträge); `testNoSecretInResult` (`String(describing:)` des Ergebnisses enthält weder `FAKE` noch `example`);
  `testRandomBlocksNeverCrash` (2000 Blöcke 0–512 Byte aus festem Startwert, eigener LCG, nur „kein Absturz“);
  `testReadsSpawnedProcess` (`Process` mit `/bin/sleep 30`, `environment = ["CLAUDE_PID": "4242", "CLAUDE_CODE_SESSION_ID": "test-session-1",
  "PATH": "/usr/bin:/bin"]` – ausdrücklich gesetzt, erbt nie die echte Umgebung –, `read(pid:)` → beide Werte; `defer` terminate + waitUntilExit);
  `testSpawnedProcessWithoutVariables` (Umgebung nur `PATH`, `HOME=/nonexistent` → leeres `ClaudeLaunch`); `testReadFailsForBadOrGonePID`
  (`0`, `-1`, PID eines beendeten und abgewarteten `/usr/bin/true` → `nil`).
- **Fertig wenn:** `swift test` → `Executed … tests, with 0 failures`; die 15 Tests oben stehen in `LaunchEnvironmentTests`.
- **Grenzen/Verboten:** keinen anderen Code ändern, Argumente nicht durchsuchen (kommt erst mit K4), kein Test mit der echten Umgebung des
  Testlaufs (kein `ProcessInfo.processInfo.environment`, kein `read(pid: getpid())`). **Stoppsignal:** Liefert `sysctl(KERN_PROCARGS2)` für das
  eigene Kind (`/bin/sleep`) einen Fehler oder ein anderes Layout als oben – nicht raten, melden (mit `errno`, ohne Pufferinhalt).
- **Risiko:** mittel (Datenschutz, unsicherer Speicher). **Größe:** 2 Dateien, ≈ 25 Aufrufe.

## K2 – Eltern-Chat im Klassifizierer

- **Ziel:** `classify` ordnet Codex-/agy-Wurzeln über `launches` ihrem startenden Claude-Chat zu (Konzept §2) und bildet je `(Werkzeug,
  Eltern-Chat)` eine Gruppe `"<tool>-run:@<eltern-id>"` mit `parentID` – auch für Wurzeln ohne Projekt. Warum: eindeutige Zuordnung statt
  Ordner-Heuristik; Folgeläufe nach Chat-Ende dürfen nicht an einen neuen Chat mit derselben PID geraten.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter CodexUnderClaudeTests` und `--filter CodexRunGroupTests` (unverändert grün); Diff-Stichprobe
  `classify` (Regel-1-Bedingung mit `top(r)`), `AgentChat`.
- **Dateien:** geändert `Sources/Headroom/AgentClassifier.swift` (`AgentChat`, `AgentReport.subagentCount`, neu `launchCandidates(in:)`,
  `classify`: Signatur, Wurzel-Schleife `for root in roots`, `RunGroupKey`, Schleife `for (key, group) in runGroups`); neu
  `Tests/HeadroomTests/CodexUnderClaudeTests.swift`. Nicht anfassen: `CodexRunGroupTests.swift`, `AgentSampler.swift`, Server-/Waisen-Teil von `classify`.
- **Vorbild:** bestehende Laufgruppen in `classify` (`RunGroupKey`, `runGroups`); Tests wie `CodexRunGroupTests` (Hilfsfunktion `process(…)`,
  `AgentFixtures.resolver()`).
- **Lesepaket:** Vertrag oben; Konzept §2; `Sources/Headroom/AgentClassifier.swift` ganz (422 Zeilen); `Sources/Headroom/AgentSessions.swift`
  Z. 19–60 (`SessionFile`, `matches`); `Sources/ProcessCore/LaunchEnvironment.swift` (K1, nur `ClaudeLaunch`); `Tests/HeadroomTests/CodexRunGroupTests.swift`;
  `Tests/HeadroomTests/AgentFixtures.swift`.
- **Regeln (fest):**
  - `launchCandidates(in:)`: PIDs aller Prozesse mit `tool(of:) == .codex` oder `.agy` (die ChatGPT-App-Codex ist dort schon `nil`), mit oder ohne
    cwd/Projekt. Nie `claude`, nie andere Namen.
  - `top(r)`: von `r` über `lookup[ppid]` hinauf, solange der Elternteil existiert, seine PID > 1 ist und noch nicht besucht wurde; Ergebnis der
    letzte erreichte Prozess (oder `r`). *Vorfahre*: PID `c` liegt auf dieser Kette (ab `r.ppid`).
  - `validSession(c)`: `sessions[c.pid]` mit `matches(startedAtMicroseconds: c.identity.startedAtMicroseconds)`.
  - Regel 1: `L = launches[r.pid]`, `L.pid` ist PID einer Wurzel mit `tool == .claude` (`c`) **und** (`c` Vorfahre **oder**
    `c.start ≤ top(r).start`) **und** nicht (`requireSessionMatch` und `L.sessionID != nil` und `validSession(c)?.sessionId != L.sessionID`).
  - Regel 2 (nur wenn Regel 1 nichts fand und `L.sessionID != nil`): alle Claude-Wurzeln mit `validSession(c)?.sessionId == L.sessionID` und
    (Vorfahre oder `c.start ≤ top(r).start`); genau eine → Eltern-Chat, sonst keiner.
  - Eltern-id = `"claude:<pid>:<start>"` (dieselbe id wie die Claude-Zeile). Gruppe je `(tool, eltern-id)`; id `"<tool>-run:@<eltern-id>"`;
    `parentID = eltern-id`; `project` = Projekt der kleinsten PID mit Projekt, sonst `nil`; `title` = Projektname, sonst `"Codex"`/`"Antigravity"`;
    Summen, Agentenzeilen, `runningAgents = runs.count` wie die bestehenden Laufgruppen.
  - Ohne Eltern-Chat: unverändert (`codex-run:<pfad>` mit Projekt, `<tool>:<pid>:<start>` ohne Projekt), `parentID == nil`.
  - `launches == [:]` → Ergebnis bitgleich wie heute (alle `CodexRunGroupTests` grün ohne Änderung).
- **Testbefehl:** `swift test --filter CodexUnderClaudeTests`, dann `swift test --filter CodexRunGroupTests`, dann `swift test`.
- **Testfälle (zuerst, rot):** Bestand aus Attrappen: Claude-Wurzel 100 (Start S), `Python` 150 (ppid 1, Start S+5 s), `node` 160 (ppid 150),
  `codex` 200 (ppid 160, Start S+10 s, cwd Projekt).
  `testLaunchCandidatesOnlyCodexAndAgyRoots` (Claude, ChatGPT-Codex `/Applications/ChatGPT.app/Contents/Resources/codex` samt Kind, Codex-CLI
  ohne cwd, agy, node, Python → nur Codex-CLI und agy); `testDetachedRunUnderChat` (id `codex-run:@claude:100:<S>`, `parentID`, `runningAgents 1`);
  `testFollowUpRunAfterPidReuseNotAttached` (Python startet S−60 s vor dem Chat, Codex S+10 s → kein Eltern-Chat, Zeile `codex-run:<pfad>`);
  `testDirectChildOfChatAttached` (codex ← zsh ← claude 100, Codex-Start vor dem Chat-Start gefälscht → trotzdem zugeordnet, weil Vorfahre);
  `testClaudePidNotAClaudeRoot` (zeigt auf `node` → keiner); `testTwoChatsSameFolderEachOwnRun` (zwei Gruppen, je richtiger Eltern-Chat);
  `testWorktreeRunAttachedToStartingChat` (Codex-cwd in anderem Projekt → Eltern aus `launches`, `project` = Codex-Projekt);
  `testRootWithoutProjectAttached` (cwd `nil` → `codex-run:@…`, `project nil`, Titel „Codex“; ohne `launches` → `codex:<pid>:<start>`);
  `testSessionFallbackUnique`, `testSessionFallbackAmbiguous`, `testSessionFallbackIgnoresStaleSessionFile` (`procStart` passt nicht);
  `testRequireSessionMatch` (verschieden → keiner; gleich → zugeordnet; `L.sessionID nil` → Regel 1 wie ohne Pflicht);
  `testCodexAndAgyUnderSameChatSeparateGroups`; `testWorkingAgentsAndSubagentCountIncludeRunCount` (`runningAgents 1`, `runCount 2` → 3);
  `testEmptyLaunchesKeepsParentNil`.
- **Fertig wenn:** `swift test` → `with 0 failures`, `CodexRunGroupTests` unverändert.
- **Grenzen/Verboten:** Sampler nicht verdrahten (K3b), keine Faltung (K3b), keine Änderung an Server- und Waisen-Zuordnung, keine Ordner-
  Heuristik ([E1], [O1]: selbst gestarteter Codex bleibt eigene Zeile). **Stoppsignal:** Wenn eine bestehende Stelle `AgentChat` per
  memberwise-init mit Position nach `childCPUPercent` baut und die neuen Felder sie brechen, oder wenn `let`→`var` einen Test ändert – nicht
  raten, melden.
- **Risiko:** mittel (falsche Zuordnung). **Größe:** 2 Dateien, ≈ 30 Aufrufe.

## K3a – Laufzahl in Signal, Zählung und Anzeige

- **Ziel:** Alle Stellen, die „Agenten eines Chats“ zählen, lesen `workingAgents`; `AgentsLayout.signal` stellt Warten/Fragen **vor** die
  Läufe. Warum: Ein Chat, der auf den Nutzer wartet, darf durch seinen Codex-Lauf nicht zu „working“ werden – sonst verschwindet
  „waiting for you“ aus der Kopfzeile.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter RunCountTests`; Diff-Stichprobe `AgentsLayout.signal` (Reihenfolge) und `AgentsView` `chevron` (eine Zeile).
- **Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (`signal`, `detail`, `pruneExpanded`, `keepExpanded`), `Sources/Headroom/AgentsCount.swift`
  (`header`: `agents`), `Sources/Headroom/AgentsView.swift` (nur `private var chevron`: `chat.workingAgents > 0`), `Sources/Headroom/QueryState.swift`
  (`agents`: `subagents: min(max(chat.workingAgents, 0), 10_000)`); neu `Tests/HeadroomTests/RunCountTests.swift`.
  Nicht anfassen: `MonitorModel.swift`, `struct AgentsView`, `AgentsFeed.swift`, `QueryAgent` (keine neuen Felder).
- **Vorbild:** `AgentsCountTests` (Hilfsfunktion `chat(…)`, Z. 1–20) und `KeepExpandedTests`.
- **Lesepaket:** Vertrag oben; Konzept §3 [E6] und Tabelle; `Sources/Headroom/AgentsLayout.swift` Z. 100–125 und 175–220; `Sources/Headroom/AgentsCount.swift`;
  `Sources/Headroom/AgentsView.swift` Z. 700–725; `Sources/Headroom/QueryState.swift` Z. 105–135; `Tests/HeadroomTests/AgentsCountTests.swift` Z. 1–40;
  `Tests/HeadroomTests/KeepExpandedTests.swift` Z. 1–40.
- **Regeln (fest):**
  - `signal`: `.leftRunning` → `.leftRunning`; `status == .busy || runningAgents > 0 || (status == nil && activity != nil)` → `.working`;
    `activity == .waitingForUser || activity == .asking` → `.waiting`; **`runCount > 0` → `.working`**; sonst `.idle`.
  - `detail`: „n agent(s) working“ aus `workingAgents` (Singular bei 1). `pruneExpanded`/`keepExpanded`: `workingAgents > 0` statt `runningAgents > 0`.
  - `AgentsCounting.header`: `agents` = Summe `workingAgents` lokal + Fern-`subagents`; Chat- und Warten-Regeln unverändert.
- **Testbefehl:** `swift test --filter RunCountTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testWaitingChatWithRunsStaysWaiting` (Claude, `status .idle`, `activity .waitingForUser`, `runCount 1`);
  `testAskingChatWithRunsStaysWaiting`; `testIdleChatWithRunsIsWorking` (`activity nil`); `testClaudeSubagentsStillBeforeWaiting`
  (`runningAgents 1`, wartend → `.working`, wie heute); `testDetailCountsRunsAsAgents` („2 agents working“ bei 1 + 1);
  `testHeaderAgentsIncludeRunCount`; `testKeepExpandedOpensChatWithOnlyRuns` (Gruppe `.waiting` und `.working`); `testPruneKeepsChatWithOnlyRuns`;
  `testQuerySubagentsIncludeRuns` (3 bei 1 + 2, Obergrenze 10 000 bleibt); `testUnfoldedRunRowUnchanged` (`codex-run:<pfad>`, `runningAgents 2`
  → `.working`, Kopf 0 Chats, 2 Agenten).
- **Fertig wenn:** `swift test` → `with 0 failures` (bestehende `AgentsLayoutTests`, `AgentsCountTests`, `KeepExpandedTests`, `QueryStateTests` unverändert grün).
- **Grenzen/Verboten:** keine neue Gestaltung, kein neues Feld in `QueryAgent`, Menüleisten-Text unverändert. **Stoppsignal:** Wenn nach dem
  Commit von K10 eine weitere Stelle `runningAgents` als „Agenten des Chats“ liest (z. B. in `AgentsFeed.swift`/`AgentsHeadValues`) – nicht
  raten, melden (welche Stelle, welche Bedeutung).
- **Risiko:** niedrig. **Größe:** 5 Dateien, ≈ 25 Aufrufe.

## K3b – Falten und Sampler verdrahten

- **Ziel:** Der Sampler liest die Startumgebung jeder Codex-/agy-Wurzel einmal, ordnet zu und faltet die Laufzeilen als letzten Schritt
  von `measure` in den Eltern-Chat. Warum: Das ist die gewünschte Sicht „aufklappbar unter dem Hauptchat“, in jedem Takt gleich.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter RunNestingTests` und `--filter LaunchSamplerTests`; Diff `measure` (Lesen vor `classify`, `nest` nach
  `attachLoad`/`dropTranscripts`), Diff `stop()`; Snapshot `agents-codex-under-claude.png` ansehen.
- **Dateien:** neu `Sources/Headroom/RunNesting.swift`, geändert `Sources/Headroom/AgentSampler.swift` (`init`, Cache-Felder bei `cwdMissing`,
  `launchReads`, `measure`, `stop()`); neu `Tests/HeadroomTests/RunNestingTests.swift`, neu `Tests/HeadroomTests/LaunchSamplerTests.swift`;
  geändert `Tests/HeadroomTests/SnapshotTests.swift` (neuer Test `testRenderCodexUnderClaude`). Nicht anfassen: `AgentClassifier.swift`,
  `MonitorModel.swift`, `AgentsFeed.swift`, `annotate`, `countAgents`, `attachLoad`.
- **Vorbild:** `cwdCache`/`cwdMissing`/`cwdRetryRuns` in `measure` (Cache je Identität, begrenztes Wiederholen, Aufräumen über `alive`);
  Test `CodexRunGroupTests.testSamplerPreservesCodexRunsWhenOpenAndClosed`; Snapshot `SnapshotTests.testRenderAgentSince`.
- **Lesepaket:** Vertrag oben; Konzept §3, §5; `Sources/Headroom/AgentSampler.swift` Z. 96–300; `Sources/Headroom/AgentClassifier.swift` Z. 1–64;
  `Sources/Headroom/AgentsCount.swift`; `Sources/Headroom/AgentsLayout.swift` Z. 112–125 und 198–218; `Sources/Headroom/AgentsFeed.swift` (nur
  `struct AgentsHeadValues`) und in `MonitorModel.swift` die Stelle, die `agentsHead` setzt (grep `agentsHead =`); `Sources/Headroom/QueryState.swift`
  Z. 105–135; `Tests/HeadroomTests/CodexRunGroupTests.swift` Z. 1–30 und 100–120; `Tests/HeadroomTests/SnapshotTests.swift` Z. 240–295 und 462–489.
- **Regeln (fest):**
  - `RunNesting.nest`: für jede Zeile `r` mit `parentID == p`, deren `p` als id in `chats` steht: Eltern `runCount += r.runningAgents`;
    `subagents = eigene + Agenten der codex-Zeile + Agenten der agy-Zeile`; `footprint += r.footprint`; `cpuPercent += r.cpuPercent`;
    `childCPUPercent += r.cpuPercent`; `memberPIDs` = sortierte Vereinigung ohne Doppel; `r` entfällt. Alle anderen Felder des Eltern-Chats
    bleiben. Eltern fehlt → `r` bleibt unverändert. Danach `chats.sort { ($0.footprint, $1.id) > ($1.footprint, $0.id) }`. `apps`, `load`,
    `cpuMeasured` unverändert.
  - Sampler: neue Felder `launchCache: [ProcessIdentity: ClaudeLaunch]`, `launchMissing: [ProcessIdentity: (attempts: Int, runs: Int)]`.
    In `measure` nach der cwd-Schleife: `AgentClassifier.launchCandidates(in: processes)`; je Kandidat: Cache-Treffer → nutzen; sonst Eintrag in
    `launchMissing` mit `attempts ≥ launchMaxAttempts` → nichts; mit `runs < cwdRetryRuns` → `runs += 1`; sonst (oder kein Eintrag) lesen:
    `launchReads += 1`; Ergebnis ≠ `nil` → Cache, Eintrag entfernen; `nil` → `(attempts + 1, 1)` (erster Fehlschlag `(1, 1)`).
    `launches` = Cache-Werte der Kandidaten → `classify(…, launches:)` (`requireSessionMatch` bleibt Default `false`).
  - `report = RunNesting.nest(report)` nach dem `if keepReport { … } else { dropTranscripts() }`-Block, vor dem Aufräumen; `AgentSummary` aus dem
    gefalteten Bericht. Aufräumen: `launchCache`/`launchMissing` über `alive` filtern. `stop()` leert beide.
- **Testbefehl:** `swift test --filter RunNestingTests`, `swift test --filter LaunchSamplerTests`, danach `swift test`.
- **Testfälle (zuerst, rot):**
  RunNestingTests: `testFoldsRunIntoParent` (Summen, `childCPUPercent`, `memberPIDs`, `runCount`); `testParentFieldsKept` (`activity`, `status`, `model`,
  `role`, `title`, `id`, `runningAgents`); `testClaudeAgentsThenCodexThenAgy`; `testMissingParentKeepsRow`; `testRowsWithoutParentUntouched`;
  `testTotalsUnchanged` (`footprint`, `cpuPercent`, `subagentCount`); `testSortedLikeClassify`;
  `testHeadUnchangedForWorkingParent` und `testHeadUnchangedForWaitingParent` (Gruppen je Chat aus `AgentsLayout.signal`; `AgentsCounting.header`
  vor = nach, inkl. `waiting == 1` beim wartenden Eltern-Chat; dazu `AgentsHeadValues` vor = nach, gebaut genau wie `MonitorModel` `agentsHead`
  baut); `testOldRunIDPruned` (`pruneExpanded(["codex-run:<pfad>"], chats: nested)` → leer).
  LaunchSamplerTests (Sampler mit `scan: { _ in processes }` und erfundener `launchEnvironment`-Attrappe, die PIDs mitschreibt):
  `testTwoRunsReadOnceAcrossTicks` (Takte zu/offen/zu → `launchReads == 2`); `testNeverReadsChatGPTCodexOrClaude` (gemischter Bestand wie in K2
  → mitgeschriebene PIDs genau Codex-CLI und agy); `testFailedReadRetriesAtMostThreeTimes` (Attrappe liefert `nil`, 20 Läufe → `launchReads == 3`,
  gelesen in Lauf 1, 5, 9); `testEmptyLaunchIsNotRetried` (leeres `ClaudeLaunch` → 1 Lesevorgang über 10 Läufe); `testStopClearsLaunchCache`;
  `testNewIdentityReadsAgain` (gleiche PID, neuer Start); `testNestedInEveryRun` (`run(keepReport: false)`, `run(keepReport: true)`,
  `run(…, remote: true)`, `runForQuit()` → keine `codex-run:`-Zeile, Eltern `runCount 1`, bei offenem Dashboard steht die Laufzeile in `subagents`);
  `testRemoteReportHasNoRunRowAndNoIdentifiers` (`QueryState.agents(report:)` als JSON kodiert: enthält weder die erfundene Sitzungs-ID noch
  `codex exec` noch `since`; Eltern `subagents == 1`); `testRunPIDsStayInParentMembers` (`memberPIDs` des Eltern-Chats enthält Codex- und node-PID).
  Snapshot: `testRenderCodexUnderClaude` → `agents-codex-under-claude.png`: Claude-Chat „Ram Monitor Mac“, `busy`, aufgeklappt, `runCount 1`,
  Agentenzeile `codex exec` · „since 23:33“, Zeile 2 „Working“; keine eigene Codex-Zeile.
- **Fertig wenn:** `swift test` → `with 0 failures`; das PNG zeigt die Laufzeile eingerückt unter dem Chat wie eine Claude-Agentenzeile.
- **Grenzen/Verboten:** kein Timer, kein Log, keine weitere Prozessabfrage; `LeftRunningQuit` nicht ändern. **Stoppsignal:** Lässt sich
  `AgentsHeadValues` im Test nur über eine `MonitorModel`-Instanz bauen – dann nur `AgentsCounting.header` plus `report.footprint`/`cpuPercent`/
  `subagentCount` vergleichen und das in der Rückgabe nennen; ändert `nest` am Ende eine Zahl der Kopfzeile – nicht nachbessern durch
  Sonderfälle, melden.
- **Risiko:** mittel (Cache, Takt, Zahlen). Empfohlen: `zweitblick` auf den Diff. **Größe:** 5 Dateien, ≈ 40 Aufrufe.

## K4 – Modell und Stufe je Lauf

- **Ziel:** Die Agentenzeile eines Laufs zeigt „gpt-6.1-sol · medium · Working“ aus den Startargumenten (Konzept §2a „Welches Modell,
  welche Stufe?“). Warum: gleiche Pflichtangabe wie bei Claude-Subagenten.
- **Ausführer:** `umsetzer` sonnet high. **Risiko-Muster:** Tests zuerst, danach `zweitblick` auf den Diff (liest jetzt Argumente).
- **Abnahme:** `swift test --filter LaunchEnvironmentTests` und `--filter CodexUnderClaudeTests`; Diff `parse` (Argumente nur exakt `-m`/`-c`).
- **Dateien:** geändert `Sources/ProcessCore/LaunchEnvironment.swift` (`ClaudeLaunch` + `model`, `effort`; `parse`), `Sources/Headroom/AgentClassifier.swift`
  (nur die Agentenzeilen in der Schleife `for (key, group) in runGroups` bzw. der Eltern-Gruppen), `Tests/ProcessCoreTests/LaunchEnvironmentTests.swift`,
  `Tests/HeadroomTests/CodexUnderClaudeTests.swift`. Sonst nichts.
- **Vorbild:** Wertprüfung in `ModelName.display` (nur geprüfte ASCII-Teile zurückgeben) und `AgentsLayout.agentDetail`.
- **Lesepaket:** Vertrag oben; Konzept §6; `Sources/ProcessCore/LaunchEnvironment.swift`; `Tests/ProcessCoreTests/LaunchEnvironmentTests.swift` Z. 1–60;
  `Sources/Headroom/AgentClassifier.swift` Z. 315–380; `Sources/Headroom/AgentWork.swift` Z. 1–75; `Sources/Headroom/AgentsLayout.swift` Z. 196–201.
- **Regeln (fest):**
  - Beim Überspringen der `argc` Argumente (Programmpfad zählt nicht): ein Argument, das **genau** `-m` ist, macht das nächste Argument zum
    Modell-Kandidaten (erster Treffer zählt); genau `-c` macht das nächste zum Konfig-Kandidaten, der nur zählt, wenn er **genau** mit
    `model_reasoning_effort=` beginnt (erster solcher Treffer zählt). `-mgpt`, `--m`, `-m=gpt`, `--model`, `-cmodel_reasoning_effort=high`,
    `x.model_reasoning_effort=high` zählen nicht. Strukturfehler bleiben `nil` wie in K1; Modell/Stufe ändern nie, ob `parse` `nil` liefert.
  - Modell: 1–24 Bytes aus `a–z 0–9 . -`; Stufe genau eines von `low`, `medium`, `high`, `xhigh`, `max`. Sonst `nil`.
  - Umgebung und Apple-Teil werden nie nach `-m` durchsucht.
  - `classify`: Agentenzeile eines Laufs bekommt `model = ModelInfo(model: L.model, effort: L.effort)`, wenn `L.model != nil`; sonst `nil`
    (nur „Working“). Gilt für Laufgruppen mit und ohne Eltern-Chat. Der Hauptchat-`model` bleibt unberührt; `QueryState` unverändert.
- **Testbefehl:** `swift test --filter LaunchEnvironmentTests`, `swift test --filter CodexUnderClaudeTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testReadsModelAndEffortFromExactArguments` (`exec -m gpt-6.1-sol -c model_reasoning_effort=medium`);
  `testResumeWithoutModel` (`exec resume <id>` → beide `nil`); `testModelOnlyAsSeparateArgument`; `testEffortOnlyExactConfigKey`;
  `testRejectsBadModelValues` (Großbuchstaben, 25 Zeichen, `/`, leer, `-m` als letztes Argument); `testRejectsUnknownEffort` (`superhigh`, `"medium"`);
  `testModelFlagInEnvironmentIgnored`; `testProgramPathNotAnArgument` (Pfad `-m`, argc 0 → nichts);
  `testRunAgentShowsModelAndEffort` (`AgentsLayout.agentDetail` → „gpt-6.1-sol · medium · Working“); `testRunWithoutModelShowsWorking`;
  `testRemoteReportHasNoRunModel` (`QueryState.agents` als JSON enthält kein `gpt-`).
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** keine weiteren Argumente auswerten (kein Prompt, kein `-C`, kein `--sandbox`), keine Umrechnung in Anzeigenamen.
  **Stoppsignal:** Wenn die Agentenzeile das Modell nur über eine neue Gestaltung zeigen könnte – nicht raten, melden.
- **Risiko:** mittel (Datenschutz: Argumente enthalten Prompt und Pfade). **Größe:** 4 Dateien, ≈ 25 Aufrufe. Verzichtbar: entfällt K4, bleiben
  K1–K3b unberührt.

## K5 – Gerätetest und Messung

- **Ziel:** Am Gerät belegen, dass Läufe unter dem startenden Chat erscheinen, fremde Läufe getrennt bleiben, und was es kostet; [G1]–[G3]
  klären. Ergebnis `docs/architektur/messung-mx2.md`. Warum: Abnahme von M-X2 vor der 1-h-Messung M-Ü1 K11.
- **Ausführer:** `umsetzer` sonnet high (läuft allein, keine Builds parallel).
- **Abnahme:** `messung-mx2.md` lesen: je Fall Befehl, `headroom-query --agents`-Auszug (nur Werkzeug, Projekt, `subagents`), Urteil; [G1]–[G3]
  mit Urteil; Kosten-Tabelle.
- **Dateien:** neu `docs/architektur/messung-mx2.md`. Kein Quellcode. Hilfsskripte und Attrappen nur im Scratch-Ordner.
- **Vorbild:** `docs/architektur/messung-mu0.md` (Methode CPU 30-s-Fenster, `footprint`).
- **Lesepaket:** Konzept §0, §3 (Tabelle), §10; `docs/architektur/messung-mu0.md`; `build.sh`.
- **Ablauf (fest):** Skripte mit dem Write-Werkzeug in den Scratch-Ordner `$S` schreiben, nie per Heredoc; Python immer `python3 -I`.
  1. `./build.sh`; alte Instanz `osascript -e 'quit app "Headroom"'`; `open Headroom.app`; 10 s warten. `Q="Headroom.app/Contents/MacOS/headroom-query --agents"`.
  2. Attrappen: `cp /bin/sleep "$S/codex"`, `cp /bin/sleep "$S/claude"`.
  3. **Direkt** (wie `codex exec` aus der Bash): im Repo `"$S/codex" 900 &` → Erwartung: keine Codex-Zeile „Ram Monitor Mac“, der startende
     Claude-Chat hat `subagents` + 1.
  4. **Abgelöst** (wie `_arbeit`, ppid 1): Skript `abloesen.py` – startet per `subprocess.Popen([sys.executable, "-I", "-c", <innen>],
     start_new_session=True)` einen Python-Prozess, der `subprocess.Popen([S + "/codex", "900"], cwd=<repo>)` startet und darauf wartet; der
     äußere endet sofort. Erwartung wie 3, jetzt `subagents` + 2 (zwei Agentenzeilen).
  5. **Fremd:** `env -i PATH=/usr/bin:/bin HOME="$HOME" "$S/codex" 900 &` im Repo → eigene Codex-Zeile „Ram Monitor Mac“ bleibt.
  6. **Chat endet:** `"$S/claude" 900 &` im Repo (Attrappen-Chat ohne Sitzungsdatei), dann abgelöst wie 4, aber mit
     `env CLAUDE_PID=<pid der claude-Attrappe>`; prüfen: unter der Attrappe; dann Attrappe beenden → nächster Takt: eigene Codex-Zeile.
  7. **Echter Solo-Lauf:** läuft einer (`pgrep -f "starter.py _arbeit"`), prüfen, dass seine Codex-Wurzel unter dem startenden Chat steht und
     keine eigene Zeile hat; sonst „nicht beobachtet“ als Einschränkung.
  8. **[G1]** Skript `g1.py`: je lebender Codex-Wurzel `ps -E -o command= -p <pid>` lesen, nur `CLAUDE_PID` und `CLAUDE_CODE_SESSION_ID` per
     exaktem Muster herausziehen, mit `sessionId` aus `~/.claude/sessions/<CLAUDE_PID>.json` vergleichen; zusätzlich je lebendem `claude`-Prozess
     die `sessionId` bei t = 0 und t = 15 min vergleichen. **Ausgabe nur Zählwerte** („Paare gleich n, verschieden m; Sitzungen geändert k“).
     Urteil „stabil“ nur bei ≥ 3 Paaren, m = 0 und k = 0; sonst „nicht stabil“ bzw. „unklar“.
  9. **[G2]** je `claude`-Prozess: ein direktes Kind (Shell) per `ps -E` auf `CLAUDE_PID=<diese pid>` prüfen; Einstiegsart aus
     `CLAUDE_CODE_ENTRYPOINT` nur als Kategorie `claude-desktop`/`cli`/`andere`. Ausgabe: Zahl je Kategorie mit/ohne `CLAUDE_PID`.
     Kein Terminal-Chat vorhanden → „nicht prüfbar“.
  10. **[G3]** läuft ein `agy` mit einem `claude`-Vorfahren, ob es `CLAUDE_PID` trägt (ja/nein); sonst „nicht prüfbar“.
  11. **Kosten:** 10 min mit den Attrappen aus 3–5 (Blase zu), CPU im 30-s-Fenster je Minute und `footprint` von Headroom; danach Attrappen
      beenden und 10 min ohne. Grenze: Blase zu ≤ 1 % CPU (M-Ü1).
  12. Alle Attrappen beenden (`pkill -f "$S/codex"`, `pkill -f "$S/claude"`), prüfen, dass keine mehr läuft.
- **Fertig wenn:** `messung-mx2.md` hat Fälle 3–7 mit Urteil „erfüllt/verfehlt/nicht beobachtet“, [G1] mit genau einem Urteil
  „stabil/nicht stabil/unklar“, [G2], [G3], Kosten-Tabelle mit Urteil gegen 1 %, Abschnitt „Einschränkungen“ (u. a. PID-Wiederverwendung
  und `/clear` nur in Unit-Tests, mbp nicht Teil).
- **Grenzen/Verboten:** keinen Code ändern, keinen echten Codex-/agy-Lauf starten (Kosten), nichts an Solo-Dateien ändern. **Nie Werte
  aus `ps -E` oder Sitzungsdateien in Dateien oder Ausgaben schreiben** – nur Zählwerte und die Kategorien oben. **Stoppsignal:** Verfehlt ein
  Fall oder die Kostengrenze – Zahlen aufschreiben, nicht nachbessern, melden. Läuft die `sleep`-Kopie nicht (Signatur) oder liefert
  `headroom-query --agents` keine Agentenliste – nicht raten, melden.
- **Risiko:** niedrig (nur messen), Datenschutz durch Zählwert-Ausgabe begrenzt. **Größe:** 1 Datei + Skripte im Scratch, ≈ 40 Aufrufe, ≈ 45 min.

## K5b – Sitzungs-ID zusätzlich verlangen (nur bei „[G1] stabil“)

- **Ziel:** Regel 1 verlangt zusätzlich die gleiche Sitzungs-ID (Konzept §2), als weiterer Schutz gegen PID-Wiederverwendung. Nur
  ausführen, wenn `messung-mx2.md` für [G1] „stabil“ meldet; sonst entfällt die Karte.
- **Ausführer:** `handgriff` haiku high. **Aufrufgrenze: 10.** Stand-Datei: `stand-k5b.md` im Lauf-Ordner (eine Zeile je Schritt).
- **Abnahme:** Diff = eine Zeile in `measure`; `swift test` grün.
- **Dateien:** geändert `Sources/Headroom/AgentSampler.swift`, nur der Aufruf `AgentClassifier.classify(` in `measure`: Argument
  `requireSessionMatch: true` ergänzen. Sonst nichts.
- **Vorbild:** der bestehende Aufruf selbst.
- **Lesepaket:** `Sources/Headroom/AgentSampler.swift` Z. 236–250.
- **Regeln (fest):** genau dieses eine Argument; keine weitere Änderung, kein Kommentar außer einem deutschen Halbsatz „[G1] stabil, siehe messung-mx2.md“.
- **Testbefehl:** `swift test`.
- **Testfälle:** keine neuen (`CodexUnderClaudeTests.testRequireSessionMatch` deckt die Regel ab).
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** keine andere Datei. **Stoppsignal:** Schlägt ein Test fehl – nicht anpassen, melden.
- **Risiko:** niedrig. **Größe:** 1 Datei, ≤ 10 Aufrufe.

## Abnahme des Meilensteins

| Kriterium | Karte |
|---|---|
| Lauf aus einem Chat erscheint als Agentenzeile unter diesem Chat, keine eigene Codex-Zeile | K2, K3b, K5 (Fälle 3, 4, 7) |
| Selbst gestarteter Codex bleibt eigene Zeile ([O1]) | K2, K5 (Fall 5) |
| Chat endet → Lauf wieder eigene Zeile; Folgelauf nach PID-Wiederverwendung nicht beim neuen Chat | K2 (Unit), K5 (Fall 6) |
| Kopfzeile, Summen, „waiting for you“ vor = nach dem Falten | K3a, K3b |
| Nur zwei Werte aus dem Startblock, nichts geloggt, nichts nach außen | K1, K3b, K4 + `zweitblick` |
| ChatGPT-Codex und `claude` nie gelesen; je Lauf ein Lesevorgang, höchstens 3 Versuche | K2, K3b |
| Kosten Blase zu ≤ 1 % CPU | K5 (1 h angeheftet: M-Ü1 K11) |

## Offen

Nichts blockiert. O1–O3 entschieden (Konzept §10). [V1]/[V2] gehen nur auf Wunsch des Nutzers an den Solo-Chat.
