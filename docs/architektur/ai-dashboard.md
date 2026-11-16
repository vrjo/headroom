# Plan: AI-Dashboard – M-A1 bis M-L2

Stand 2026-11-15. Quelle der Anforderungen: `docs/CONCEPT-AI-DASHBOARD.md` (geht vor),
`docs/CONCEPT-HEADROOM-NETZ.md` §2, §5 (Transport, Pflichttests), `docs/CONCEPT-AGENT-LITE.md` §3
(Zuordnungsregeln). Dieser Plan legt nur fest, **wie** gebaut wird: Schnitt, Reihenfolge, Grenzen.
Er wiederholt das Konzept nicht; Abschnittsnummern verweisen darauf (DASH §x, NETZ §x, LITE §x).

Erledigt: M1, M-F1, M-P1 (`Share` in `Bands.swift:88`), M-T1 (Commit 45a94d7), M-A1a (Commit e7eecb2; Karten `ai-dashboard-ma1a-karten.md`, Fix `ai-dashboard-ma1a-fix.md`).

## 1. Ziel und Nicht-Ziele

**Ziel:** Ein Klick auf „AI“ in der Menüleiste zeigt Auslastung und Chats dieses Macs (nach M-A1)
und von `mbp` (nach M-N1), dazu das nächste Routing-Ziel (M-R1). Headroom wird dabei leichter (M-L2).

**Nicht-Ziele:**
- `ProcessScanner` auf `ProcessCore` umstellen (zwei Messwege bleiben vorerst; siehe E3).
- GPU je Chat, Verlauf je Chat, Fern-Blase mit Diagramm, Lite-Modus (DASH §9).
- Chats beenden, Fernaktionen jeder Art.
- Windows-PC (M-W1, später).
- Änderungen im Setup-Projekt (`verteiler.py` wird nur gelesen und aufgerufen).
- Release/Tag 1.3.0 (eigener Schritt außerhalb dieses Plans).

## 2. Entscheidungen

| # | Entscheidung | Verworfen | Grund |
|---|---|---|---|
| E1 | M-A1 in **zwei** Meilensteine: **M-A1a** Messung (Klassifizierer + Sampler, ohne UI), **M-A1b** Oberfläche (AI-Item, Dashboard, Abbau `HeadroomAgents`) | ein Block M-A1 | > 3 Punkte; Messung ist reine Logik mit festen Tests, Oberfläche braucht Snapshot-Abnahme – getrennt billiger und klarer |
| E2 | Klassifizierer als **reine Funktion** über `[ProcessSnapshot]` + eingelesene Sitzungsdateien → `[AgentChat]`, Dateizugriff über einen injizierten Leser (Verzeichnis-URL) | Klassifizierer liest selbst `~/.claude/sessions` | Fixture-Tests ohne echtes Home; gleiche Funktion später für den Fernrechner-Takt |
| E3 | Headroom hängt an `ProcessCore`; `AgentSampler` nutzt `ProcessTable`. `ProcessScanner` bleibt unangetastet | Headroom ganz auf `ProcessCore` umstellen | Beenden-Sicherung und Regeln PROJECT-STATE §3 hängen am Scanner; Umbau ohne Nutzen für das Dashboard. Ob die doppelte Messung zu teuer ist, belegt M-L1 |
| E4 | Namensgleichheit `ProcessIdentity` (Headroom und ProcessCore): in Headroom-Dateien, die ProcessCore importieren, **voll qualifiziert** `ProcessCore.ProcessIdentity`; keine Umbenennung | Headroom-Typ umbenennen | Umbenennen berührt Beenden-Pfad (`ProcessScanner.swift:12–43`, Notifier, MonitorModel) ohne Not |
| E5 | busy/idle aus Feld `status` der Sitzungsdatei; Identität Sitzung ↔ Prozess über `pid` **und** `procStart`. `procStart` ist Text wie `"Sun Nov 15 16:03:46 2026"` in **UTC**, sekundengenau: lesen mit `DateFormatter` `en_US_POSIX`, Format `EEE MMM d HH:mm:ss yyyy`, Zeitzone UTC; Vergleich mit `startedAtMicroseconds / 1_000_000` auf die Sekunde (± 1 s). `startedAt` (ms) **nicht** verwenden (liegt ~1 s später) | nur `pid`; Vergleich in Ortszeit | PIDs werden wiederverwendet; geprüft an 30 echten Dateien gegen `ps -o lstart` |
| E6 | Zahl am AI-Item = busy-Chats (nur mit `status`, also Claude Code); Codex/agy zählen nicht | Codex/agy mit CPU-Schwelle als busy schätzen | Schätzung flackert; Konzept LITE: „Codex/agy ohne Status: kein Punkt“ |
| E7 | Compute je Chat = `Share.percent(cpuPercent: Summe, cores: hw.ncpu)` | Rohwert wie `top` (LITE §3: 100 % = ein Kern) | DASH §3 geht vor: 100 % = ganzer Rechner |
| E8 | Quit an „left running“-Zeilen in M-A1b als **eigene Karte** mit Risiko-Muster, über den bestehenden Pfad (`ProcessScanner.terminate(_:style:)`, `ProcessIdentity.isCurrent`). Ein **Adapter** baut aus `ProcessCore.ProcessSnapshot` ein `ProcessEntry` (Startzeit-Mikrosekunden 1:1, `killable` = eigene UID); das ist keine Änderung am Beenden-Pfad. Beendet wird **nur die Waisen-PID**, keine Kinder. Unmittelbar vor dem Signal neu klassifizieren: ist die PID Wurzel oder Mitglied eines Chats → nicht beenden. Bestätigung wie in der Programmliste | eigener Kill-Weg im AgentSampler; Quit auf später | Beenden falscher Prozesse = Datenverlust-Muster; bestehender Pfad ist geprüft |
| E9 | `AgentsView` in SwiftUI in eigener Datei, Hosting-View beim Schließen freigeben | AppKit-Ansicht wie M1 | M1 maß nur ~1,1 MB Mehrkosten für SwiftUI (LITE §10); Blase ist schon SwiftUI |
| E10 | M-C1, M-N1, M-R1 bekommen je **eigenen** Kartenplan auf Opus hoch, erst wenn der Vormeilenstein abgenommen ist | alle Karten jetzt | Karten müssen am dann aktuellen Code stehen; Sicherheitsmeilensteine brauchen den Plan „Geld/Sicherheit“ |
| E11 | M-L1 bleibt **nach** M-A1b und **vor** M-C1 | Messung zuletzt | misst den Stand mit Agentenmessung; Ergebnis kann die Socket-Taktung (M-C1) beeinflussen |

## 3. Invarianten und Verträge

- Regeln `docs/PROJECT-STATE.md` §3 gelten unverändert (1024er-Einheiten, `KERN_PROC_ALL`, `top -l 2`,
  kein Hover-Wachsen, kein Springen).
- **Prozent:** jede neue Prozentanzeige geht durch `Share.percent`; Anzeige 0–100, „<1 %“ unter 0,5.
- **Kein Springen (DASH §2.3):** Höhe einmal beim Öffnen, danach nur wachsen; Reihenfolge eingefroren,
  solange der Zeiger in der Liste ist; `monospacedDigit`.
- **Takt (DASH §5):** AI-Item aus → keine Agentenmessung; Dashboard zu → 15 s (Toleranz 5 s);
  offen → 3 s. Beim Schließen Agentenliste und Hosting-View freigeben; es bleiben busy-Zahl, Summen je
  Rechner und die `ProcessTable`-Instanz (CPU-Vorlauf).
- **Sitzungsdateien:** nur `<pid>.json` (nie `.key`), höchstens 64 KB je Datei, höchstens 200 Dateien
  je Lauf; `cwd` aus der Datei nur als Text, Git-Wurzel nur aus dem `cwd` echter Prozesse.
- **Texte aus fremden Quellen** (Sitzungstitel, später Fernantwort): auf 60 Zeichen gekürzt,
  Steuerzeichen entfernt, nie roh angezeigt.
- **Externe Prozesse** (`ssh`, `python3`, `headroom-query`): nur `Process` mit festen Argumenten,
  keine Shell, Zeitlimit 5 s, Ausgabe begrenzt (Fern 2 MB, Routing 64 KB), kein Stau (höchstens ein
  laufender Aufruf je Ziel).
- **Nie löschen** ohne ausdrückliches Ja: `timeline.json`, Nutzerdaten unter Application Support.
- JSON-Felder werden nie umgedeutet (`cpuPct` bleibt roh; Umrechnung mit `cores` bei der Anzeige).
- App-Texte Englisch, Kommentare Deutsch.

## 4. Meilensteine

Reihenfolge: **M-A1a → M-A1b → M-A1c (Spalten, Karte `ai-dashboard-ma1c-karte.md`) → M-A1d (alle Chats, Rolle/Tätigkeit) → M-L1 → M-A1e (Status, Agenten aufklappbar, Modell/Stufe, Last-Block) → M-C1 → M-N1 → M-R1 → M-L2**.
Streng nacheinander, wie im Konzept (M-R1 braucht Settings → Remote aus M-N1; M-N1 baut `AgentsView` um).

### M-A1a – Agenten messen (ohne Oberfläche) · Risiko: gering
- **Ziel:** `AgentClassifier` (LITE §3 Regeln 1–5, Projekt aus cwd) und `AgentSampler` (Takt, Cache
  der Sitzungsdateien nach mtime) in Headroom; `Package.swift`: Headroom → `ProcessCore`.
- **Abnahme:** Fixture-Tests grün (Claude-Wurzel mit Kindern, Sitzungsdatei fehlt/kaputt, PID
  wiederverwendet mit anderem `procStart` (Fixtures aus **echten** Dateien samt `ps -o lstart`), Claude Code
  unter `~/Library/Application Support/Claude/claude-code/<ver>/<hash>/claude.app/…/claude` mit Eltern unter
  `Claude.app` (Chat-Mitglieder fallen aus der App-Grundlast heraus, nie doppelt gezählt), Codex-app-server mit zwei cwd, Waise mit ppid 1 in bekanntem
  Projekt, App-Grundlast, Rest ignoriert); `swift test` grün; **einmal am Gerät** Summe je Chat gegen
  `footprint <pids>` (unabhängig, nicht über `ProcessTree.total`) < 5 % Abweichung, Zahlen im Bericht.
- **Kartenhinweise:**
  - Schnitt: K1 Tests + Fixtures (rot) · K2 Klassifizierer · K3 Sampler + Takt-Zustand im Modell
    (noch ohne Anzeige) · K4 Package-Abhängigkeit (kann in K2 aufgehen).
  - Harte Stellen: E4 Namensgleichheit; erster Lauf liefert CPU 0 (`ProcessSnapshot.cpuPercent`) –
    Zustand „noch nicht gemessen“ wie F4 aus M-F1 statt 0 %; cwd nur für Kandidaten lesen
    (`scan(includeCwd:cwdFilter:)`), sonst teuer.
  - Tests zuerst: Klassifizierer-Fixtures als JSON in `Tests/HeadroomTests/Fixtures/`.
  - Die `ProcessTable`-Instanz lebt, solange das AI-Item an ist (CPU-Delta braucht den Vorlauf);
    beim Schließen nur Liste und Hosting-View freigeben.
  - Frei: Typnamen, interne Struktur des Caches. Fest: Regelreihenfolge LITE §3, E2, E5, E7.
  - Zurück zum Nutzer: wenn Sitzungsdateien kein verlässliches `status` liefern oder Codex-Wurzeln
    nicht eindeutig erkennbar sind.

### M-A1b – AI-Item und Dashboard „This Mac“ · Risiko: mittel, Quit-Karte **hoch** (Datenverlust-Muster)
- **Ziel:** `Metric.agents`, AI-Item `Headroom.ai` (DASH §2.1), `AgentsView` mit Abschnitt „This Mac“,
  Sortierumschalter (gespeichert), Zustände DASH §2.4 lokal, Satz in `ExplanationView`, Einstellung
  „Show AI item“; Ziel `HeadroomAgents` aus `Package.swift`, `build.sh` (Z. 83–115), Ordner entfernen.
- **Abnahme:** Snapshot der Ansicht (leer, 3 Chats, 12 Chats mit „+ n more“, Sortierung Compute);
  30 s offen ohne Höhen- oder Reihenfolgesprung (Snapshot-Folge oder Zustandstest); Build ohne
  `HeadroomAgents`; Nutzer sieht AI-Item in der echten Menüleiste.
- **Kartenhinweise:**
  - Schnitt: K1 Metric + AI-Item + Klickweg (`MenuBarController.swift:563–612`) + `updateAgentCadence()` in
    `MonitorModel.start()` (in M-A1a bewusst weggelassen) · K2 `AgentsView` +
    Snapshots · K3 Settings/Explanation · K4 Abbau `HeadroomAgents` · **K5 Quit „left running“**
    (allein, Risiko-Muster: Test zuerst, `zweitblick`).
  - Harte Stellen: Höhe nur wachsen (`watchContentSize` in `TransientPanel.swift:200`, `screenListCeiling`
    `MonitorModel.swift:1121`); `frozenOrder` ist `@State` in `NebulaView.swift:1198` – in `AgentsView`
    nachbauen, nicht wiederverwenden;
    feste Breite des AI-Items für zwei Ziffern; Fernrechner-Abschnitt schon als leerer Platzhalter
    vorsehen? **Nein** – erst M-N1, aber die Ansicht nimmt eine Liste von Rechnern entgegen.
  - Pfade (`AgentProject.path`, Tooltip, Reveal) nur über `AgentText.clean` anzeigen (Review M-A1a, Befund 6).
  - Tests zuerst: Snapshot-Fälle; K5: Beenden verweigert bei geänderter Startzeit, bei fremder UID,
    bei Agentenwurzel oder Chat-Mitglied (Neuklassifizierung beim Klick); Kinder der Waise bleiben.
  - Frei: Abstände innerhalb DASH §2.2-Höhen. Fest: Spaltenbreiten, max. 8 Zeilen, Sortierung, kein Icon.
  - Zurück zum Nutzer: Optik weicht sichtbar von DASH §2.2 ab, oder das Item stört die Ordnung der
    Menüleiste.

### M-A1d – Alle Chats, zweite Zeile „Rolle · Tätigkeit“ · Risiko: mittel, Leser-Karte **hoch (Sicherheit: fremde Pfade, private Transkripte)**
Nutzerwunsch 2026-11-16. Fakten: Recherche vom 2026-11-16 (Feldnamen an 30 Sitzungsdateien und 2000
`meta.json` geprüft). Ersetzt DASH §2.2 „höchstens 8 Zeilen“ und „+ n more“.

- **Ziel:**
  1. **Alle Chats** als Zeilen, kein „+ n more“. Höhe weiter nur wachsen; ab `screenListCeiling`
     scrollt die Chat-Liste (Kopf, Rechner-Kopf, Apps-Zeile bleiben stehen).
  2. **Zweite Zeile je Chat** (Zeile 40 pt statt 28, alle Zeilen gleich hoch):
     `Rolle · Tätigkeit · Zusatz`, gedimmt, kleiner, hinten gekürzt, eine Zeile.
  3. Kosten bleiben klein: Transkripte nur bei **offenem** Dashboard, nur das Dateiende, nur bei
     geänderter Datei.
- **Entscheidungen:**

| # | Entscheidung | Verworfen | Grund |
|---|---|---|---|
| E12 | Tätigkeit ist ein **festes Enum** (`AgentActivity`), der Anzeigetext kommt aus dem Code. Aus dem Transkript werden nur Strukturfelder gelesen (`type`, `stop_reason`, Toolname, Bash-Kommando → sofort auf Enum abgebildet). Kein Gesprächstext, kein Kommandotext wird gespeichert, geloggt oder angezeigt | Kommando oder letzten Satz anzeigen | Transkripte enthalten Privates und Geheimnisse |
| E13 | Zuordnung Chat → Transkript: `sessionId` aus `sessions/<pid>.json` (nur wenn pid+`procStart` passen, E5) + Slug aus dem **cwd des echten Prozesses**; Datei `projects/<slug>/<sessionId>.jsonl`. `sessionId` und `agentId` nur, wenn sie dem Muster `[A-Za-z0-9_-]{1,64}` genügen; kein Symlink, reguläre Datei, Pfad bleibt unter `projects/` | `cwd` aus der Sitzungsdatei; Suche über alle Projektordner | Invariante §3 (cwd aus Datei nur Text); Pfad aus fremder Datei = Angriffsfläche |
| E14 | Gelesen wird ein **`pread` der letzten 64 KB**, erste (angeschnittene) Zeile verwerfen, Zeilen von hinten auswerten, Rauschen (`attachment`, `system`, `last-prompt`, `agent-name`, `api-request*`, `file-history-*`) überspringen. Nichts Verwertbares → Tätigkeit unbekannt (kein Nachlesen) | 256 KB nachladen; ganze Datei parsen | Dateien bis > 20 MB; „unbekannt“ ist billig und ehrlich |
| E15 | Cache je Chat nach (mtime, Größe) des Transkripts; ohne Änderung nur ein `stat`. Kein Transkript-Lesen bei geschlossenem Dashboard (15-s-Takt braucht nur busy-Zahl); beim Schließen Cache freigeben | immer lesen | „lightweight“ ist hartes Kriterium; M-L1 misst danach |
| E16 | Subagenten (Agent-Tool, gleicher Prozess) sind **keine eigenen Zeilen** (kein eigener Speicher/CPU), sondern Zusatz der Zeile: `2 agents: umsetzer, zweitblick` (höchstens 2 Namen, dann `+n`). „Läuft“ = `agent-<id>.meta.json` ohne `finished:true` **und** `agent-<id>.jsonl` mit mtime < 120 s. Nur für busy-Chats, `readdir` nur bei geänderter Ordner-mtime, höchstens 32 `meta.json` (≤ 64 KB) je Chat und Lauf. `agentType` über `AgentText.clean`, höchstens 20 Zeichen | eingerückte Unterzeilen je Agent mit eigener Tätigkeit | Unterzeilen lassen die Höhe ständig wachsen und kosten je Agent einen weiteren Lesezugriff; als Ausbau notiert (A8) |
| E17 | Rolle: `Main chat` für jede Claude-Wurzel mit Sitzungsdatei. Unterchat (`start_session`) und `claude -p` sind in den Daten **nicht belegt** unterscheidbar (`kind`/`entrypoint` überall gleich) → kein geratenes Etikett; `claude -p` als Kindprozess eines Chats zählt wie bisher zu dessen Mitgliedern | Rolle aus Titel oder erstem Prompt raten | Raten flackert und liest Inhalt (E12) |
| E18 | **Prozess-Tätigkeit als zweite Quelle für alle Werkzeuge** (auch Codex, agy, Claude ohne Transkript): aus den Namen der Mitgliedsprozesse – Test (`xctest`, `swiftpm-testing-helper`, `vitest`, `jest`, `pytest`), Build (`swift-build`, `swiftc`, `swift-frontend`, `clang`, `xcodebuild`, `tsc`, `cargo`, `make`), Dev-Server (`vite`, `next`, `webpack`). Vorrang: Rückfrage/Wartet (Transkript) → Prozess-Tätigkeit → Transkript-Tool → `Working`/`Idle` | Codex-Rollouts und agy-SQLite lesen | Codex: Chat ↔ Rollout nur mehrdeutig über cwd; agy: keine PID-Zuordnung, DB zur Laufzeit nicht lesbar. Prozessnamen sind schon gemessen (kostenlos) |
| E19 | „left running“-Zeilen: gleiche Höhe, zweite Zeile fest `Left running · no chat attached`; Quit-Weg (E8) unverändert | eigene Zeilenhöhe | gleiche Höhen halten Reserve und Scrollen einfach |

- **Tätigkeiten (Enum → Text, Englisch):** `waitingForUser` „Waiting for you“ (idle + letzter
  assistant `end_turn`) · `asking` „Asks you“ (letztes offenes Tool `AskUserQuestion`) · `delegating`
  „Delegating“ (letztes offenes Tool `Agent`/`Task`) · `testing` „Testing“ · `building` „Building“ ·
  `git` „Git“ · `running` „Running command“ (sonstiges Bash) · `editing` „Editing“
  (`Edit`/`Write`/`MultiEdit`/`NotebookEdit`) · `reading` „Reading“ (`Read`/`Grep`/`Glob`) ·
  `researching` „Researching“ (`WebSearch`/`WebFetch`) · `planning` „Planning“ (`ExitPlanMode`,
  `permissionMode == "plan"`, `mcp__ccd_turn__update_plan`) · `working` „Working“ (busy, sonst
  nichts) · `idle` „Idle“ (idle, sonst nichts) · unbekannt (Codex/agy ohne
  Prozess-Tätigkeit, Claude ohne lesbares Transkript und ohne `status`): zweite Zeile zeigt nur `—`.
  Aufbau der Zeile: Claude `Main chat · <Tätigkeit>[ · n agents: a, b]`; Codex/agy nur `<Tätigkeit>` oder `—`.
  Bash-Abbildung: Kommando an `&&`, `;`, `|` teilen, führendes `cd …`/Umgebungszuweisungen
  überspringen, **letztes** passendes Segment zählt (`swift test`, `xcodebuild test`, `pytest`,
  `npm|pnpm|yarn test`, `vitest`, `jest` → Test; `swift build`, `xcodebuild`, `make`, `./build.sh`,
  `npm run build`, `cargo build`, `tsc` → Build; `git`/`gh` → Git).
- **Abnahme:** `swift test` grün; neue Tests mit Sollwert: Abbildung je Tätigkeit aus
  Fixture-Transkripten (synthetisch, **keine echten Inhalte**), angeschnittene erste Zeile, Rauschen am
  Ende, Datei < 64 KB / genau 64 KB / leer, übergroße Einzelzeile (> 64 KB → unbekannt), kaputtes JSON;
  Angriffsfälle: `sessionId` mit `../`, mit `/`, leer, 65 Zeichen; Transkript als Symlink; Verzeichnis
  statt Datei; `agentType` mit Steuerzeichen und 500 Zeichen; 100 `meta.json` (Deckel 32);
  Cache: unveränderte Datei wird nicht erneut gelesen (Zähler am injizierten Leser); Dashboard zu →
  0 Transkript-Zugriffe. Layout: 12 Chats → 12 Zeilen, kein „more“; Reserve wächst nur.
  Snapshots: 3 Chats mit zweiter Zeile, 12 Chats (Scrollen ab Deckel), left running.
  **Am Gerät (Nutzer):** dieser Chat zeigt beim Bauen „Building“, bei Agentenlauf „n agents: …“,
  nach der Antwort „Waiting for you“; 30 s offen ohne Sprung.
- **Kartenhinweise:**
  - Schnitt: **K1 Tests rot** (Leser, Abbildung, Angriffsfälle, Layout) · **K2 Transkript-Leser +
    Abbildung** (reine Funktionen, injizierter Leser wie E2; Risiko-Karte: `zweitblick` direkt danach) ·
    K3 Sampler-Anbindung (Cache, nur bei offenem Dashboard, Subagenten, Prozess-Tätigkeit; `AgentChat`
    bekommt `activity`, `role`, `agents`) · K4 Layout + Ansicht (alle Zeilen, 40 pt, Scrollen, Snapshots).
  - Harte Stellen: `AgentChat` ist `Equatable` und treibt Neuzeichnen – neue Felder dürfen nicht bei
    jedem Lauf flackern (Enum, keine Zeitstempel); `AgentsLayout.needed(for:)` und Reserve rechnen mit
    Zeilenzahl × 40; Scrollen darf `frozenOrder` und „nur wachsen“ nicht brechen; `sessionId` muss in
    `AgentSessions` zusätzlich gelesen werden, ohne die 64-KB-/200-Dateien-Grenzen zu ändern;
    mehrzeilige Assistentenzüge (eine Zeile je Inhaltsblock): das letzte `tool_use` zählt, „offen“ =
    kein späteres `tool_result` mit gleicher `tool_use_id`.
  - Frei: Typnamen, Schriftgrößen der zweiten Zeile innerhalb 40 pt. Fest: E12–E19, Texte der Tätigkeiten.
  - Zurück zum Nutzer: Footprint offen > +3 MB gegenüber M-A1c oder messbare CPU-Last durch das Lesen.

### M-L1 – Messen, wo der Speicher bleibt · Risiko: keins
- **Ziel:** `vmmap --summary`, `heap -s` am Stand nach M-A1b, geschlossen/offen/nach 1 h; Ursachen
  der Spitze belegen (Kandidaten NETZ §4, DASH §6); Kosten der doppelten Prozessmessung (E3).
- **Abnahme:** Messprotokoll `docs/architektur/messung-ml1.md` mit Zahlen und Rangliste der Ursachen.
- **Kartenhinweise:** eine Karte, `umsetzer`; nichts ändern außer Messhilfen. Zurück zum Nutzer, wenn
  Ziel ≤ 30 MB / Spitze ≤ 60 MB unerreichbar scheint – dann Ziel neu festlegen.

### M-A1e – Wer arbeitet, mit welchem Modell, wohin geht die Last · Risiko: mittel, Leser-Karte **hoch (private Transkripte)**
Nutzerwunsch 2026-11-16 nach Gerätetest: Bei 90–100 % Last zeigten alle Chat-Zeilen < 1 % – aussagelos.
Ursache (gemessen 2026-11-16): Last lag in der Claude-Desktop-App (Renderer + GPU-Prozess + Hauptprozess
~130 % eines Kerns), WindowServer 66 %, `kernel_task` 76 % (Wärmebremse), kurz `vitest` 40 %. Ein wartender
`claude`-Prozess braucht fast keine CPU; Subagenten laufen **im selben Prozess** wie ihr Chat.
Ersetzt E16 (Agenten nur als Zusatztext) und A8; ersetzt die Compute-Spalte und die Sortierwahl aus M-A1c.

**Fakten (Recherche 2026-11-16, belegt):**
- Subagenten: `projects/<slug>/<sessionId>/subagents/agent-<id>.meta.json` mit `agentType`, `description`,
  `model` (Alias `opus`/`sonnet`/`haiku`/`fable`, kann fehlen), `effort` (kann fehlen), `spawnDepth`.
- Haupttranskript: assistant-Zeilen tragen `message.model` (`claude-opus-5-5` …) und ein Feld `effort`
  (`low`/`medium`/`high`/`xhigh`/`max`) auf oberster Ebene – im bereits gelesenen 64-KB-Ende enthalten.
  Modell und Stufe können im Chat wechseln → immer die **letzte** assistant-Zeile zählt, nicht `ps`-Argumente.
- GPU je Prozess ohne root: IOKit-Klasse `AGXDeviceUserClient`, Eigenschaften `IOUserClientCreator`
  (`"pid N, Name"`) und `AppUsage[].accumulatedGPUTime` (wächst; Einheit vermutlich ns, **nicht belegt**).
  `claude`-CLI-Prozesse haben keine GPU-Clients; Claude-App-GPU läuft über `Claude Helper` (`--type=gpu-process`).
- `claude`-CLI-Prozesse der Desktop-App hängen über `Claude.app/Contents/Helpers/disclaimer` am Hauptprozess `Claude`.

**Ziel (Ansicht):**
1. **Status links mit Bewegung:** arbeitender Chat/Agent = gefüllter Punkt in Akzentfarbe, **pulsierend**
   (Deckkraft 1 ↔ 0,35, 1,6 s). Wartet auf dich = ruhiger gefüllter Punkt, gedimmt. Idle = hohler Kreis.
   Left running = kleines Quadrat. „Bewegung reduzieren“ (System) → kein Pulsieren.
2. **Hauptchats** (Claude mit Sitzungsdatei) bekommen einen **gestrichelten Rahmen** (1 pt, Radius wie
   Zeilen) und links einen **Aufklapp-Pfeil**, sobald sie laufende Agenten haben. Zweite Zeile:
   `Opus 5.5 · high · <Tätigkeit>[ · 3 agents working]`.
3. **Aufgeklappt:** darunter eingerückt je **laufendem** Agent eine Zeile (gleiche 40 pt):
   Zeile 1 `<agentType>` + Beschreibung (gekürzt), Zeile 2 `Sonnet · high · Working`. Fertige Agenten
   erscheinen nicht. Höchstens 8 Agentenzeilen je Chat, dann `+ n more`. Agentenzeilen haben keine
   Speicher-/CPU-Spalte (gleicher Prozess).
4. **Reihenfolge:** arbeitende Chats oben, dann „wartet auf dich“, dann idle, dann left running; innerhalb
   einer Gruppe nach Speicher absteigend. Einfrieren bei Mauszeiger/Scrollen wie bisher. Sortierwahl
   „Memory/Compute“ entfällt.
5. **Spalten je Chat:** nur noch Speicher (echter Wert des `claude`-Prozesses samt Kindern). Compute je
   Chat-Zeile entfällt; stattdessen zeigt die zweite Zeile eine Tätigkeit mit Prozentwert, **wenn**
   Kindprozesse des Chats ≥ 5 % (Rechneranteil) brauchen: `Testing · 12 %`.
6. **Last-Block oben** (unter „This Mac“, feste Höhe 3 Zeilen, nur bei offenem Dashboard gemessen):
   - `Claude  31 % CPU · 18 % GPU` – Summe Claude-App + alle Chats + deren Kinder; dahinter gedimmt
     die größten zwei Anteile: `window 13 % · Testing (Sprachapp) 4 %`.
   - `Chats  4 %` – größte Kindprozess-Tätigkeiten mit Chatname: `vitest · Sprachapp`, `swift-build · Shooter`.
   - `Other  WindowServer 7 % · ChatGPT 1 % · heat 8 %` (`kernel_task` heißt „heat“).
   Prozent = Anteil am ganzen Rechner (E7), GPU = Anteil der GPU-Zeit.
7. **Menüleiste:** statt `AI 3` → `5 agents` = arbeitende Hauptchats + laufende Subagenten (`1 agent`;
   bei 0 nur `AI`). Tooltip: `2 chats · 3 subagents working`. Kein Pulsieren in der Menüleiste.
   Subagenten zählen auch bei geschlossenem Dashboard → billige Zählung (E23).

**Entscheidungen:**

| # | Entscheidung | Verworfen | Grund |
|---|---|---|---|
| E20 | Modell/Stufe des Hauptchats aus der **letzten assistant-Zeile** im 64-KB-Ende (`message.model`, `effort`); Agent: `meta.json` `model`/`effort`, fehlt `model` → letzte assistant-Zeile im Ende (64 KB) des Agent-Transkripts, fehlt `effort` → ohne Stufe. Anzeige aus der ID abgeleitet (`claude-<family>-<a>-<b>` → `Family a.b`, Alias → `Family`), keine feste Modelltabelle; Unbekanntes → Feld weglassen | `ps`-Argumente `--model`/`--effort`; Agent-Definitionen lesen | Modell wechselt im Chat; Definitionen sind Vorgaben, nicht Ist |
| E21 | Agent-`description` wird angezeigt (≤ 40 Zeichen, `AgentText.clean`), ist aber **nur Anzeige**: nie geloggt, nie über Socket/Fernabfrage (M-C1/M-N1) | nur `agentType` | Die Beschreibung ist eine Kurzaufgabe, die der Nutzer selbst sehen will; lokal sichtbar ist vertretbar, nach außen nicht (E12-Geist) |
| E22 | Agent „läuft“ = `meta.json` ohne `finished:true` **und** `agent-<id>.jsonl` mtime < 300 s (statt 120 s: lange Bash-Läufe im Agent schreiben nichts). Gilt für **alle** Hauptchats, nicht nur busy (Hintergrund-Agenten laufen, während der Chat „wartet“) | nur busy-Chats; Benachrichtigungen im Haupttranskript auswerten | Hauptchat ist bei Hintergrundagenten oft idle; Benachrichtigungen liegen oft außerhalb der 64 KB |
| E23 | Geschlossenes Dashboard: je Hauptchat nur `stat` auf den `subagents/`-Ordner; nur bei geänderter Ordner-mtime oder bekannten laufenden Agenten `meta.json`/`stat` lesen (Deckel 32 je Chat). Keine Transkript-Inhalte bei geschlossenem Dashboard (E15 bleibt) | Zahl nur bei offenem Dashboard | Menüleisten-Zahl soll Agenten zeigen; Kosten ~1 `stat` je Chat und Takt |
| E24 | GPU je Prozess **im Prozess über IOKit** (siehe R1: `IOAccelerator` → Kinder `AGXDeviceUserClient`; `IOServiceGetMatchingServices("AGXDeviceUserClient")` liefert 0 Treffer), kein `ioreg`-Aufruf; Rate = Δ`accumulatedGPUTime` / Δt, summiert je PID; nur bei offenem Dashboard; erster Lauf ohne Wert. Gegenprobe der Einheit am Gerät: Summe aller Raten ≈ `Device Utilization %` von `IOAccelerator` (± 15 Punkte); stimmt sie nicht, GPU-Spalte weglassen und melden | `ioreg` als Kindprozess; Gesamt-GPU nur systemweit | kein Prozessstart je Takt (lightweight); Einheit unbelegt → Gerätetest entscheidet |
| E25 | Last-Gruppen: **Claude** = Prozesse aus `/Applications/Claude.app` (Haupt, Helper, Renderer, GPU) + alle Chat-Wurzeln und Mitglieder; Unterteilung „window“ (App-Prozesse) und je Chat-Tätigkeit (E18-Namen, sonst „chat“). **Other** = größte drei übrige Prozesse über 2 %, `kernel_task` als „heat“. Codex/ChatGPT/agy bleiben eigene Apps in „Other“ | Claude-App-Last auf Chats verteilen | die App zeichnet alle Chats gemeinsam; Verteilen wäre geraten |
| E26 | Pulsieren über **Core Animation** (`CABasicAnimation` auf `opacity` einer `CALayer` in `NSViewRepresentable`), läuft im Render-Server; eine Schicht je arbeitender Zeile; nur bei offenem Dashboard; `accessibilityDisplayShouldReduceMotion` → statisch | SwiftUI `repeatForever` | SwiftUI-Animation zeichnet die Ansicht im eigenen Prozess je Bild neu – CPU-Kosten |
| E27 | Aufklapp-Zustand je Chat-ID im Speicher (nicht auf Platte), Standard **zu**; Aufklappen durch Klick ist Nutzerhandlung → Höhe darf wachsen; Agenten kommen/gehen bei offenem Chat → Reserve wie bisher nur wachsen | Standard offen | ohne Klick bleibt die Liste ruhig und kurz |

**Review `zweitblick` 2026-11-16 (12 Befunde, 3 hoch) – verbindlich, geht E20–E27 und den Zielen oben vor:**
- **R1 (E24):** GPU-Leser: `IOServiceGetMatchingServices(IOServiceMatching("IOAccelerator"))`, je Treffer
  `IORegistryEntryGetChildIterator(kIOServicePlane)`, nur Kinder mit `IOObjectConformsTo("AGXDeviceUserClient")`.
  Nur die zwei Schlüssel `IOUserClientCreator`, `AppUsage` per `IORegistryEntryCreateCFProperty` (nicht
  `CreateCFProperties`), alles in `autoreleasepool`. `AppUsage` ist ein Array: alle `accumulatedGPUTime` summieren,
  mehrere Clients je PID summieren, Rate auf 100 % deckeln. Einheit ns (Gegenprobe 68 % vs. 71–73 % belegt; A10 erledigt).
- **R2 (E25 „Other“):** `ProcessTable` sieht nur eigene Prozesse. Systemprozesse (WindowServer, `kernel_task`) nur aus
  den **vorhandenen** `top`-Werten des `ProcessScanner`, wenn ≤ 30 s alt; **kein** zusätzlicher Prozessstart. Fehlen
  sie: „Other“ zeigt eigene Fremd-Apps und GPU (GPU-Clients gibt es für alle PIDs), „heat“ entfällt. Test dafür.
- **R3 (E23, ändert E15 und §3):** Ein schlanker **Zähl-Cache** je Chat (Ordner-mtime, laufende ids, abgelaufene ids)
  bleibt auch bei geschlossenem Dashboard; `dropTranscripts()` löscht nur Transkript-Inhalte, nicht diesen Cache.
  jsonl älter als 300 s bei unveränderter Ordner-mtime → id „abgelaufen“, nie wieder `lstat`. Test: geschlossen,
  100 alte ids, Ordner unverändert → genau 1 `lstat`.
- **R4 (E20 Agent-Stufe):** 52/60 `meta.json` haben weder `model` noch `effort` → Modell **und** Stufe aus der letzten
  assistant-Zeile des Agent-Transkripts (64-KB-Ende), `meta.json` nur als Vorrang wenn vorhanden. Je Agent-id
  **einmal** lesen und cachen; nur für **aufgeklappte** Chats.
- **R5 (E20 `<synthetic>`):** assistant-Zeilen mit `model == "<synthetic>"` überspringen; keine echte Zeile im Ende →
  letzten bekannten Wert behalten.
- **R6 (Ziel 4):** Aufstieg in die Gruppe „arbeitet“ sofort, Abstieg erst nach 10 s ohne busy (Hysterese).
  Codex/agy ohne `status`: Gruppe „idle“, außer Prozess-Tätigkeit (E18) → „arbeitet“. Zustandstest.
- **R7 (Menüleiste):** feste Breite für den längsten Text „99 agents“, Zahl bei 99 deckeln; Breite gleich bei „AI“ und
  „n agents“ (kein Verschieben der Nachbarn). Snapshot.
- **R8 (Messbasis):** vor K1 Basis am aktuellen main messen: Dashboard offen 30 s (CPU, Footprint) mit
  `scripts/measure-ml1.sh` – braucht den Nutzer (Klick). Ohne Basis gilt absolut: offen ≤ 30 MB Footprint, Headroom-CPU
  ≤ 1 % eines Kerns. Zusätzlich geschlossen nach 5 min ≤ 25,4 MB (24,9 + 0,5). Beim Pulsieren CPU-Delta von
  WindowServer mitmessen (≤ 2 % eines Kerns).
- **R9 (Schnitt):** K1 Tests rot · K2 Leser (E20–E23, R3–R5) · K3 Last (E24/E25, R1/R2) · **K4a** Status/Pulsieren,
  Reihenfolge (R6), Spalten, Menüleiste (R7) · **K4b** Rahmen, Aufklappen, Agentenzeilen, Reserve (R12) · **K4c**
  Last-Block · K5 Messung + Build. K4a–c nacheinander (gleiche Dateien).
- **R10 (E26):** Animation in `updateNSView` nur anhängen, wenn ihr Key fehlt; `isRemovedOnCompletion = false`;
  Reduce Motion live über `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`.
- **R11 (Ziel 3):** Tätigkeit der Agentenzeilen fest „Working“ (keine Auswertung je Agent).
- **R12 (E27):** `AgentsLayout.needed(for:expanded:)`; Zuklappen lässt Leerraum (nur wachsen); verschwindet der
  Aufklapp-Pfeil (keine laufenden Agenten), Aufklappzustand dieses Chats verwerfen.

**Abnahme:** `swift test` grün; neue Tests mit Sollwerten: Modellname aus IDs (`claude-opus-5-5` → „Opus 5.5“,
`claude-fable-5-2` → „Fable 5.2“, `sonnet` → „Sonnet“, `<synthetic>`/unbekannt → nichts); `effort` fehlt/kaputt;
Modellwechsel mitten im Transkript (letzte Zeile zählt); `meta.json` mit/ohne `model`/`effort`/`description`,
`finished`, mtime 299/301 s, 100 Agenten (Deckel 32, Anzeige 8 + „n more“), `description` mit Steuerzeichen/500
Zeichen; Reihenfolge der Gruppen; Menüleistentext 0/1/5; Lastgruppen aus synthetischen Prozesslisten
(Claude-App-Pfad, Chat-Kinder, `kernel_task`, Schwelle 2 %); GPU-Rate aus zwei synthetischen Zählerständen,
Zählerrücksprung/neue PID → kein Wert. Geschlossenes Dashboard: 0 Transkript-Lesezugriffe, nur `stat`.
Snapshots: zu/auf mit 3 Agenten, Last-Block, Reduce Motion. **Messung:** Headroom-CPU bei offenem Dashboard mit
3 pulsierenden Zeilen ≤ 1 % (eines Kerns, Mittel über 30 s); Footprint offen ≤ M-L1-Wert + 3 MB.
**Am Gerät (Nutzer):** dieser Chat pulsiert beim Arbeiten, zeigt „Opus 5.5 · high“; aufgeklappt stehen die
laufenden Agenten mit Modell/Stufe; Last-Block nennt bei einem Testlauf „Testing (<Chat>)“; Menüleiste
„n agents“; GPU-Gegenprobe (E24).

**Kartenhinweise:**
- Schnitt: **K1 Tests rot** (Modellname, Agent-Leser, Lastgruppen, GPU-Rate, Reihenfolge, Menüleistentext)
  · **K2 Leser** (E20–E23: Modell/Stufe im Transkript-Leser, Agent-Details, Zählung bei geschlossenem
  Dashboard; Risiko-Karte → `zweitblick`) · **K3 Last** (E24/E25: GPU-Leser IOKit hinter Protokoll, reine
  Lastgruppen-Funktion, Anbindung im Sampler nur bei offenem Dashboard) · **K4 Ansicht** (Status mit
  Pulsieren E26, Rahmen, Aufklappen E27, Agentenzeilen, Reihenfolge, Spalten, Last-Block, Menüleiste;
  Snapshots) · **K5 Messung + Build** (CPU/Footprint wie Abnahme, `./build.sh`).
- Harte Stellen: `AgentChat` bleibt `Equatable` ohne Zeitstempel – Agentenliste als stabile, sortierte Werte
  (id, Typ, Modell, Stufe, Tätigkeit); `AgentsLayout.slots` zählt aufgeklappte Agentenzeilen mit;
  `frozenOrder` muss Agentenzeilen unter ihrem Chat halten; Fußzeile „Apps: …“ bleibt (Speicher).
- Nach M-A1e: M-C1-Karten gegen geänderte `AgentChat`/`AgentReport`-Felder prüfen (`kartenplaner`, kurz);
  `description` gehört **nicht** in `QueryAgent` (E21).
- Zurück zum Nutzer: GPU-Gegenprobe scheitert; CPU-Ziel des Pulsierens nicht erreichbar.

### M-C1 – Socket und `headroom-query` · Risiko: **hoch (Sicherheit)**
- **Ziel:** Unix-Socket (0600) in Headroom, `headroom-query` im Bundle, Antwort `system` und
  `--agents` (NETZ §2, DASH §5 „Messung nur auf Anfrage“).
- **Abnahme:** Pflichttests Socket NETZ §5 grün; `zweitblick` ohne hohen Befund.
- **Kartenhinweise:** Kartenplan Opus hoch „(Kartenplan Geld/Sicherheit)“; K1 nur Tests (rot);
  `zweitblick` je Karte. Fest: Rechte 0600, Anfrage ≤ 4 KB, nur lesend. Zurück zum Nutzer bei jeder
  Abweichung vom Protokoll-Format oder Bedarf an einem Netzwerk-Port.

### M-N1 – Fernabfrage per SSH · Risiko: **hoch (Sicherheit)**
- **Status:** gebaut, Gerätetest offen (Karten K0–K8, Messung A: `messung-mn1.md`; Messung B und Gerätetest macht der Nutzer).
- **Detailkonzept (gilt vor den Stichpunkten hier): `ai-dashboard-mn1.md`** (SSH-Aufruf E1–E6, Format E7/E8, Antwortprüfung §4,
  Takt §5, Fern-Item §6, Reiter §7, Settings §8, Installation auf `mbp` §9, Pflichttests §10).
- **Ziel:** `RemoteHost.swift`, zweiter Abschnitt im Dashboard, Fern-Gruppe in der Menüleiste
  (`Headroom.remote.dots`, `.watts`), Settings → Remote (Hosts aus `~/.ssh/config`).
- **Abnahme:** mit Headroom auf `mbp`: Abschnitt zeigt dessen Chats; Verbindung trennen → grau nach
  2 Abfragen, kein Zombie-`ssh`; Pflichttests Fernantwort/SSH/Zeit NETZ §5 grün.
- **Kartenhinweise:** wie M-C1 (Opus hoch, Tests zuerst, `zweitblick` je Karte, Nutzer prüft am Gerät).
  - Nutzerwunsch 2026-11-16: Übersicht über alle Rechner. Kopf mit Reitern „All · This Mac · ‹Rechner›“
    (gespeichert); „All“ = eine gemeinsame Liste aller Chats, sortiert wie gewählt, mit Rechnername als
    gedimmte Spalte; ein Rechner-Reiter = nur dessen Abschnitt. Höchstens 8 Zeilen je Ansicht, Rest „+ n more“.
    Unter jedem Reiter eine 3-pt-Leiste, nach Chat-Anzahl je Werkzeug in dessen Farbe geteilt
    (Claude/Codex/agy, Farben aus M-A1c `AgentToolColor`) – so sieht man auf einen Blick, was wo läuft.
    Zeilen behalten Werkzeug-Pille und Balken in Werkzeugfarbe; Rechnername neutral grau.
  - Aus Review M-A1b K5: „nur lokal“ beim Quit erzwingt heute nur die View (`section.isLocal`);
    sobald Fernrechner-Abschnitte kommen, `onQuit` nur an die lokale Sektion geben oder
    `MonitorModel.quitLeftRunning` die Sektion prüfen lassen.
  Am Gerät klären: Sitzungsdatei bei `target ssh` (DASH §9). Zurück zum Nutzer: Installation auf `mbp`
  (scp/launchctl) braucht seine Bestätigung.

### M-R1 – Routing-Fuß · Risiko: mittel (externer Aufruf)
- **Ziel:** `RoutingProbe.swift` ruft `verteiler.py --trocken --json --art schwer`; Fuß DASH §4.
- **Fakten (geprüft):** Argumente existieren (`verteiler.py:654–660`); JSON-Felder `ort`, `weg`,
  `grund`, `staende`, `zuwachs`, `voll` (`:306–314`). Das Konzept nennt `ort` nicht – Ziel steht in `ort`.
- **Abnahme:** Fuß zeigt dasselbe Ziel wie der Handaufruf; fehlende Datei → „Routing: not set up“;
  Zeitlimit und 64-KB-Grenze getestet.
- **Kartenhinweise:** zwei Karten (Probe + Tests mit Fixture-Ausgaben; Fuß in der Ansicht). Fest:
  nur bei offenem Dashboard, 30 s. `--trocken` reserviert nichts (`verteiler.py:561`), holt aber die
  Dateisperre, schreibt die Zustandsdatei atomar (`:497–500`, `:565`) und misst per ssh auf `mbp` (~2,8 s;
  `FRIST_S` 3,5 s < 5 s Zeitlimit). Diese Nebenwirkung alle 30 s ist bewusst hingenommen.

### M-L2 – Belegte Verbesserungen · Risiko: gering
- **Ziel:** nur Änderungen, die M-L1 belegt; jede mit Vorher/Nachher-Zahl.
- **Abnahme:** Zielwerte DASH §6 gemessen oder neu vereinbart.
- **Aus M-A1e K5 (`messung-ma1e.md`, 2026-11-16):** Headroom-CPU bei offenem Dashboard 3,4 % eines Kerns (Basis alter
  Stand 3,2 %, Ziel ≤ 1 % verfehlt, **nicht schlechter als vorher**); Footprint offen 34 MB, geschlossen 24,2 MB (ok).
  Kandidaten für M-L2: Takt bei offenem Dashboard von 3 s auf 5 s; Prozess-Scan/Klassifizierung nur bei Änderung;
  SwiftUI-Neuzeichnen je Takt (nur geänderte Zeilen). Vorher mit `sample` am offenen Dashboard belegen, welcher Teil
  die 3,4 % ausmacht. Spitzen-Fänger `scripts/peak-watch.sh` (8-MB-Schwelle) läuft, Auswertung `peaks-neu/`.

## 5. Stoppsignale und Fallstricke

- Footprint nach M-A1b > 40 MB bei geschlossener Blase → vor M-C1 anhalten, M-L1 vorziehen.
- Klassifizierer braucht fremde Prozesse (andere UID) → anhalten; `ProcessTable` sieht nur eigene.
- Ein Meilenstein will `ProcessScanner` oder den Beenden-Pfad ändern → anhalten, Nutzer fragen
  (der Adapter aus E8 gilt nicht als Änderung).
- `zweitblick` findet zweimal Hohes in M-C1/M-N1 → Plan neu, ggf. Fable.
- Fallstrick: `cwd` aller Prozesse lesen ist teuer – nur Kandidaten.
- Fallstrick: Sitzungsdateien liegen neben `.key`-Dateien – nur `<pid>.json` lesen, nie `.key`.
- Fallstrick: Snapshots brauchen `HEADROOM_SNAPSHOTS` und `CFFIXED_USER_HOME`, sonst still übersprungen.

## 6. Annahmen und offene Fragen

| # | Punkt | Stand |
|---|---|---|
| A1 | Quit an „left running“ kommt in M-A1b als eigene Karte (E8) | angenommen |
| A2 | Codex/agy zählen nicht zur Zahl am AI-Item (E6) | angenommen |
| A3 | Klassifizierungsregeln LITE §3 gelten unverändert, außer Prozent (E7) | angenommen |
| A4 | Release 1.3.0 nicht Teil dieses Plans | angenommen |
| A5 | Sitzungsdatei bei `target ssh` auf `mbp` | offen, in M-N1 am Gerät |
| A6 | `--trocken` reserviert nichts; Sperre/Zustandsdatei/ssh alle 30 s hingenommen | geklärt (`verteiler.py:561`) |
| A7 | Unterchat/`claude -p` als eigene Rolle: `kind`/`entrypoint` unterscheiden nicht; Felder `hostSessionId`/`bridgeSessionId` ungeprüft | offen, kein Etikett (E17) |
| A8 | Subagenten als eingerückte Unterzeilen mit eigener Tätigkeit | entschieden: M-A1e (E20–E27, aufklappbar, nur laufende) |
| A9 | Tätigkeit für Codex/agy aus deren Sitzungsdateien | zurückgestellt, nur Prozess-Tätigkeit (E18) |
| A10 | Einheit `accumulatedGPUTime` | ns, belegt (R1: 68 % vs. 71–73 %) |
| A11 | Menüleistentext `n agents` (Hauptchats + Subagenten) | angenommen, Nutzer kann am Gerät umentscheiden |
| A12 | Verteilung auf diesen/anderen Mac | später, M-N1 |

## 7. Änderungen

| Datum | Was |
|---|---|
| 2026-11-15 | angelegt; M-A1 in M-A1a/M-A1b geteilt, Reihenfolge und Risiko je Meilenstein festgelegt |
| 2026-11-15 | `zweitblick` (9 Befunde, 2 hoch) eingearbeitet: `procStart`-Format, Quit-Adapter, Abnahme am Gerät, Claude-Code-Pfad, `ProcessTable` lebt weiter, M-R1 nicht parallel, A6 geklärt, Grenzen für Sitzungsdateien |
| 2026-11-16 | M-A1d ergänzt (E12–E19, A7–A9): alle Chats, zweite Zeile Rolle/Tätigkeit aus Transkript-Ende und Prozessnamen |
| 2026-11-16 | M-A1e ergänzt (E20–E27, A10–A12) nach Gerätetest: Pulsieren, Hauptchats gestrichelt und aufklappbar mit laufenden Agenten, Modell/Stufe, Last-Block statt Compute-Spalte, Menüleiste „n agents“; vor M-C1 |
