# Codex-/agy-Läufe unter dem startenden Claude-Chat (M-X2) – Detailkonzept (2026-11-16)

Risiko **mittel (Datenschutz)**: Headroom liest neu den Startblock (Argumente und Umgebung) einzelner Codex-/agy-Prozesse. Der Block
enthält auch Geheimnisse des startenden Chats. Darum gilt das Risiko-Muster: Tests zuerst, danach `zweitblick` auf den Diff (§6).
Baut auf `codex-agenten.md` (M-X1, Commit 2ee4687) auf. Entscheidungen **[E]**, Vorschläge an das Solo-Projekt **[V]**, Offenes **[O]**.

Anlass, Nutzer wörtlich: „Das Wichtigste wäre, dass dann danach beide angezeigt werden. Codex also richtig angezeigt werden unterm
Hauptchat.“ … „Und nicht nochmal extra, also die müssen eigentlich aufklappbar sein unter dem Hauptchat. Die sind jetzt nicht in die
Unterchats sortiert.“
Screenshot (This Mac): Claude-Zeile „Ram Monitor Mac · …“ und **getrennt** darunter „Codex · Ram Monitor Mac · 1 agent working“ mit
der Agentenzeile „codex exec since 23:33 · Working“; dasselbe bei „Mac-Windows-LLM-Setup“.

## 0. Fakten am Gerät (nur gelesen, 2026-11-16 ≈ 23:37)

Gelesen mit `ps -axo pid,ppid,pgid,lstart,command`, `ps -E` (ohne Rechte, gleicher Nutzer), `lsof -d cwd`, `~/.claude/sessions/*.json`,
`~/.claude/solo-daten/codex/<lauf>/{basis,stand}.json`, `starter.py` (nur gelesen). Werte hier ohne Kennungen und Mail-Adressen.

**Prozesskette eines Solo-Laufs** (Beispiel Lauf `…-auftrag-u1k78`, Projekt Ram Monitor Mac):

| PID | ppid | Programm | cwd | Bemerkung |
|---|---|---|---|---|
| 93953 | 1 | `Python … starter.py _arbeit <lauf-ordner>` | Projekt | eigene Sitzung (`start_new_session`), Waise unter launchd |
| 93955 | 93953 | `node …/bin/codex exec -m gpt-6.1-sol -c model_reasoning_effort=medium --sandbox … -C <projekt> …` | Projekt | Name `node` |
| 93958 | 93955 | `…/vendor/…/bin/codex exec …` | Projekt | Name `codex` → heute **Wurzel** im Klassifizierer |
| 94152 | 93958 | `codex-code-mode-host` | – | Mitglied der Wurzel |
| 94119 | 94118 → **32084** | `starter.py waechter <lauf-ordner>` | Projekt | Kind der Bash des Claude-Chats 32084, lebt nur, solange der Chat wartet |

- **Der Prozessbaum trennt** Lauf und Chat (ppid 1), wie in M-X1 festgestellt. Nur der Wächter hängt noch am Chat.
- **Die Umgebung verbindet sie.** Der Starter reicht die ganze Umgebung durch (`env = dict(os.environ)` beim `Popen` des Codex-Laufs,
  der `_arbeit`-Prozess erbt sie ebenso). Jeder `codex`-Prozess eines Laufs trägt darum die Variablen des **startenden** Claude-Chats:
  - `CLAUDE_PID=<pid des claude-Prozesses>` – geprüft: Lauf u1k78 → `CLAUDE_PID=32084`, Sitzungsdatei `~/.claude/sessions/32084.json`
    (cwd Ram Monitor Mac); Lauf `…-K3-I` (`codex exec resume`) → `CLAUDE_PID=66160` (cwd Mac-Windows-LLM-Setup);
    Lauf `…-K4-F` → `CLAUDE_PID=66160`.
  - `CLAUDE_CODE_SESSION_ID=<uuid>` – gleich dem Feld `sessionId` der Sitzungsdatei dieses Chats.
  - Der Dateiname der Sitzungsdatei ist die PID (`<pid>.json`), also dieselbe Zahl, mit der Headroom heute schon `sessions[pid]` liest.
- **Subagenten** eines Chats laufen im selben `claude`-Prozess: Ein Lauf, den ein Subagent startet, trägt die PID des **Hauptchats**
  (geprüft: diese Planung läuft als Subagent in 32084; die Läufe aus ihrem Chat tragen 32084).
- **Gegenprobe:** `agy` (PID 24509), aus einem Terminal-`zsh` gestartet, cwd `~`: **kein** `CLAUDE_PID`. Ein von Hand gestarteter Lauf
  ist also unterscheidbar.
- **Gleicher Ordner ≠ gleicher Chat (gegen Heuristik A):**
  - Fünf Claude-Sitzungen haben gleichzeitig denselben cwd (`…/1_LLM/Solo`, alle `idle`). „Gleiches Projekt“ wählt dort blind.
  - Lauf `…-K4-F`: Codex arbeitet mit `-C …/claude-singlechat-agent-setup-m4-wt` (Worktree eines **anderen** Repos), gestartet vom Chat
    in `Mac-Windows-LLM-Setup` (`stand.json`: `ordner` ≠ `cwd`). Die Heuristik findet dort keinen oder den falschen Chat; `CLAUDE_PID`
    zeigt richtig auf 66160.
- **Solo-Laufbuch:** `stand.json` je Lauf hat schon `sid` (= `CLAUDE_CODE_SESSION_ID`), `pid` (Starter), `codex_pid`, `karte`, `ordner`,
  `cwd`; `basis.json` hat `ordner`, `modell`, `stufe`, aber keine Sitzungskennung. 80 Lauf-Ordner, davon 73 heute (Spitze: 8 Läufe in
  25 min).
- **Größe des Startblocks:** `kern.argmax` = 1 048 576 Byte; ein Codex-Lauf belegt real ≈ 4–10 KB (Argumente + ~70 Variablen).
- **Geheimnisse im Block (Datenschutz):** u. a. `CLAUDE_CODE_MESSAGING_TOKEN`, `CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_CODE_USER_EMAIL`,
  Konto-/Organisations-UUID, `SSH_AUTH_SOCK`. Headroom darf davon nichts halten (§6). Dass Codex sie überhaupt bekommt, ist ein Befund
  für das Solo-Projekt ([V2]).

**Im Code heute** (Anker): `AgentClassifier.classify` legt Codex-/agy-Wurzeln mit Projekt je `RunGroupKey(tool, path)` zu einer Zeile
`codex-run:<pfad>` / `agy-run:<pfad>` zusammen (Schleife `for (key, group) in runGroups`). `AgentSampler.measure` ruft danach
`countAgents` (setzt `runningAgents` **nur** für Claude-Chats aus `subagents/`), bei offenem Dashboard `annotate` (setzt `subagents`
für Claude-Chats, **überschreibt**) und `attachLoad`. Headroom liest heute **keine** Argumente und keine Umgebung: `ProcessSnapshot` hat
nur Name, Pfad, ppid, cwd (`ProcessCore/ProcessTable.swift`). Quit gibt es nur für `.leftRunning` (`AgentsLayout.quitTarget`,
`LeftRunningQuit`).

## 1. Wege und Entscheidung

| Weg | Genauigkeit (am Bestand) | Kosten | Sicherheit/Datenschutz | Urteil |
|---|---|---|---|---|
| **A** gleiches Projekt (cwd) wie ein Claude-Chat | falsch bei 5 Chats im selben Ordner, falsch beim Worktree-Lauf K4-F, falsch bei von Hand gestartetem Codex im selben Ordner | null (cwd ist schon da) | nichts Neues | nur Heuristik – **verworfen** als Regel; nicht einmal als Rückfall (§2, [O1]) |
| **B** Markierung durch den Starter | eindeutig | null in Headroom, wenn sie über die Umgebung kommt | – | **ist schon da**: `CLAUDE_PID`/`CLAUDE_CODE_SESSION_ID` werden heute durchgereicht. Kein Änderungswunsch nötig, nur Vertrag: [V1] |
| **B2** Headroom liest `stand.json` (`sid`) aus dem Solo-Laufbuch | eindeutig, nur Solo-Läufe | neue Dateizugriffe auf einen Ordner mit 80+ Unterordnern; Pfad nur über `SOLO6_DATEN` bekannt | Laufbuch enthält Pfade und Schritt-Texte | **verworfen** (teurer, Solo-gebunden) |
| **B3** Wächter-Kette (`waechter <lauf>` hängt am Chat, `_arbeit <lauf>` am Lauf) | eindeutig, solange der Wächter lebt | Argumente zweier Python-Prozesse lesen | wie D | **verworfen**: Wächter lebt nur, während der Chat wartet |
| **C** Projekt-Gruppenzeile über Claude-Chat und Läufen | löst die Zuordnung nicht (welcher der 5 Chats?) | eine Ebene mehr, mehr Höhe | – | **verworfen**: Nutzer will die Läufe **unter dem Hauptchat**, keine neue Ebene |
| **D** Startumgebung des Laufs lesen (`sysctl KERN_PROCARGS2`), nur `CLAUDE_PID` (und Sitzungs-ID) übernehmen | eindeutig für jeden Lauf, den ein Claude-Chat startet – Solo-Starter, direkter `codex exec` aus der Bash, Subagent-Läufe, Worktree-Läufe | ein `sysctl` **je neuer Codex-/agy-Wurzel**, Ergebnis je Identität gecacht (§5) | Puffer enthält Geheimnisse → nur im Stack-Rahmen parsen, sofort verwerfen (§6) | **gewählt** |

**[E1] Weg D, ohne Rückfall auf A.** Ein Lauf hängt unter einem Claude-Chat **genau dann**, wenn seine Startumgebung auf einen lebenden
Claude-Chat dieses Rechners zeigt (§2). Sonst bleibt er eine eigene Laufzeile wie heute (`codex-run:<pfad>`). Begründung: D ist am Bestand
eindeutig, kostet fast nichts und braucht keine Änderung im Solo-Projekt; A wäre in zwei der drei heute beobachteten Lagen falsch.

## 2. Zuordnungsregel (rein, im Klassifizierer)

**[E2] Eingabe.** `classify` bekommt zusätzlich `launches: [pid_t: ClaudeLaunch]` – je Codex-/agy-**Wurzel** (Name `codex` außerhalb der
ChatGPT-App bzw. `agy`) das gelesene Paar `ClaudeLaunch(pid: pid_t?, sessionID: String?)`. Vorgabe `[:]` → Verhalten exakt wie heute.

**[E3] Eltern-Chat finden** (in dieser Reihenfolge, erster Treffer gilt):
1. `launch.pid` ist die PID einer **Claude-Wurzel** dieses Laufs (`tool == .claude`) **und** deren Start ≤ Start der Lauf-Wurzel
   (`identity.startedAtMicroseconds`). Die Startreihenfolge schützt gegen PID-Wiederverwendung: Ein Chat, der nach dem Lauf startet, kann
   ihn nicht gestartet haben.
2. Sonst, wenn `launch.sessionID` gesetzt ist: **genau eine** Claude-Wurzel, deren gültige Sitzungsdatei (`sessions[pid]`, `matches(start)`)
   dieselbe `sessionId` trägt, mit Start ≤ Lauf-Start. Zwei Treffer → keine Zuordnung. (Rückweg, falls ein Claude-Build `CLAUDE_PID` nicht
   setzt; am Gerät klären, [G2].)
3. Sonst: kein Eltern-Chat.

Bewusst **nicht** verlangt: dass `sessionId` und `CLAUDE_CODE_SESSION_ID` bei Regel 1 übereinstimmen – ein `/clear` im selben Prozess
könnte die Sitzungs-ID wechseln, der Lauf gehört trotzdem zu diesem Chat ([G1]).

**[E4] Gruppen.** Läufe **mit** Eltern-Chat gruppieren je `(Werkzeug, Eltern-Chat-id)`, egal in welchem Ordner sie arbeiten (Worktree-Fall).
id: `"<tool>-run:@<eltern-id>"`, z. B. `codex-run:@claude:32084:<start>` – das Präfix `codex-run:`/`agy-run:` bleibt, damit
`AgentsCounting.isChat` sie weiter nie als Chat zählt. Neues Feld `AgentChat.parentID: String? = nil` = Eltern-Chat-id.
`project` = Projekt der kleinsten Lauf-PID (wie heute). Läufe **ohne** Eltern-Chat: unverändert `RunGroupKey(tool, path)`, id
`codex-run:<pfad>`, `parentID == nil`; Wurzeln ohne Projekt unverändert `<tool>:<pid>:<start>`.

## 3. Falten: Läufe werden Agentenzeilen des Chats

**[E5] Wo.** Eine reine Funktion `RunNesting.nest(_ report: AgentReport) -> AgentReport`, aufgerufen in `AgentSampler.measure` **als letzter
Schritt** – nach `countAgents`, `annotate` und `attachLoad` (die sonst `runningAgents`/`subagents` des Eltern-Chats überschreiben würden),
in **jedem** Lauf (Blase zu, Dashboard offen, Board, Fernanfrage, `runForQuit`). Der Last-Block (`AgentLoad`) wird vorher gerechnet und
bleibt dadurch unverändert (Codex-CPU zählt weiter nicht als „Claude“).

**[E6] Was** – für jede Zeile `r` mit `parentID == p`, deren Eltern-Chat `p` in `report.chats` steht:
- Eltern-Chat: `runningAgents += r.runningAgents`; `subagents = eigene + r.subagents` (Claude-Agenten zuerst in ihrer Ordnung, dann die
  Läufe nach Start, dann PID; Codex vor agy bei Gleichstand); `footprint += r.footprint`; `cpuPercent += r.cpuPercent`;
  `childCPUPercent += r.cpuPercent`; `memberPIDs` = sortierte Vereinigung (keine PID doppelt).
- `activity`, `status`, `model`, `role`, `title`, `id` des Eltern-Chats bleiben.
- Die Zeile `r` entfällt aus `report.chats`. Danach `chats` neu sortieren wie `classify` (Footprint absteigend, dann id).
- Fehlt der Eltern-Chat (sollte nicht vorkommen, beide stammen aus demselben `classify`): `r` bleibt als eigene Zeile, `parentID` bleibt
  gesetzt, nichts geht verloren.

**[E7] Agentenzeile eines Laufs** bleibt wie in M-X1: `type` = „codex exec“ bzw. „agy“, `description` = „since HH:mm“, `id` = `"<pid>:<start>"`;
Zeile 2 „Working“. Mit K4 (§8) zusätzlich Modell · Stufe aus den Startargumenten, z. B. „gpt-6.1-sol · medium · Working“ (§2a
„Welches Modell, welche Stufe?“). Keine neue Gestaltung: dieselbe Agentenzeile wie für Claude-Subagenten.

**Folgen der Faltung (geprüft gegen den Code):**

| Bereich | Verhalten |
|---|---|
| Zählung K1 (`AgentsCounting.header`) | **unverändert in der Summe**: Läufe waren nie Chats; ihre `runningAgents` stehen jetzt im Eltern-Chat. Claude-Chat zählt als „arbeitend“ weiter nur bei `status == .busy`. Test: Kopfzeile vor und nach `nest` gleich. |
| `AgentReport.footprint`, `cpuPercent`, `subagentCount` (AI-Item, Menüleiste) | gleich vor und nach `nest` (Summen wandern nur). |
| Gruppe/Signal (`AgentsLayout.signal`) | Ein wartender Claude-Chat mit laufendem Codex steht bei **working** (`runningAgents > 0`) – gewollt: dort arbeitet etwas. K9 „for n min“ beginnt beim Gruppenwechsel. |
| Aufklappen (`expanded`, K8 „immer aufgeklappt“) | Schlüssel bleibt die Eltern-Chat-id. `keepExpanded` klappt arbeitende Chats mit `runningAgents > 0` ohnehin auf → Läufe sofort sichtbar. Alte ids `codex-run:<pfad>` fallen über `pruneExpanded` weg (einmaliges Springen, kein Datenverlust). |
| Reserve/Höhe | Je Lauf wird aus „Laufzeile + Agentenzeile“ (2 Plätze) eine Agentenzeile (1 Platz). Die Liste schrumpft; im Board nach K7 erst nach 60 s oder Nutzeraktion. `maxAgentRows` (8) gilt für Claude-Agenten und Läufe zusammen, Rest „more“. |
| Quit „left running“ | unverändert: Läufe sind nie `.leftRunning`; `LeftRunningQuit` findet ihre PIDs weiter in `memberPIDs` eines Chats und lässt sie unberührt. Der Claude-Chat hat keinen Quit. |
| Reiter All / This Mac | lokal gefaltet. `toolCounts` zählt gefaltete Läufe nicht mehr als Codex-Zeile (folgt den Zeilen). |
| Reiter Alias, Fernzeilen | Die Faltung geschieht beim **Erzeuger**: Der Fern-Mac faltet selbst, `QueryState.agents` sendet den Eltern-Chat mit größerem `subagents`, `ram`, `cpuPct`, `procs` und keine Laufzeile. Keine neuen Felder, nur Zahlen (E21). Ein Fern-Mac mit älterem Headroom sendet weiter getrennte Laufzeilen – erst nach dessen Update gefaltet. |
| Fernläufe (Mac-Chat startet Codex per `fernlauf.py` auf mbp) | **nicht** gefaltet: ssh reicht `CLAUDE_PID` nicht weiter, und über die Leitung gehen keine Kennungen (E21). Sie bleiben auf dem mbp-Reiter eine Laufzeile. Zuordnung über das Verteiler-Laufbuch gehört zu M-Ü3 ([O3]). |
| Neuzeichnen (K10) | Faltung ist deterministisch, Agentenzeilen ohne Zeitstempel außer dem festen „since HH:mm“ → kein Flackern, keine zusätzlichen `publish`. |
| Eltern-Chat endet, Lauf läuft weiter | Regel 1 findet keinen Chat mehr → der Lauf wird wieder eigene Zeile `codex-run:<pfad>` (sichtbar, nicht versteckt). |

## 4. Zusammenspiel mit M-Ü1 und Reihenfolge

**[E8] Bau nach dem Commit von M-Ü1 K10, vor K11.** Die Karten hier ändern `AgentClassifier.swift`, `AgentSampler.swift` und neue Dateien,
**nicht** `AgentsLayout.swift`, `MonitorModel.swift`, `AgentsView.swift` (K8–K10 arbeiten dort, Stand: uncommittete Änderungen in
`AgentsLayout.swift`, `MonitorModel.swift`). Keine Dateiüberschneidung, aber ein gemeinsames `.build` – darum nacheinander, nicht
parallel. Vor K11 (1 h angeheftet messen), damit die Messung den Endstand mit dem neuen `sysctl` abdeckt. K8 (immer aufgeklappt) ist
Voraussetzung für die gewünschte Sicht „ohne Klick sichtbar“, aber nicht für den Bau.

## 5. Leichtgewicht

- **Ein neuer Lesezugriff, mit Beleg:** `sysctl(KERN_PROCARGS2)` je **neuer** Codex-/agy-Wurzel-Identität (pid + Start), einmal im Leben des
  Prozesses; Ergebnis (auch „nichts gefunden“) im Sampler je `ProcessIdentity` gecacht und mit den anderen Caches über `alive` aufgeräumt.
  Der Startblock ändert sich nach `exec` nicht, ein zweiter Lesevorgang wäre wertlos. Mengen: 73 Läufe am 16.11. → im Mittel ≈ 3/h, Spitze
  8 in 25 min. Je Lesevorgang ≈ 4–10 KB Nutzdaten.
- **Puffer:** Größe `kern.argmax` (einmal gelesen, statisch), je Lesevorgang angelegt und sofort freigegeben; kein Feld hält ihn. Dauerhaft
  bleiben nur ≤ 1 `pid_t` + ≤ 64 Zeichen Sitzungs-ID je lebendem Lauf (Bytes).
- **Kein neuer Timer**, kein neuer Dateizugriff, keine neue Prozess-Abfrage für Nicht-Läufe. Läuft in jeder Takt-Stufe (auch Blase zu),
  weil Zählung und Fernbericht die gefaltete Form brauchen – die Kosten sind je Lauf einmalig, nicht je Takt.
- **Zähler für den Beleg:** `AgentSampler.launchReads` (wie `subagentAccesses`); Test: zwei Takte mit denselben zwei Läufen → genau
  2 Lesevorgänge. Budget M-Ü1 (≤ 1 % CPU, ≤ 30 MB; angeheftet ≤ 1,5 %, ≤ 40 MB) wird in K11 mit gemessen.

## 6. Sicherheit und Datenschutz

**[E9] Der Startblock ist Angreifer- und Geheimnisstoff.** Regeln für `LaunchEnvironment`:
- Parsen **im Puffer**, ohne `String` für fremde Variablen zu bauen. Übernommen werden nur zwei Werte: `CLAUDE_PID` (nur Ziffern, 1–7
  Stellen, > 1, passt in `pid_t`) und `CLAUDE_CODE_SESSION_ID` (Muster `[A-Za-z0-9-]{1,64}`). Name exakt (`CLAUDE_PIDX=` gilt nicht),
  erster Treffer zählt. Alles andere – Token, Mail, Konto-UUIDs, `SSH_AUTH_SOCK`, Pfade in den Argumenten – wird nie kopiert, nie geloggt,
  nie gecacht, nie in einen Bericht gelegt.
- Strukturprüfung: `argc` (Int32) plausibel (0 … 4096), jede Zeichenkette endet innerhalb des Puffers mit NUL, sonst Ergebnis `nil`.
  Fehler des `sysctl` (fremder Nutzer, Prozess weg, `ENOMEM`) → `nil`, kein Wiederholen in derselben Identität.
- Nur Prozesse, die der Klassifizierer schon als Codex-/agy-Wurzel erkennt, werden gelesen – keine Breitensuche über alle Prozesse.
- Ein lokaler Prozess desselben Nutzers könnte `CLAUDE_PID` fälschen und sich unter einen Chat hängen. Folge: nur Anzeige, gleicher Nutzer,
  keine Rechte, kein Quit → hingenommen.
- **Nach außen (E21):** keine neuen Felder. `parentID`, `ClaudeLaunch`, Sitzungs-ID und Laufbeschreibungen bleiben lokal;
  `QueryState.agents` sendet weiter nur Werkzeug, Projekt-/Chatname wie heute und Zahlen. Test: Fernbericht enthält weder die
  Sitzungs-ID noch „codex exec“ noch „since“.
- Das Risiko-Muster gilt für K1 (Geheimnisse im Speicher): Tests zuerst, nach der Umsetzung `zweitblick` auf den Diff.

## 7. Vorschläge an das Solo-Projekt (dort entscheiden; hier wird nichts geändert)

**[V1] Vertrag „Umgebung zum Chat“** – Wortlaut für `skills/1-codex/starter.py` (Docstring oben, Abschnitt Lauf-Ordner):
> „Der Codex-Prozess erbt `CLAUDE_PID` und `CLAUDE_CODE_SESSION_ID` des aufrufenden Claude-Chats unverändert (auch bei `weiter`, wo sie
> vom gerade aufrufenden Chat stammen). Headroom ordnet Läufe darüber dem startenden Chat zu. Wer die Umgebung des Codex-Prozesses
> künftig einschränkt, erhält diese zwei Variablen ausdrücklich.“

Dazu ein Test im Solo-Projekt, der die Umgebung des gestarteten Prozesses auf beide Variablen prüft. Headroom braucht sonst nichts.

**[V2] Geheimnisse nicht an Codex weiterreichen (Sicherheitsbefund, dringlich):** Heute bekommt jeder Codex-Lauf mit
`--sandbox danger-full-access` die ganze Umgebung des Claude-Chats, darunter `CLAUDE_CODE_MESSAGING_TOKEN` und
`CLAUDE_CODE_MESSAGING_SOCKET` (Steuerkanal des Chats), `CLAUDE_CODE_USER_EMAIL` und Konto-/Organisations-Kennungen. Wortlaut:
> „`starter.py` entfernt vor dem `Popen` des Codex-Laufs aus `env` alle Variablen mit Präfix `CLAUDE_CODE_MESSAGING_`, `CLAUDE_CODE_OAUTH`,
> sowie `CLAUDE_CODE_USER_EMAIL`, `CLAUDE_CODE_ACCOUNT_UUID`, `CLAUDE_CODE_ORGANIZATION_UUID`; `CLAUDE_PID` und
> `CLAUDE_CODE_SESSION_ID` bleiben ([V1]).“

[V2] ist unabhängig von diesem Konzept; Headroom funktioniert mit und ohne [V2], solange [V1] gilt.

## 8. Schnitt in Karten (Überschrift, Dateien, Testidee – ausführliche Karten folgen)

Vertrag (Namen, für alle Karten gleich): `struct ClaudeLaunch: Equatable, Sendable { let pid: pid_t?; let sessionID: String? }`,
`enum LaunchEnvironment { static func parse(_ bytes: UnsafeRawBufferPointer) -> ClaudeLaunch?; static func read(pid: pid_t) -> ClaudeLaunch? }`
(ProcessCore), `AgentChat.parentID: String? = nil`, `AgentClassifier.launchCandidates(in:) -> Set<pid_t>`,
`classify(…, launches: [pid_t: ClaudeLaunch] = [:])`, `enum RunNesting { static func nest(_ report: AgentReport) -> AgentReport }`,
`AgentSampler.init(…, launchEnvironment: @escaping (pid_t) -> ClaudeLaunch? = { LaunchEnvironment.read(pid: $0) })`,
`AgentSampler.launchReads`.

| Karte | Inhalt | Dateien | Testidee (zuerst rot) | Folge |
|---|---|---|---|---|
| **K1 – Startumgebung lesen** (Risiko-Muster) | Parser + `sysctl`-Hülle, nur zwei Werte | neu `Sources/ProcessCore/LaunchEnvironment.swift`, neu `Tests/ProcessCoreTests/LaunchEnvironmentTests.swift` | Künstlicher Block (argc, Pfad, Argumente, Umgebung mit Token/Mail/`CLAUDE_PID=32084`) → `pid 32084`; ohne Variable → `nil`; `CLAUDE_PIDX=5`, `CLAUDE_PID=0`, `=12a`, 8 Stellen → kein pid; abgeschnittener Block, `argc` 10⁶, fehlendes NUL → `nil`; Sitzungs-ID mit `/` → `nil`. Echt: `/bin/sleep` mit `CLAUDE_PID=4242` starten, `read(pid:)` → 4242, danach beenden; eigener Prozess ohne Variable → `pid nil`. | zuerst |
| **K2 – Eltern-Chat im Klassifizierer** | Regel §2, Gruppen §2 [E4], `parentID` | geändert `Sources/Headroom/AgentClassifier.swift` (`AgentChat`, `launchCandidates`, `classify`-Laufgruppen), neu `Tests/HeadroomTests/CodexUnderClaudeTests.swift` | Gültiger Bezug → id `codex-run:@claude:<pid>:<start>`, `parentID` gesetzt; Chat startet nach dem Lauf → kein Bezug; `CLAUDE_PID` ist keine Claude-Wurzel → kein Bezug; zwei Chats im selben Ordner mit je eigenem Lauf → zwei Gruppen, je richtiger Eltern-Chat; Worktree-Lauf (anderes Projekt) → Eltern-Chat aus dem Bezug; Sitzungs-ID-Rückweg eindeutig/zweideutig; ohne `launches` alle `CodexRunGroupTests` unverändert grün. | nach K1 (braucht `ClaudeLaunch`) |
| **K3 – Falten und Sampler verdrahten** | `RunNesting.nest`, Lesen mit Cache und Zähler, Aufrufreihenfolge in `measure` | neu `Sources/Headroom/RunNesting.swift`, geändert `Sources/Headroom/AgentSampler.swift` (`init`, Cache, `measure`), neu `Tests/HeadroomTests/RunNestingTests.swift`, Snapshot-Fall in `Tests/HeadroomTests/SnapshotTests.swift` | Summen und Reihenfolge nach [E6]; Kopfzeile (`AgentsCounting.header`), `footprint`, `subagentCount` vor = nach; Eltern fehlt → Zeile bleibt; Sampler: zwei Takte, Blase zu und offen → `launchReads == 2` für 2 Läufe, Faltung in beiden Takten, `countAgents`/`annotate` überschreiben die Läufe nicht; `QueryState.agents` ohne Laufzeile, `subagents` inkl. Läufe, keine Sitzungs-ID im JSON; `LeftRunningQuit` unverändert; `pruneExpanded` verwirft `codex-run:<pfad>`. Snapshot: Claude-Zeile aufgeklappt mit „codex exec · since 23:33“. | nach K2 |
| **K4 – Modell und Stufe je Lauf** (§2a) | aus demselben Block `-m <modell>` und `model_reasoning_effort=<stufe>` lesen, als `SubagentInfo.model` | geändert `LaunchEnvironment.swift` (`ClaudeLaunch` + `model`, `effort`), `AgentClassifier.swift` (Laufzeilen), Tests in K1-/K2-Dateien | `exec` und `exec resume`; Modell nur `[a-z0-9.-]{1,24}`, Stufe nur aus `low|medium|high|xhigh|max`; fehlt → nur „Working“; Fernbericht unverändert (kein Modell aus Läufen). | nach K3; kann entfallen, ohne K1–K3 zu berühren |
| **K5 – Gerätetest und Messung** | Board mit echtem Solo-Lauf, Kosten | neu `docs/architektur/messung-mx2.md` | Solo-Lauf aus einem Chat starten → Zeile erscheint unter dem Chat, keine eigene Codex-Zeile; zwei Läufe parallel → zwei Agentenzeilen; Chat beenden → Lauf wird eigene Zeile; `/clear`-Fall [G1]; agy aus Claude [G3]; `launchReads` und Footprint im Log; mbp nach Update. | nach K3/K4, mit K11 von M-Ü1 |

K1 ∥ nichts (alles hängt an K1); K2 → K3 → K4 nacheinander (gleiche Dateien). Ausführer und Lesepakete legt die Kartenplanung fest.

## 9. Risiken

| Risiko | Wirkung | Gegenmittel |
|---|---|---|
| Geheimnisse aus dem Startblock landen im Speicher, Log oder Bericht | Datenschutz | §6: nur zwei Werte, Parser im Puffer, Tests mit Token-Attrappe; `zweitblick` auf K1 |
| Claude Code ändert oder entfernt `CLAUDE_PID` | keine Zuordnung mehr → Läufe wieder als eigene Zeilen (heutiger Stand, kein Fehler) | Sitzungs-ID-Rückweg (§2 Regel 2); K5 prüft je Claude-Version |
| Solo-Starter bereinigt künftig die Umgebung | wie oben | [V1] als Vertrag dort |
| PID-Wiederverwendung | falscher Eltern-Chat | Startreihenfolge (Regel 1); Sitzungs-ID-Rückweg nur bei eindeutigem Treffer |
| Eltern-Chat RAM springt um den Codex-Anteil | Nutzer sieht größere Zahl am Claude-Chat | gewollt: Summe der sichtbaren Zeilen = Kopfwert; Last-Block bleibt getrennt |
| Fern-Mac mit alter Version | gemischte Anzeige (lokal gefaltet, fern nicht) | Update auf mbp in K5 |
| Gleichzeitiger Bau mit M-Ü1 | `.build`-Konflikt | [E8]: nach K10 |

## 10. Offen

**Für den Nutzer (je mit Empfehlung):**
- **[O1]** Codex/agy, das du **selbst** (Terminal) im selben Ordner wie ein Claude-Chat startest: eigene Zeile wie heute oder auch unter den
  Chat (Heuristik A)? **Empfehlung: eigene Zeile** – es ist kein Agent dieses Chats, und A ordnet bei mehreren Chats im Ordner blind zu.
- **[O2]** [V1] und [V2] an den Solo-Chat geben? **Empfehlung: ja, [V2] zuerst** (Steuer-Token des Chats liegt heute in jedem Codex-Lauf).
- **[O3]** Fernläufe (Mac-Chat startet Codex auf mbp) vorerst getrennt auf dem mbp-Reiter lassen und die Zuordnung mit M-Ü3 (Verteiler-
  Laufbuch) lösen? **Empfehlung: ja** – über ssh darf keine Kennung laufen (E21), eine Lösung braucht das lokale Laufbuch.

**Mit Default entschieden (umlenkbar):** Weg D ohne A-Rückfall [E1]; Lauf mit beendetem Eltern-Chat wird wieder eigene Zeile; Eltern-Chat
zeigt RAM/CPU inklusive seiner Läufe, Last-Block nicht; Claude-Agenten vor Läufen in der Agentenliste; Läufe zählen nicht in `toolCounts`
als Codex-Zeile; Bau nach M-Ü1 K10, vor K11 [E8]; K4 (Modell/Stufe) als eigene, verzichtbare Karte.

**Nur am Gerät zu klären (K5):**
- **[G1]** Ändert `/clear` oder ein Fortsetzen im selben Prozess die `sessionId` in `~/.claude/sessions/<pid>.json`? (Regel 1 ist davon
  unabhängig; betrifft nur den Rückweg.)
- **[G2]** Setzt Claude Code im Terminal (nicht Desktop-App) `CLAUDE_PID` ebenso? Heute nur an Desktop-Chats (`CLAUDE_CODE_ENTRYPOINT`
  = `claude-desktop`) gesehen.
- **[G3]** Trägt ein aus einem Claude-Chat gestartetes `agy` die Variablen (heute lief nur ein Terminal-`agy` ohne sie)?
- **[G4]** Footprint/CPU über 1 h angeheftet mit Läufen (gemeinsam mit M-Ü1 K11).
