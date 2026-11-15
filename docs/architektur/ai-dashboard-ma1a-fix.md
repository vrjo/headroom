# M-A1a – Fix-Karte F1 (aus Review `zweitblick` 2026-11-16, 6 Befunde, 0 hoch)

**Ausführer:** `umsetzer` sonnet hoch · **Hängt ab von:** Commit `ad5a7dd`
**Lesepaket:** diese Datei; `ai-dashboard-ma1a-karten.md` „Für alle Karten“ und „Vertrag“;
`Sources/Headroom/AgentClassifier.swift`, `AgentSessions.swift`, `AgentSampler.swift`;
`MonitorModel.swift` nur `// MARK: Agenten` und Z. 700–720 (Thermal-Timer als Vorbild).
**Abnahme:** `swift test` gesamt ohne Fehler (vorher 87), neue Tests unten grün; `swift build` → `Build complete!`;
`HEADROOM_AGENTS_LIVE=1 swift test --filter AgentLiveCheck` liefert weiter `AGENTCHECK`-Zeilen.

Tests zuerst (rot), dann Code. Regeln „Für alle Karten“ gelten (nichts committen, Swift 5.9, E4 usw.).

## F1.1 Waisen, die Agenten beherbergen (mittel)
`AgentClassifier.swift` ≈ Z. 103–105, 233–239. Ein `tmux`-/`screen`-Server mit ppid 1 und cwd im Projekt wird
heute „left running“; in M-A1b könnte Quit ihn beenden und damit alle Chats darin.
- Eine Waise ist **nicht** „left running“, wenn unter ihren Nachfahren eine Agenten-Wurzel oder ein
  Codex-Server liegt.
- Zusätzlich nie „left running“: Prozessname `tmux`, `screen`, `mosh-server`, `zellij` (feste Liste, Kommentar
  mit Grund).
- Was dann mit ihnen passiert: wie ein unbekannter Prozess (ignoriert); Agenten darin bleiben eigene Wurzeln.
- Tests: tmux-Waise in bekanntem Projekt mit Kind `zsh` → `claude`-Wurzel: tmux nicht in `leftRunning`, der Chat
  existiert; `node`-Waise mit Kind `bash` → `claude`: ebenfalls nicht; einfache `node`-Waise ohne Agenten: weiterhin
  „left running“. Fixtures im Test-Code bauen (nicht `agents.json` ändern, sonst kippen Summen bestehender Tests).

## F1.2 `isProjectLocation` lässt `~/Library` durch (mittel)
`AgentClassifier.swift` ≈ Z. 83–88: zusätzlich `parts[2] == "Library"` ablehnen. Testfall
`/Users/test/Library/Application Support/X` → false in `testServerHelpersOutsideProjectsAreNotProjects`.

## F1.3 Sitzungsdatei sicher öffnen (niedrig)
`AgentSessions.swift` ≈ Z. 104–110. Heute: Größe per `attributesOfItem` (folgt Symlink nicht), dann
`Data(contentsOf:)` (folgt ihm) – Symlink auf `/dev/zero` oder FIFO blockiert/bläht den Hauptfaden.
- `open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)`, `fstat` → nur `S_ISREG`, sonst nil; höchstens 65 537 Byte
  lesen, > 65 536 → nil; `close` immer (`defer`).
- Tests: Symlink `<pid>.json` → gültige Datei: nil; FIFO (`mkfifo`) `<pid>.json`: nil und kehrt sofort zurück;
  bestehende 64-KB-Tests bleiben grün.

## F1.4 cwd-Cache altert nicht (niedrig)
`AgentSampler.swift` ≈ Z. 94–103.
- Fehlschläge (`cwdMissing`) höchstens 4 Läufe merken, dann neu versuchen.
- Nachfahren eines Codex-Servers: cwd bei offenem Dashboard (`keepReport == true`) in jedem Lauf neu lesen
  (sie wechseln mit `cd` das Projekt); Wurzeln und alle übrigen bleiben gecacht.
- Test im Stil von `testCwdOnlyForCandidates` mit zählendem `currentDirectory`: Fehlschlag wird im 5. Lauf neu
  gefragt; Server-Kind bei `keepReport: true` jeden Lauf, bei `false` nur einmal.

## F1.5 Timer im `.common`-Modus (niedrig)
`MonitorModel.swift`, `// MARK: Agenten`: den Agenten-Timer wie den Thermal-Timer (≈ Z. 711) in
`RunLoop.main` mit `.common` einhängen, damit der 3-s-Takt beim Scrollen weiterläuft. `scheduleProcessTimer`
**nicht** ändern.

## Nicht hier
Befund 6 (`AgentProject.path` ungefiltert) → M-A1b: jede Pfadanzeige durch `AgentText.clean` (steht im Plan).

**Stoppsignal:** F1.1 braucht Änderungen an `ProcessScanner` oder am Beenden-Pfad → melden.
**Größe:** 4–5 Dateien, ≤ 45 Aufrufe.
