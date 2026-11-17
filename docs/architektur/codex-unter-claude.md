# Codex-/agy-Läufe unter dem startenden Claude-Chat (M-X2) – Detailkonzept (2026-11-16)

Risiko **mittel (Datenschutz)**: Headroom liest neu den Startblock (Argumente und Umgebung) einzelner Codex-/agy-Prozesse. Der Block
enthält auch Geheimnisse des startenden Chats. Darum gilt das Risiko-Muster: Tests zuerst, danach `zweitblick` auf den Diff (§6).
Baut auf `codex-agenten.md` (M-X1, Commit 2ee4687) auf. Entscheidungen **[E]**, Vorschläge an das Solo-Projekt **[V]**, Offenes **[O]**.
**Stand 2026-11-16, nach `zweitblick` (Befunde 6, hoch 0) nachgeschärft:** Weg D trägt, Datenschutzrahmen solide; ChatGPT-Codex und
`claude`-Prozesse werden nie gelesen. Geändert: getrennte Laufzahl `runCount` und Warten vor Läufen im Signal (§3), Parser nur über den
Umgebungsteil (§6), PID-Wiederverwendung über den obersten Vorfahren (§2), begrenztes Wiederholen und Leeren in `stop()` (§5), Wurzeln
ohne Projekt (§2), Stand M-Ü1 (§4), O1–O3 entschieden (§10). Karten: `codex-unter-claude-karten.md`.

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
ChatGPT-App bzw. `agy`, **mit oder ohne Projekt**) das gelesene Paar `ClaudeLaunch(pid: pid_t?, sessionID: String?)`, und
`requireSessionMatch: Bool = false`. Vorgabe `[:]` → Verhalten exakt wie heute.

**Begriffe.** *Oberster Vorfahre* `top(r)` einer Lauf-Wurzel `r`: von `r` die ppid-Kette über die Prozessliste hinauf, solange der Elternteil
in der Liste steht und seine PID > 1 ist (Schleifenschutz über besuchte PIDs); der letzte erreichte Prozess (`r` selbst, wenn schon ihr
Elternteil fehlt oder launchd ist). Beim Solo-Lauf ist das `_arbeit` (ppid 1), nicht die Codex-Wurzel. *Vorfahre*: Der Chat liegt auf dieser
Kette (direkter `codex exec` aus der Bash eines Chats, Subagent-Läufe).

**[E3] Eltern-Chat finden** (in dieser Reihenfolge, erster Treffer gilt):
1. `launch.pid` ist die PID einer **Claude-Wurzel** `c` dieses Laufs (`tool == .claude`) **und** (`c` ist Vorfahre von `r` **oder**
   Start von `c` ≤ Start von `top(r)`) **und**, nur wenn `requireSessionMatch` und `launch.sessionID != nil`: `c` hat eine gültige
   Sitzungsdatei (`sessions[pid]`, `matches(start)`) mit `sessionId == launch.sessionID`.
   Warum `top(r)` statt `r`: Der Starter `_arbeit` startet auch **nach** dem Ende des Chats neue Codex-Prozesse (Folgeläufe). Bekäme ein neuer
   Chat die alte PID, wäre er älter als der neue Codex-Prozess, aber jünger als `_arbeit` – der Vergleich mit `top(r)` lehnt ihn ab.
2. Sonst, wenn `launch.sessionID` gesetzt ist: **genau eine** Claude-Wurzel, deren gültige Sitzungsdatei dieselbe `sessionId` trägt und die
   Vorfahre von `r` ist oder vor `top(r)` startete. Zwei Treffer → keine Zuordnung. (Rückweg, falls ein Claude-Build `CLAUDE_PID` nicht
   setzt, [G2].)
3. Sonst: kein Eltern-Chat.

`requireSessionMatch` ist **aus**, bis K5 am Gerät zeigt, dass die `sessionId` eines Prozesses stabil bleibt ([G1]); dann schaltet K5b sie
im Sampler ein (zusätzlicher Schutz gegen PID-Wiederverwendung). Ist sie nicht stabil, bleibt sie aus: ein `/clear` darf den Lauf nicht vom
Chat lösen.

**[E4] Gruppen.** Läufe **mit** Eltern-Chat gruppieren je `(Werkzeug, Eltern-Chat-id)`, egal in welchem Ordner sie arbeiten (Worktree-Fall)
und **unabhängig davon, ob ihr Ordner ein Projekt ergibt**. id: `"<tool>-run:@<eltern-id>"`, z. B. `codex-run:@claude:32084:<start>` – das
Präfix `codex-run:`/`agy-run:` bleibt, damit `AgentsCounting.isChat` sie weiter nie als Chat zählt. Neues Feld
`AgentChat.parentID: String? = nil` = Eltern-Chat-id. `project` = Projekt der kleinsten Lauf-PID mit Projekt, sonst `nil`; `title` =
Projektname, sonst „Codex“ bzw. „Antigravity“. Läufe **ohne** Eltern-Chat: unverändert `RunGroupKey(tool, path)`, id `codex-run:<pfad>`,
`parentID == nil`; Wurzeln ohne Projekt und ohne Eltern-Chat unverändert `<tool>:<pid>:<start>`.

## 3. Falten: Läufe werden Agentenzeilen des Chats

**[E5] Wo.** Eine reine Funktion `RunNesting.nest(_ report: AgentReport) -> AgentReport`, aufgerufen in `AgentSampler.measure` **als letzter
Schritt** – nach `countAgents`, `annotate` und `attachLoad` (die sonst `runningAgents`/`subagents` des Eltern-Chats überschreiben würden),
in **jedem** Lauf (Blase zu, Dashboard offen, Board, Fernanfrage, `runForQuit`). Der Last-Block (`AgentLoad`) wird vorher gerechnet und
bleibt dadurch unverändert (Codex-CPU zählt weiter nicht als „Claude“).

**[E6] Was** – für jede Zeile `r` mit `parentID == p`, deren Eltern-Chat `p` in `report.chats` steht:
- Eltern-Chat: **`runCount += r.runningAgents`** (neues Feld `AgentChat.runCount = 0`, getrennt von `runningAgents`, das nur Claude-
  Subagenten zählt); `subagents = eigene + Codex-Läufe + agy-Läufe` (Claude-Agenten zuerst in ihrer Ordnung, dann die Agenten der
  `codex-run:@p`-Zeile, dann der `agy-run:@p`-Zeile, je in ihrer Ordnung aus `classify`: Start, dann PID); `footprint += r.footprint`;
  `cpuPercent += r.cpuPercent`; `childCPUPercent += r.cpuPercent`; `memberPIDs` = sortierte Vereinigung (keine PID doppelt).
- `activity`, `status`, `model`, `role`, `title`, `id`, `runningAgents` des Eltern-Chats bleiben.
- Wer „Agenten eines Chats“ meint, liest `workingAgents = runningAgents + runCount` (neu, berechnet): Beschriftung „n agents working“,
  Pfeil, `pruneExpanded`, `keepExpanded`, Kopfzeile `agents`, `AgentReport.subagentCount`, `QueryState.agents.subagents`. Nur
  `AgentsLayout.signal` unterscheidet: Claude-Subagenten (`runningAgents > 0`) stehen wie heute **vor** Warten/Fragen, Läufe
  (`runCount > 0`) **danach** – ein Chat, der auf den Nutzer wartet, bleibt „waiting“, auch wenn sein Codex-Lauf arbeitet.
- Die Zeile `r` entfällt aus `report.chats`. Danach `chats` neu sortieren wie `classify` (Footprint absteigend, dann id).
- Fehlt der Eltern-Chat (sollte nicht vorkommen, beide stammen aus demselben `classify`): `r` bleibt als eigene Zeile, `parentID` bleibt
  gesetzt, nichts geht verloren.

**[E7] Agentenzeile eines Laufs** bleibt wie in M-X1: `type` = „codex exec“ bzw. „agy“, `description` = „since HH:mm“, `id` = `"<pid>:<start>"`;
Zeile 2 „Working“. Mit K4 (§8) zusätzlich Modell · Stufe aus den Startargumenten, z. B. „gpt-6.1-sol · medium · Working“ (§2a
„Welches Modell, welche Stufe?“). Keine neue Gestaltung: dieselbe Agentenzeile wie für Claude-Subagenten.

**Folgen der Faltung (geprüft gegen den Code):**

| Bereich | Verhalten |
|---|---|
| Zählung K1 (`AgentsCounting.header`) | **unverändert**: Läufe waren nie Chats; ihre Zahl steht jetzt als `runCount` im Eltern-Chat, `agents` summiert `workingAgents`. Claude-Chat zählt als „arbeitend“ weiter nur bei `status == .busy`. „waiting for you“ bleibt, weil das Signal Warten vor Läufe stellt. Test: Kopfzeile (`AgentsCount` und `AgentsHeadValues` aus M-Ü1 K10) vor und nach `nest` gleich – für einen arbeitenden **und** einen wartenden Eltern-Chat. |
| `AgentReport.footprint`, `cpuPercent`, `subagentCount` (AI-Item, Menüleiste) | gleich vor und nach `nest` (Summen wandern nur; `subagentCount` summiert `workingAgents`). |
| Gruppe/Signal (`AgentsLayout.signal`) | Reihenfolge: left running → working (`busy`, Claude-Subagenten, Codex/agy mit Tätigkeit) → **waiting** (`waitingForUser`/`asking`) → working (`runCount > 0`) → idle. Ein wartender Claude-Chat mit laufendem Codex bleibt „waiting“; ein ruhender Chat mit laufendem Codex steht bei „working“. K9 „for n min“ beginnt beim Gruppenwechsel. |
| Aufklappen (`expanded`, K8 „immer aufgeklappt“) | Schlüssel bleibt die Eltern-Chat-id. `keepExpanded` klappt arbeitende Chats mit `workingAgents > 0` auf (seit 2026-11-17 nicht mehr wartende) → Läufe sofort sichtbar. Alte ids `codex-run:<pfad>` fallen über `pruneExpanded` weg (einmaliges Springen, kein Datenverlust). |
| Reserve/Höhe | Je Lauf wird aus „Laufzeile + Agentenzeile“ (2 Plätze) eine Agentenzeile (1 Platz). Die Liste schrumpft; im Board nach K7 erst nach 60 s oder Nutzeraktion. `maxAgentRows` (8) gilt für Claude-Agenten und Läufe zusammen, Rest „more“. |
| Quit „left running“ | unverändert: Läufe sind nie `.leftRunning`; `LeftRunningQuit` findet ihre PIDs weiter in `memberPIDs` eines Chats und lässt sie unberührt. Der Claude-Chat hat keinen Quit. |
| Reiter All / This Mac | lokal gefaltet. `toolCounts` zählt gefaltete Läufe nicht mehr als Codex-Zeile (folgt den Zeilen). |
| Reiter Alias, Fernzeilen | Die Faltung geschieht beim **Erzeuger**: Der Fern-Mac faltet selbst, `QueryState.agents` sendet den Eltern-Chat mit größerem `subagents` (= `workingAgents`), `ram`, `cpuPct`, `procs` und keine Laufzeile. Keine neuen Felder, nur Zahlen (E21). Ein Fern-Mac mit älterem Headroom sendet weiter getrennte Laufzeilen – erst nach dessen Update gefaltet. |
| Fernläufe (Mac-Chat startet Codex per `fernlauf.py` auf mbp) | **nicht** gefaltet: ssh reicht `CLAUDE_PID` nicht weiter, und über die Leitung gehen keine Kennungen (E21). Sie bleiben auf dem mbp-Reiter eine Laufzeile. Zuordnung über das Verteiler-Laufbuch gehört zu M-Ü3 ([O3]). |
| Neuzeichnen (K10) | Faltung ist deterministisch, Agentenzeilen ohne Zeitstempel außer dem festen „since HH:mm“ → kein Flackern, keine zusätzlichen `publish`. |
| Eltern-Chat endet, Lauf läuft weiter | Regel 1 findet keinen Chat mehr → der Lauf wird wieder eigene Zeile `codex-run:<pfad>` (sichtbar, nicht versteckt). Startet `_arbeit` danach Folgeläufe und bekommt ein neuer Chat die alte PID, lehnt der Vergleich mit `top(r)` ihn ab (§2). |
| Wurzel ohne Projekt (cwd fehlt oder nicht auflösbar) | mit Eltern-Chat gefaltet wie jede andere; ohne Eltern-Chat unverändert eigene Zeile `<tool>:<pid>:<start>`. |

## 4. Zusammenspiel mit M-Ü1 und Reihenfolge

**[E8] Bau nach dem Commit von M-Ü1 K10, vor K11.** Stand 2026-11-16: M-Ü1 K1–K9 sind committet (zuletzt `ed3b224`), K10 ist in Arbeit
(`AgentsHeadValues` und `AgentsFeed` in `Sources/Headroom/AgentsFeed.swift`, Änderungen in `MonitorModel.swift`, `AgentsView.swift`).
Die Karten hier ändern `AgentClassifier.swift`, `AgentSampler.swift`, `ProcessCore` und neue Dateien, dazu in K3a je wenige Zeilen in
`AgentsLayout.swift`, `AgentsCount.swift`, `AgentsView.swift` (nur `chevron`) und `QueryState.swift` – darum **erst nach dem Commit von K10**,
nicht `MonitorModel.swift`. Ein gemeinsames `.build` – nacheinander, nicht parallel zu einem anderen Bau. Vor K11 (1 h angeheftet messen),
damit die Messung den Endstand mit dem neuen `sysctl` abdeckt. Der Kopfzeilen-Test (K3b) schließt an `AgentsHeadValues` an. K8 (immer
aufgeklappt) ist Voraussetzung für die gewünschte Sicht „ohne Klick sichtbar“, aber nicht für den Bau.

## 5. Leichtgewicht

- **Ein neuer Lesezugriff, mit Beleg:** `sysctl(KERN_PROCARGS2)` je **neuer** Codex-/agy-Wurzel-Identität (pid + Start), einmal im Leben des
  Prozesses; Ergebnis (auch „nichts gefunden“) im Sampler je `ProcessIdentity` gecacht und mit den anderen Caches über `alive` aufgeräumt.
  Der Startblock ändert sich nach `exec` nicht, ein zweiter Lesevorgang wäre wertlos. Mengen: 73 Läufe am 16.11. → im Mittel ≈ 3/h, Spitze
  8 in 25 min. Je Lesevorgang ≈ 4–10 KB Nutzdaten.
- **Fehlschlag** (`sysctl`-Fehler oder Strukturfehler, `read` liefert `nil`): begrenzt wiederholen wie `cwdMissing`/`cwdRetryRuns` –
  nach einem Fehlschlag `cwdRetryRuns` (4) Läufe warten, dann neu lesen, **höchstens 3 Versuche** je Identität (`launchMaxAttempts`);
  danach bleibt der Lauf ohne Zuordnung, bis der Prozess endet. „Gelesen, keine Variable“ ist kein Fehlschlag und wird nie wiederholt.
- `AgentSampler.stop()` leert Cache und Fehlschlag-Zähler mit den anderen Caches.
- **Puffer:** Größe `kern.argmax` (einmal gelesen, statisch), je Lesevorgang angelegt und sofort freigegeben; kein Feld hält ihn. Dauerhaft
  bleiben nur ≤ 1 `pid_t` + ≤ 64 Zeichen Sitzungs-ID je lebendem Lauf (Bytes).
- **Kein neuer Timer**, kein neuer Dateizugriff, keine neue Prozess-Abfrage für Nicht-Läufe. Läuft in jeder Takt-Stufe (auch Blase zu),
  weil Zählung und Fernbericht die gefaltete Form brauchen – die Kosten sind je Lauf einmalig, nicht je Takt.
- **Zähler für den Beleg:** `AgentSampler.launchReads` (wie `subagentAccesses`); Tests: zwei Takte mit denselben zwei Läufen → genau
  2 Lesevorgänge; gemischter Bestand (Claude, ChatGPT-Codex samt Kind, Codex-CLI, agy, node) → nur Codex-CLI und agy gelesen;
  dauernder Fehlschlag → über 20 Läufe genau 3 Lesevorgänge. Budget M-Ü1 (≤ 1 % CPU, ≤ 30 MB; angeheftet ≤ 1,5 %, ≤ 40 MB) wird in K11 mit gemessen.

## 6. Sicherheit und Datenschutz

**[E9] Der Startblock ist Angreifer- und Geheimnisstoff.** Regeln für `LaunchEnvironment`:
- Parsen **im Puffer**, ohne `String` für fremde Variablen zu bauen. Übernommen werden nur zwei Werte: `CLAUDE_PID` (nur Ziffern, 1–7
  Stellen, erste Ziffer ≠ 0, > 1, passt in `pid_t`) und `CLAUDE_CODE_SESSION_ID` (Muster `[A-Za-z0-9-]{1,64}`, nur ASCII-Bytes, daraus
  gültiges UTF-8). Name exakt (`CLAUDE_PIDX=` gilt nicht), erster Treffer zählt (auch wenn sein Wert ungültig ist). Alles andere – Token,
  Mail, Konto-UUIDs, `SSH_AUTH_SOCK`, Pfade in den Argumenten – wird nie kopiert, nie geloggt, nie gecacht, nie in einen Bericht gelegt.
- **Nur der Umgebungsteil:** `argc` lesen, Programmpfad und die Füll-NULs überspringen, genau `argc` Argumente überspringen (nie nach
  Variablen durchsuchen), dann Umgebungseinträge bis zur **leeren** Zeichenkette lesen; den Apple-Teil dahinter nie prüfen. Ein
  `CLAUDE_PID=` in den Argumenten oder im Apple-Teil zählt nicht. (Nur K4 liest Argumente, und nur `-m` bzw. `-c` als **exakte
  Einzelargumente** samt dem nächsten Argument, mit Muster geprüft.)
- **Strikt:** Puffer 4 … 4 194 304 Byte, `argc` (Int32) 0 … 4096, höchstens 8 192 Umgebungseinträge, jede Zeichenkette endet innerhalb
  des Puffers mit NUL, sonst Ergebnis `nil`. Jeder Fehler → `nil` (keine Zuordnung), nie ein Absturz, kein `fatalError`, kein `!` auf
  Pufferdaten. Fehler des `sysctl` (fremder Nutzer, Prozess weg, `ENOMEM`) → `nil`; Wiederholen nur nach §5 (höchstens 3 Versuche).
- Der Puffer wird vor der Freigabe mit Nullen überschrieben (`memset_s`). Keine Werte loggen (`print`, `NSLog`, `os_log`, `Logger`), auch
  nicht im Fehlerfall.
- **Testdaten** sind erfundene Werte, nie aus `ps -E` kopiert. Der echte Test startet `/bin/sleep` mit **ausdrücklich gesetzter, erfundener
  Mini-Umgebung** (erbt nie die echte Umgebung des Testlaufs). Testmeldungen geben keinen Puffer und keinen String aus dem Block aus.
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

## 8. Schnitt in Karten (ausführlich in `codex-unter-claude-karten.md`)

Vertrag (Namen, für alle Karten gleich; vollständig in der Kartendatei):
`public struct ClaudeLaunch: Equatable, Sendable { public let pid: pid_t?; public let sessionID: String? }` (K4 ergänzt `model`, `effort`),
`public enum LaunchEnvironment { static func parse(_ bytes: UnsafeRawBufferPointer) -> ClaudeLaunch?; static func read(pid: pid_t) -> ClaudeLaunch? }`
(ProcessCore; `nil` = Fehlschlag, `ClaudeLaunch(pid: nil, sessionID: nil)` = gelesen, nichts gefunden), `AgentChat.parentID: String? = nil`,
`AgentChat.runCount = 0`, `AgentChat.workingAgents` (berechnet), `AgentClassifier.launchCandidates(in:) -> Set<pid_t>`,
`classify(…, launches: [pid_t: ClaudeLaunch] = [:], requireSessionMatch: Bool = false)`, `enum RunNesting { static func nest(_ report: AgentReport) -> AgentReport }`,
`AgentSampler.init(…, launchEnvironment: @escaping (pid_t) -> ClaudeLaunch? = { LaunchEnvironment.read(pid: $0) })`,
`AgentSampler.launchReads`, `AgentSampler.launchMaxAttempts = 3`.

| Karte | Inhalt | Folge |
|---|---|---|
| **K1 – Startumgebung lesen** (Risiko-Muster) | Parser nur über den Umgebungsteil + `sysctl`-Hülle, nur zwei Werte; Tests zuerst | zuerst |
| **K2 – Eltern-Chat im Klassifizierer** | Regel §2 mit `top(r)`, Gruppen [E4] auch ohne Projekt, `parentID`, `runCount`, `workingAgents`, `launchCandidates` | nach K1 |
| **K3a – Laufzahl in Signal, Zählung, Anzeige** | `signal` (Warten vor Läufen), `detail`, `pruneExpanded`, `keepExpanded`, Kopfzeile, Pfeil, `QueryState` auf `workingAgents` | nach K2 |
| **K3b – Falten und Sampler verdrahten** | `RunNesting.nest`, Lesen mit Cache, Wiederholgrenze, Zähler, `stop()`, Aufruf am Ende von `measure`; Snapshot | nach K3a |
| **K4 – Modell und Stufe je Lauf** (§2a) | `-m`/`-c model_reasoning_effort=` als exakte Einzelargumente → `SubagentInfo.model` | nach K3b; verzichtbar |
| **K5 – Gerätetest und Messung** | Faltung am Gerät mit Attrappen-Läufen und echtem Solo-Lauf, [G1]–[G3], 10 min Kosten → `messung-mx2.md` | nach K4, vor M-Ü1 K11 |
| **K5b – Sitzungs-ID verlangen** (nur wenn K5 „[G1] stabil“ meldet) | `requireSessionMatch: true` im Sampler | nach K5, bedingt |

Alles nacheinander (gleiche Dateien bzw. ein `.build`). Ausführer und Lesepakete stehen in der Kartendatei.

## 9. Risiken

| Risiko | Wirkung | Gegenmittel |
|---|---|---|
| Geheimnisse aus dem Startblock landen im Speicher, Log oder Bericht | Datenschutz | §6: nur zwei Werte, Parser im Puffer, Tests mit Token-Attrappe; `zweitblick` auf K1 |
| Claude Code ändert oder entfernt `CLAUDE_PID` | keine Zuordnung mehr → Läufe wieder als eigene Zeilen (heutiger Stand, kein Fehler) | Sitzungs-ID-Rückweg (§2 Regel 2); K5 prüft je Claude-Version |
| Solo-Starter bereinigt künftig die Umgebung | wie oben | [V1] als Vertrag dort |
| PID-Wiederverwendung (auch Folgeläufe von `_arbeit` nach Chat-Ende) | falscher Eltern-Chat | Chat-Start ≤ Start von `top(r)` oder Chat ist Vorfahre (Regel 1); Sitzungs-ID-Rückweg nur bei eindeutigem Treffer; nach K5 [G1] zusätzlich Sitzungs-ID verlangen (K5b) |
| Eltern-Chat RAM springt um den Codex-Anteil | Nutzer sieht größere Zahl am Claude-Chat | gewollt: Summe der sichtbaren Zeilen = Kopfwert; Last-Block bleibt getrennt |
| Fern-Mac mit alter Version | gemischte Anzeige (lokal gefaltet, fern nicht) | Update auf mbp nach Abnahme von M-X2 (nicht Teil von K5) |
| Gleichzeitiger Bau mit M-Ü1 | `.build`-Konflikt | [E8]: nach K10 |

## 10. Offen

**Entschieden (Hauptchat 2026-11-16, Defaults übernommen):**
- **[O1]** Codex/agy, das der Nutzer **selbst** (Terminal) im selben Ordner wie ein Claude-Chat startet, bleibt **eigene Zeile** – es ist kein
  Agent dieses Chats, und Heuristik A ordnet bei mehreren Chats im Ordner blind zu.
- **[O2]** [V1] und [V2] gehen **nur auf Wunsch des Nutzers** an den Solo-Chat; der Wortlaut steht in §7 bereit. [V2] ist dringlich:
  Codex-Läufe erben heute Token, Socket, Mail- und Konto-Kennungen des Claude-Chats.
- **[O3]** Fernläufe (Mac-Chat startet Codex auf mbp) bleiben **getrennt** auf dem mbp-Reiter; die Zuordnung kommt mit M-Ü3 (Verteiler-
  Laufbuch) – über ssh darf keine Kennung laufen (E21).

**Mit Default entschieden (umlenkbar):** Weg D ohne A-Rückfall [E1]; Lauf mit beendetem Eltern-Chat wird wieder eigene Zeile; Eltern-Chat
zeigt RAM/CPU inklusive seiner Läufe, Last-Block nicht; Claude-Agenten vor Läufen in der Agentenliste; Läufe zählen nicht in `toolCounts`
als Codex-Zeile; wartender Chat mit Lauf bleibt „waiting“; Bau nach M-Ü1 K10, vor K11 [E8]; K4 (Modell/Stufe) als eigene, verzichtbare Karte.

**Nur am Gerät zu klären (K5):**
- **[G1]** Bleibt die `sessionId` in `~/.claude/sessions/<pid>.json` eines lebenden Prozesses stabil (auch über `/clear`/Fortsetzen) und gleich
  der `CLAUDE_CODE_SESSION_ID` seiner Läufe? Stabil → K5b schaltet `requireSessionMatch` ein; sonst bleibt es aus.
- **[G2]** Setzt Claude Code im Terminal (nicht Desktop-App) `CLAUDE_PID` ebenso? Heute nur an Desktop-Chats (`CLAUDE_CODE_ENTRYPOINT`
  = `claude-desktop`) gesehen.
- **[G3]** Trägt ein aus einem Claude-Chat gestartetes `agy` die Variablen (heute lief nur ein Terminal-`agy` ohne sie)?
- **[G4]** Footprint/CPU über 1 h angeheftet mit Läufen (gemeinsam mit M-Ü1 K11).
