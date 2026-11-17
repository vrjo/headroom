# M-Ü2b – Karten, erste Welle: K0 (Messung), K7a, K7b (Feinschliff)

Quelle: `docs/architektur/verlauf-codex-agy-konzept.md` (§4 [D1]–[D10], §8 Schnitt, §9 Q3/Q8/Q9 angenommen), Skizze
`verlauf-codex-agy-skizze.svg` (Richtung, kein Maßblatt). Stand des Codes: HEAD `e39783d`, `swift test` 742 Tests, 13 übersprungen, 0 Fehler.
Anker unten am Code dieses Stands geprüft. **Nicht Teil dieser Welle:** K1–K6, K8–K10 (siehe Platzhalter am Ende), Codex-/agy-Töne in Legende und
Agentenzeilen (K6), Punktfarbe der Agentenzeilen (K6, [D1] zweiter Spiegelstrich), Hilfeseite [D7] (K8).
Keine Karte dieser Welle berührt eine Datei der Risiko-Pfadliste, keine liest fremde Dateien im App-Code: keine Risiko-Karte.

## Schnitt und Ausführer

| Karte | Inhalt | Ausführer | Form |
|---|---|---|---|
| K0 | Messung (a)–(d), nur lesend, Ergebnis `docs/architektur/messung-mu2b.md` | Sol medium (Codex) | Kurzvorlage |
| K7a-1 | Texte und reine Regeln: [D2], [D3], [D5], [D6]-Kennzeichen, [D1]-Ton der Chatzeilen, [D4]-Töne | Sol low (Codex) | Kurzvorlage |
| K7a-2 | Ansicht: [D1] Chat-/Fernpunkt, [D2]/[D3] `ViewThatFits`, [D4] Legende, [D6], [D8] Balken ohne Schrift | `oberflaeche` sonnet high | Claude-Karte |
| K7b-1 | Layout-Regeln: [D10] Gruppierung `allRows`, Reserve, „n working“, Fernzeilen-Text; [D9] Blockteile | Sol medium (Codex) | Kurzvorlage |
| K7b-2 | Ansicht: [D9] ein Rahmen je Chat, [D10] Rechner-Überschrift, Spalte `AgentHostName` entfällt | `oberflaeche` sonnet high | Claude-Karte |

[D4] steht in K7a, obwohl die Tabelle in Konzept §8 es nur bei K6 nennt: §8 „Reihenfolge“ verlangt [D1] und [D4] zuerst mit den Claude-Tönen,
und [D8] (Schrift fällt weg) braucht die „effort“-Treppe der Legende. K6 ergänzt nur Grün und Blau.

## Reihenfolge

```
Chat: Vorbereitung V1 (Basis-Snapshots) ─► K7a-1 ─► K7a-2 ─► K7b-1 ─► K7b-2 ─► Snapshots dem Nutzer
Chat: Vorbereitung V2 (Hydrogen-Lauf) ─► K0 ────────────── parallel zu allen K7-Karten ─────────────► Tor K0 ─► Karten K1–K6 (neuer Lauf)
```
- **K7a-1 → K7a-2 → K7b-1 → K7b-2 strikt nacheinander:** K7a-1/K7b-1 ändern `AgentsLayout.swift`, K7a-2/K7b-1/K7b-2 ändern `AgentsView.swift`,
  alle bauen im selben `.build`. Nie zwei `swift build`/`swift test` gleichzeitig.
- **K0 parallel** zu den K7-Karten: K0 ändert keinen Code und baut nur einen kleinen Prototyp mit `swiftc` außerhalb des Repos. Die Zeitmessung (c)
  wartet, bis kein `swift-build`/`swift-frontend` läuft (Regel in der Karte), und schreibt die Lastzahl daneben.
- **Zwischenstände:** nach jeder Karte `swift test` ganz grün. Nach K7a-1 sind die Texte schon neu (kein „—“, Kopfzeile ohne Nullen), weil die
  Ansicht `AgentsLayout.detail` und `AgentsCount.text` heute schon zeigt; alles andere sieht aus wie heute. Nach K7b-1 stehen im Reiter `All`
  leere 40-pt-Plätze für die Überschriften (Platzhalter, erst K7b-2 zeichnet sie). Zwischen K7b-1 und K7b-2 keinen Snapshot-Lauf
  (mit `HEADROOM_SNAPSHOTS` wären `testRenderAgentsTabs` und die Erwartung 3 in `SnapshotTests.swift` rot; ohne werden sie übersprungen).
- **Vorbereitung V1 (Chat, vor K7a-1, am unveränderten HEAD):**
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b-base swift test --filter SnapshotTests`
  → Basisbilder für den Höhenvergleich in K7a-2 und K7b-2.
- **Vorbereitung V2 (Chat, unmittelbar vor K0):** einen Hydrogen-`lesen`-Lauf mit einer harmlosen Frage zum Repo starten, die mehr als 5 min braucht (z. B. „Fasse
  jede Datei unter `docs/architektur/` in je drei Sätzen zusammen“), und K0 unmittelbar danach starten, damit während K0 ein nicht interaktiver agy-Prozess läuft. Lauf-Ordner an K0 nicht
  weitergeben (K0 liest keine Solo-Daten, [B7]).
- **Prüfer** (Skill `codex-review`, keine Risiko-Karte, < 8 Karten): K7a-1, K7b-1 (Sol gebaut) → `zweitblick` beim Review-Punkt; K7a-2, K7b-2
  (`oberflaeche` gebaut) → Sol `pruefen`. K0: Abnahme durch den Chat (Messdatei lesen, Tor entscheiden).

## Regeln für alle Karten (aus `docs/PROJECT-STATE.md` §3 und Konzept; wörtlich in jeden Auftrag übernehmen)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Swift 5.9, macOS 14. Keine neue Abhängigkeit, kein Netzwerk-Code, kein
  `TimelineView`, kein neuer Timer, keine Animation, keine neue Prozessabfrage im App-Code.
- **Kein Springen:** SwiftUI ändert nie selbst die Fenstergröße; Höhe nur über die 40-pt-Plätze der Liste (`AgentsLayout.rowHeight`) und die
  Reserve (`AgentsReserve`). Kein Hover-Wachsen. Zeilenhöhe 40, Schriftgrößen, Reiter, Last-Block, Markenfarben bleiben.
- Farben: Zustand = Ampel, Menge = Weiß abgestuft (`Nebula.ink`/`body`/`mute`), Warnung = ein Bernstein; Ausnahme nur die Modelltöne
  `HistoryPalette` und die Werkzeugfarben `AgentToolColor`. Keine neue Farbe in dieser Welle.
- Testdaten erfunden (Titel wie „Plan the cards“), nie aus echten Transkripten oder Sitzungsdateien.
- Nicht committen (macht der Chat). Nur die in der Karte genannten Dateien ändern. Bestehende Tests nicht löschen; nur die in der Karte
  genannten Erwartungen anpassen.
- Snapshots ansehen: `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b swift test --filter SnapshotTests`
  (Ausgabe nie ins Repo).

## Vertrag (gilt für K7a-1, K7a-2, K7b-1, K7b-2; Namen genau so)

**K7a-1, in `Sources/Headroom/AgentsLayout.swift` (Erweiterung von `enum AgentsLayout`, außer den zwei Typen auf Dateiebene):**
```swift
/// Ein Stück der Unterzeile einer Chatzeile; `emphasized` = in `Nebula.ink` statt `Nebula.mute` ([D6]).
struct DetailPart: Equatable { let text: String; var emphasized = false }
/// Wer rechnet: Modellton (`HistoryPalette`) oder Werkzeugfarbe (`AgentToolColor`).
enum DotTone: Equatable { case model(ModelAlias), tool(AgentTool) }
/// Punkt einer Chat- oder Fernzeile ohne SwiftUI-Farbe; die Ansicht bildet ihn auf `AgentStatusDot.State` ab.
enum ChatDot: Equatable { case working(DotTone), waiting, idle, leftRunning }

static func details(_ chat: AgentChat, cores: Int, sinceMinutes: Int? = nil, expanded: Bool = false) -> [[DetailPart]]  // genau 3 Fassungen
static func detail(_ chat: AgentChat, cores: Int, sinceMinutes: Int? = nil, expanded: Bool = false) -> String         // = Fassung 1, mit " · " verbunden
static func chatDot(_ chat: AgentChat) -> ChatDot
static func remoteDot(_ agent: RemoteAgent) -> ChatDot
static func legendTones(rows: [AgentRow], chats: [AgentChat], now: TimeInterval?) -> [ModelAlias]
```
**K7a-1, in `Sources/Headroom/HistoryRules.swift` (`enum HistoryText`):** `static func summaryLines(_ summary: HistorySummary) -> [String]` (genau 3;
`summaryLines(s)[0] == summaryLine(s)`; `summaryLine` bleibt unverändert). **`Sources/Headroom/AgentsCount.swift`:** `AgentsCount.text` neu nach [D5].

**K7b-1, in `Sources/Headroom/AgentsLayout.swift`:**
```swift
// neuer Fall in `enum AgentRow`: case host(String)   // Abschnitts-id: "local" oder Fern-Alias; id = "host:<id>"
// Überlauf je Rechner: .more(chatID: "host:<id>", count: n)  (bestehender Fall, id ergibt "host:<id>/more")
struct ChatBlock: Equatable {
    enum Part: Equatable { case none, single, top, middle, bottom }
    let part: Part
    let dashed: Bool
}
static func allRows(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow], hosts: [String],
                    frozen: [String]?, expanded: Set<String> = [], limit: Int = maxAllRows) -> (rows: [AgentRow], more: Int)
static func hostWorking(local: [AgentChat], remote: [RemoteAgentRow]) -> Int
static func remoteDetail(_ agent: RemoteAgent) -> String
static func blockParts(_ rows: [AgentRow]) -> [ChatBlock]   // gleich viele Einträge wie rows
```
`hosts` = Fern-Aliase in der Reihenfolge der Einstellungen (ohne „local“). `more` = Summe der verborgenen Chatzeilen; die „+ n more“-Zeilen
stehen **in** `rows` (je Rechner), die Ansicht hängt keine eigene „more“-Zeile mehr an.

---

## K0 – Messung: Prozess → Sitzungsdatei, agy-Transkript, Lesezeit, Umgebungsnamen (nur lesend)

- **Ziel:** Die Annahmen hinter [B3], [B4], [B5] und [V3] an diesem Mac messen, bevor K1–K6 geschnitten werden. Warum: K0 ist das Tor für agy
  Stufe A/B und für den einzigen Weg Prozess → Datei (ohne Rückfall).
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`, ohne `--risiko` (ändert keinen Code).
- **Abnahme (Chat):** `docs/architektur/messung-mu2b.md` lesen: je Punkt (a)–(d) Messwert und Urteil, Tor-Abschnitt mit genau einer Wahl je Tor;
  Stichprobe: kein Pfad mit Sitzungs-ID, kein Feldwert außer Modell-/Stufen-Zählungen, keine Zeile aus einer Sitzungsdatei. Die Dateiliste des Laufs im
  Prüfblatt nennt außer der Messdatei nichts (K7-Änderungen im Arbeitsbaum stammen von den parallelen Karten, nicht von K0).
- **Fertig wenn:** Testbefehl unten gibt `OK` aus; die Datei hat die Abschnitte `## (a)` bis `## (d)` und `## Tor` mit den Zeilen
  `agy: Stufe A`, `agy: Stufe B` oder `agy: nicht gemessen` und `[B3] in Swift: geht` oder `[B3] in Swift: geht nicht` oder `[B3]: im Sandkasten nicht messbar`.
- **Danach (Chat):** Tor auswerten. „geht nicht“ → zurück zum Nutzer (Konzept [B3]). „agy: nicht gemessen“ → (b) mit neuem, längerem agy-Lauf wiederholen. „im Sandkasten nicht messbar“ (bei (a) oder (c)) → den Punkt als kurze
  `umsetzer`-Karte (sonnet high, Bash ohne Codex-Sandkasten) wiederholen, erst dann K1–K6 planen.

**Auftrag (Kurzvorlage, als Datei außerhalb des Repos):**

Ziel: Messe an diesem Mac vier Punkte, **(b) zuerst** (der agy-Lauf aus V2 ist zeitlich begrenzt), dann (a), (c), (d), für das Konzept `docs/architektur/verlauf-codex-agy-konzept.md` (§1.2, §1.3, [B3], [B4], [B5], [V3]) und schreibe das Ergebnis nach `docs/architektur/messung-mu2b.md` (Deutsch, Tabellen, je Punkt Messwert und Urteil, am Ende `## Tor`). Nur lesen, keinen Code im Repo ändern.
  (a) Liefert `proc_pidinfo(pid, PROC_PIDLISTFDS)` plus je Vnode-fd `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)` den Pfad der offenen `~/.codex/sessions/**/rollout-*.jsonl` (1) für den `codex exec`-Prozess, unter dem du selbst läufst (in der Elternkette über `ps -o ppid=` finden), (2) für einen Codex-Desktop-Prozess, falls einer läuft (sonst „nicht gemessen, kein Prozess“)? Prototyp in Swift (`swiftc -O`) unter `/tmp/headroom-k0/`. Messen: Zahl der fds, ob genau ein Pfad auf das Muster passt (ja/nein), Zeit je Gesamtabfrage (Median und Maximum aus 100 Wiederholungen, µs), Gegenprobe mit `lsof -p <pid>` (nur: gleicher Treffer ja/nein). Liefert ein Aufruf 0 oder `EPERM`, prüfe dieselbe Abfrage mit `lsof`; scheitern beide, ist das Urteil „im Sandkasten nicht messbar“, nicht „geht nicht“.
  (b) agy: Liste die laufenden agy-Prozesse (nur `pgrep -x agy` bzw. `pgrep -f antigravity` für die PIDs, dann `ps -o pid=,lstart=,comm= -p <pid>`; nie `args`/`command` aller Prozesse ausgeben, darin können Tokens stehen; in der Datei nur PID-freie Angaben: Startzeit, interaktiv ja/nein). Prüfe über 5 min alle 10 s nur Größe und Änderungszeit von `~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl` (`stat`): wächst eine Datei, während der Prozess lebt? Wie lange liegt die jüngste Änderung höchstens hinter der Prozessaktivität (Nachlauf in s)? Lässt sich Prozess → UUID eindeutig bestimmen? Kandidaten einzeln mit ja/nein bewerten: Startzeit des Prozesses gegen Anlagezeit des Ordners, offene `presence/<UUID>.lock` bzw. Ordner in `lsof -p`, `~/.gemini/antigravity-cli/log/cli-<Start>.log` enthält eine UUID eines brain-Ordners (nur zählen mit `grep -c`, nichts ausgeben). Läuft kein agy-Prozess, schreibe „nicht gemessen, kein Prozess“ – das ist **kein** Tor-Entscheid (Tor-Zeile `agy: nicht gemessen`).
  (c) Lesezeit des Feldprofils [B4]: Prototyp (Swift, `-O`, unter `/tmp/headroom-k0/`) mit Byte-Zustandsmaschine (Tiefe, Zeichenkette, Escape), der nur Tiefe 1 `timestamp`, `type`, Tiefe 2 `payload.type` und in `turn_context`-Zeilen `payload.model`, `payload.effort` erfasst (je Wert höchstens 64 Byte, alles andere überspringen ohne Kopie), gelesen in 256-KB-Stücken. An den 10 größten `rollout-*.jsonl` messen: Größe, längste Zeile (Byte), Zeit je 2-MiB-Schritt (Median, Maximum, ms), Spitzenspeicher des Prototyps (`/usr/bin/time -l`, maximum resident set size), Zahl gefundener `task_started`/`task_complete`/`turn_aborted`/`turn_context`. Vor jeder Zeitmessung prüfen, dass kein `swift-build` und kein `swift-frontend` läuft (`pgrep`), sonst alle 60 s erneut, höchstens 10 min; die Lastzahl aus `uptime` neben jede Messreihe schreiben. Scheitert `swiftc` oder das Ausführen im Sandkasten, ist das Urteil „im Sandkasten nicht messbar“, nicht „geht nicht“.
  (d) Nur die **Namen** der Umgebungsvariablen mit Präfix `SOLO`, `HEADROOM` oder `CLAUDE`: (1) deines eigenen Prozesses: `env | cut -d= -f1 | grep -E '^(SOLO|HEADROOM|CLAUDE)' | sort -u`; (2) des agy-Prozesses aus (b), falls einer läuft: `ps -Eww -o command= -p <pid> | tr ' ' '\n' | grep -oE '^(SOLO|HEADROOM|CLAUDE)[A-Za-z0-9_]*=' | sort -u`. Nie Werte ausgeben.
  `## Tor`: eine Zeile `agy: Stufe A` (nur wenn (b) Wachstum während des Laufs **und** eine eindeutige Zuordnung belegt) sonst `agy: Stufe B`; lief während (b) kein agy-Prozess: `agy: nicht gemessen`; eine Zeile `[B3] in Swift: geht` / `[B3] in Swift: geht nicht` / `[B3]: im Sandkasten nicht messbar`; eine Zeile mit dem gemessenen Nachlauf des agy-Transkripts in s (oder „nicht gemessen“).
Testbefehl: test -s docs/architektur/messung-mu2b.md && grep -q '^## Tor' docs/architektur/messung-mu2b.md && echo OK
Testfälle: Ausgabe genau `OK`. (Kein `git status` im Test: K7-Karten laufen parallel und ändern `Sources/`/`Tests/`; der Chat prüft „K0 ändert nichts davon“ an der Dateiliste des Laufs im Prüfblatt.) Die Datei enthält `## (a)`, `## (b)`, `## (c)`, `## (d)`, `## Tor`; jede Messzeile nennt Wert und Einheit; jedes Urteil steht als eigener Satz „Urteil: …“. Kein Pfad enthält eine Sitzungs-ID oder UUID (schreibe `rollout-<Zeit>-<id>.jsonl`, `brain/<UUID>/…`).
Umfang: neu nur `docs/architektur/messung-mu2b.md`. Prototypen und Rohausgaben nur unter `/tmp/headroom-k0/` (dort liegen lassen, nichts davon ins Repo).
Verboten: Dateien unter `Sources/`, `Tests/`, `Package.swift` und andere Dateien unter `docs/` ändern; Inhalte von Sitzungsdateien unter `~/.codex` und `~/.gemini` ausgeben, kopieren oder in die Messdatei schreiben (nur Größen, Zeiten, Zählungen, Feldnamen, ja/nein); volle Pfade mit IDs/UUIDs ausgeben; Umgebungswerte ausgeben; in `~/.codex`, `~/.gemini` oder `~/.claude` schreiben; `~/.claude/solo-daten` lesen; Prozesse starten (außer den eigenen Prototypen und den genannten Werkzeugen) oder beenden; Netzwerk; commit. Bei einer Frage, die nur der Nutzer beantworten kann: nicht raten, als „offen“ in die Datei schreiben.
Material: docs/architektur/verlauf-codex-agy-konzept.md, docs/architektur/messung-mu2.md, Sources/Headroom/TranscriptScan.swift, Sources/Headroom/TranscriptHistory.swift

---

## K7a-1 – Texte und reine Regeln des Feinschliffs (Sol low)

- **Ziel:** Unterzeile in drei Fassungen ohne „—“, Summenzeile in drei Fassungen, Kopfzeile ohne Nullen, Punkt-Ton und Legenden-Töne als reine
  Funktionen. Warum: Die Ansicht (K7a-2) wählt nur noch aus; alle Regeln sind ohne Oberfläche testbar.
- **Ausführer:** Sol low (Codex), `--klasse sol --stufe low` (Konzept §8: Texte vorher Sol low).
- **Abnahme (Chat):** Testbefehl selbst laufen lassen; Diff-Stichprobe `AgentsLayout.details` gegen die Regeln; `AgentsPolishTests` lesen
  (die 16 Testnamen unten vorhanden). Danach `zweitblick` beim Review-Punkt.
- **Fertig wenn:** `swift test` → `Executed <n> tests, with 13 tests skipped and 0 failures` (n = 742 + neue Tests); die Tests unten stehen in
  `Tests/HeadroomTests/AgentsPolishTests.swift` und waren vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Reine Text- und Ton-Regeln für den Feinschliff der Agenten-Ansicht nach Konzept [D1], [D2], [D3], [D4], [D5], [D6] bauen, genau mit den Namen aus Abschnitt „Vertrag“ (K7a-1) der Kartendatei. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  [D2] `details(chat, cores:, sinceMinutes:, expanded:)` liefert genau 3 Fassungen aus diesen Teilen: M1 = `ModelName.text(chat.model)` („Sonnet 5.5 · medium“ bzw. „Sonnet 5.5“); M2 = erstes Wort von `chat.model?.model` plus „ · <Stufe>“ wenn Stufe da („Sonnet · medium“); A = `chat.activity?.text`, `emphasized = true` genau bei `.waitingForUser` und `.asking` (bewusste Erweiterung von Konzept [D6], das nur „Waiting for you“ nennt: beide verlangen den Nutzer); C = `Share.label(child)` wenn `Share.percent(cpuPercent: chat.childCPUPercent, cores:) >= 5` **und A vorhanden ist** (wie heute: Kind-Last nur zusammen mit einer Tätigkeit; als eigener Teil); N = „1 agent working“/„n agents working“ nur wenn `!expanded && chat.workingAgents > 0`; S = `sinceText(minutes: sinceMinutes)`. Fassung 1 = [M1, A, C, N, S], Fassung 2 = [M2, A, C, N, S], Fassung 3 = [M2, A]; fehlende Teile entfallen, nie ein Platzhalter „—“. `.leftRunning`: alle drei Fassungen = [„Left running · no chat attached“]. Alle Teile fehlen → leere Fassung `[]`. `detail(...)` = Fassung 1 mit „ · “ verbunden (leer → „“); der neue Parameter `expanded` hat den Vorgabewert `false`, damit bestehende Aufrufe gleich bleiben.
  [D3] `HistoryText.summaryLines(summary)` liefert genau 3 Texte. Modelle wie in `summaryLine` je Alias zusammengezählt, Reihenfolge des ersten Auftretens, nur Sekunden > 0. Minutenzahl m(s) = „<1“ unter 60 s, sonst `Int((s / 60).rounded())` (auch über 60 min nur Minuten). Fassung 1 = `summaryLine(summary)`. Fassung 2 = alle Modelle als „<Name> <m>“ mit „ · “ verbunden und einmal „ min“ hinter dem letzten Modell, dann „delegated <duration>“ wenn > 0, dann „waited <duration>“ wenn > 0; „paused“ entfällt. Fassung 3 = die zwei Modelle mit den meisten Sekunden (Gleichstand: früheres Auftreten), in der Reihenfolge ihres Auftretens, Schreibweise wie Fassung 2, dann „waited <duration>“ wenn > 0. Ist Fassung 2 oder 3 leer, gilt dort Fassung 1. `<duration>` = `HistoryText.duration`.
  [D5] `AgentsCount.text`: chats > 0 und agents > 0 → „<n> chat(s) · <m> agent(s) working“; chats > 0 und agents == 0 → „<n> chat(s) working“; chats == 0 und agents > 0 → „<m> agent(s) working“; waiting > 0 → zusätzlich „<k> waiting for you“ (mit „ · “ angehängt bzw. allein); alles 0 → „No agents working“. Singular „1 chat“, „1 agent“.
  [D1] `chatDot(chat)`: `.leftRunning` bei `kind == .leftRunning`; `.working(tone)` wenn `status == .busy || (status == nil && activity != nil)`; sonst `.waiting` bei `activity` `.waitingForUser`/`.asking`; sonst `.idle` (gleiche Reihenfolge wie `AgentChatRow.dotState` heute). Ton: `.chat(.claude)` und `ModelAlias.of(display: chat.model?.model)` ist `.fable`, `.opus`, `.sonnet` oder `.haiku` → `.model(alias)`, sonst `.tool(.claude)`; `.chat(.codex)` → `.tool(.codex)`; `.chat(.agy)` → `.tool(.agy)`. `remoteDot(agent)`: `status == "busy"` → `.working(tone)` mit Werkzeug `AgentTool(rawValue: agent.tool) ?? .codex`; bei `.claude` und `ModelAlias.of(display: ModelName.display(agent.model))` in den vier Familien → `.model(alias)`, sonst `.tool(werkzeug)`; `"waiting"` → `.waiting`; sonst `.idle`.
  [D4] `legendTones(rows:, chats:, now:)` → Teilmenge von [.fable, .opus, .sonnet, .haiku, .other] in genau dieser Reihenfolge. Ein Ton ist da, wenn (1) eine Zeile `.chat(c)` mit `chatDot(c) == .working(.model(m))` vorkommt (m), oder (2) zu einer Zeile `.timeline(chatID)` der Chat in `chats` mit `history != nil` existiert, `now != nil` ist und in `HistoryRules.phases(history, live: HistoryRules.live(for: chat), agentsRunning: chat.workingAgents > 0, now: now)` ein Abschnitt mit Zustand `.working`, `.delegated` oder `.waiting` liegt (`phase.model ?? .other`), oder (3) unter denselben Bedingungen wie (2) (Chat mit `history != nil`, `now != nil`) eine Bahn in `history.lanes` das Fenster [now − 3600 s, now] schneidet (`lane.model ?? .other`; nur solche Bahnen zeichnet `drawLane`). Werkzeugtöne (Claude-Orange, Codex, agy) zählen in dieser Karte nicht. `.remote`-Zeilen mit `remoteDot == .working(.model(m))` zählen wie (1).
Testbefehl: swift test --filter "AgentsPolishTests|AgentsLayoutTests|AgentsCountTests|HistoryRulesTests|RunCountTests|AgentSinceTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/AgentsPolishTests.swift: testDetailThreeVariants (Sonnet 5.5 · medium, Editing, since 12, expanded → „Sonnet 5.5 · medium · Editing · for 12 min“ / „Sonnet · medium · Editing · for 12 min“ / „Sonnet · medium · Editing“); testDetailAgentsOnlyWhenCollapsed (2 laufende Agenten: zugeklappt Fassung 1 „Sonnet 5.5 · medium · Editing · 2 agents working · for 12 min“, aufgeklappt ohne Zähler); testDetailNoPlaceholder (Codex ohne Modell und Tätigkeit, runCount 1 → „1 agent working“; ganz ohne → `detail == ""`, alle Fassungen leer); testDetailWaitingEmphasized (waitingForUser → Teil „Waiting for you“ hervorgehoben, asking → „Asks you“ hervorgehoben, editing → kein Teil hervorgehoben); testDetailChildShareOnlyInFirstTwo („5 %“ in Fassung 1 und 2, nicht in 3); testDetailLeftRunning; testDetailModelWithoutEffort („Opus 5.5“ ohne Stufe → Fassung 2 beginnt mit „Opus“); testSummaryLinesThreeVariants (Fable 9 min, Opus 26 min, Sonnet 12 min, waited 8 min, paused 5 min → „Fable 9 min · Opus 26 min · Sonnet 12 min · waited for you 8 min · paused 5 min“ / „Fable 9 · Opus 26 · Sonnet 12 min · waited 8 min“ / „Opus 26 · Sonnet 12 min · waited 8 min“); testSummaryLinesDelegatedKept („delegated 4 min“ in Fassung 2, nicht in 3); testSummaryLinesTopTwoInAppearanceOrder (Haiku 3, Opus 26, Sonnet 12 → Fassung 3 „Opus 26 · Sonnet 12 min“); testSummaryLinesShortAndLong (Opus 30 s, Sonnet 75 min → Fassung 2 „Opus <1 · Sonnet 75 min“); testSummaryLinesEmptyAndPausedOnly (leer → dreimal „No activity in the last hour“; nur paused 5 min → dreimal „paused 5 min“); testHeaderTextDropsZeros ((0,3,0) „3 agents working“, (0,0,0) „No agents working“, (2,0,0) „2 chats working“, (1,0,0) „1 chat working“, (0,0,1) „1 waiting for you“, (1,1,1) „1 chat · 1 agent working · 1 waiting for you“); testChatDotTone (Claude busy „Opus 5.5“ → .working(.model(.opus)); Claude busy ohne Modell → .working(.tool(.claude)); Claude busy „Foo 1“ → .working(.tool(.claude)); Codex status nil mit Tätigkeit → .working(.tool(.codex)); agy → .tool(.agy); wartend → .waiting; idle → .idle; left running → .leftRunning); testRemoteDotTone (claude busy „opus“ → .model(.opus); codex busy → .tool(.codex); unbekanntes Werkzeug busy → .tool(.codex); „waiting“ → .waiting; nil → .idle); testLegendTonesOnlyVisible (Zeile Fable-Chat busy + Zeile `.timeline` eines Chats mit Opus working, Sonnet paused, Haiku waiting und einer Bahn ohne Modell → [.fable, .opus, .haiku, .other]; mit now nil → [.fable]; idle Opus-Chat allein → []). Bestehende Erwartungen anpassen, nur diese: AgentsLayoutTests `testDetailModelActivityAgents` („—“ → „“) und `testDetailChildLoad` („—“ → „“); RunCountTests `testDetailCountsRunsAsAgents` („— · 2 agents working“ → „2 agents working“, „— · 1 agent working“ → „1 agent working“, „—“ → „“) und `testUnfoldedRunRowUnchanged` („— · 2 agents working“ → „2 agents working“); AgentsCountTests `testTextOmitsWaitingAtZero` ((0,0,0) → „No agents working“, (0,0,1) → „1 waiting for you“).
Umfang: ändern Sources/Headroom/AgentsLayout.swift (`detail` umbauen, neue Funktionen und Typen nach Vertrag), Sources/Headroom/HistoryRules.swift (nur `enum HistoryText`: `summaryLines` dazu), Sources/Headroom/AgentsCount.swift (nur `AgentsCount.text`); neu Tests/HeadroomTests/AgentsPolishTests.swift; in Tests/HeadroomTests/AgentsLayoutTests.swift, RunCountTests.swift, AgentsCountTests.swift nur die genannten Erwartungen.
Verboten: Ansichtsdateien (`AgentsView.swift`, `AgentsHistoryView.swift`, `SnapshotTests.swift`) ändern; `summaryLine`, `agentDetail`, `pastAgentDetail`, `HistoryText.phaseHeader`, `AgentsCounting.header`, `AIItemImage` ändern; andere Tests ändern oder löschen; SwiftUI in `AgentsLayout.swift` importieren oder `Color` verwenden; neue Dateien außer der Testdatei; commit. Widerspricht ein Testfall einer Regel (nicht gleichzeitig erfüllbar): nicht wählen, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md, docs/architektur/verlauf-codex-agy-konzept.md, Sources/Headroom/AgentsLayout.swift, Sources/Headroom/AgentsCount.swift, Sources/Headroom/HistoryRules.swift, Sources/Headroom/AgentWork.swift, Sources/Headroom/AgentClassifier.swift, Sources/Headroom/AgentTranscript.swift, Sources/HeadroomQueryCore/QueryDecode.swift, Tests/HeadroomTests/AgentsLayoutTests.swift, Tests/HeadroomTests/RunCountTests.swift, Tests/HeadroomTests/AgentsCountTests.swift, Tests/HeadroomTests/HistoryRulesTests.swift

---

## K7a-2 – Ansicht: Punkt = Modell, nichts abgeschnitten, Legende mit „effort“, Balken ohne Schrift

- **Ziel:** Die Regeln aus K7a-1 in der Ansicht zeigen ([D1] Chat- und Fernpunkt, [D2], [D3], [D4], [D6], [D8]). Warum: Leseregel „mit welchem
  Modell“ ohne Maus; heute schneiden Unterzeile und Summe ab, und der Balken wiederholt als Schrift, was Farbe und Höhe sagen.
- **Ausführer:** `oberflaeche` sonnet high (Rollenkopf; Gestaltung steht vollständig in der Karte).
- **Abnahme (Chat):** `agents-waiting.png`, `history-board.png`, `history-bubble.png`, `agents-tabs-all.png` ansehen (kein „…“ in Unterzeile
  und Summenzeile, keine Schrift im Balken, Legende nur mit vorhandenen Tönen und Treppe „effort“, „Waiting for you“ heller); Höhenvergleich unten
  leer. Danach Sol `pruefen` beim Review-Punkt.
- **Dateien:** geändert `Sources/Headroom/AgentsView.swift` (nur Anker: `AgentsDashboard` – `showsLegend`/`body` für die Töne der Legende;
  `AgentsLegend`; `AgentChatRow` – `dotState`, Unterzeile; `RemoteAgentChatRow` – `dot`), `Sources/Headroom/AgentsHistoryView.swift` (Kommentar
  an `HistoryPalette`, `HistoryPalette.label(on:)` entfernen, `HistoryGeometry.labelWidth` und `AgentsTimelineRow.label(_:_:bar:)` samt Aufruf
  in `drawPhase` entfernen, `AgentsSummaryRow.body` Zeile 2), `Tests/HeadroomTests/SnapshotTests.swift` (neuer Test `testRenderWaiting`).
  **Nicht anfassen:** `AgentsLayout.swift`, `HistoryRules.swift`, `AgentsCount.swift` (Regeln stehen fest), `AgentSubRow`, `AgentPastRow`
  (Agentenpunkte sind K6), `AgentHostSectionView`, Reiterleiste, `AgentStatusDot` selbst.
- **Vorbild:** bestehende `ViewThatFits`-Verwendung in `AgentsLegend.body`; Snapshot-Test `testRenderAgentSince` (Aufbau der Chats, `render`).
- **Lesepaket:** diese Kartendatei (Regeln, Vertrag, K7a-1); Konzept §4 [D1]–[D8]; `Sources/Headroom/AgentsLayout.swift` (nur die in K7a-1
  neuen Typen und Funktionen, Suche nach `DetailPart`, `ChatDot`, `legendTones`); `Sources/Headroom/AgentsView.swift` Bereiche `AgentStatusDot`
  (ab `struct AgentStatusDot`, ~45 Zeilen), `AgentsDashboard` bis Ende `body` (~75 Zeilen), `AgentsLegend` bis Ende `AgentToolColor` (~75 Zeilen),
  `AgentChatRow` (~150 Zeilen), `RemoteAgentChatRow` (~45 Zeilen); `Sources/Headroom/AgentsHistoryView.swift` Zeilen 1–95 und 160–335;
  `Tests/HeadroomTests/SnapshotTests.swift` Bereiche `render(_:name:into:)` und `testRenderAgentSince`. Sonst nichts.
- **Fest (Aussehen):**
  - **[D1] Punkt:** `AgentChatRow.dotState` und `RemoteAgentChatRow.dot` bilden `AgentsLayout.chatDot`/`remoteDot` ab: `.working(.model(m))` →
    `.working(HistoryPalette.color(m))`; `.working(.tool(t))` → `.working(AgentToolColor.color(for: .chat(t)) ?? Nebula.body)`; `.waiting`,
    `.idle`, `.leftRunning` wie heute. Pille, Speicherbalken (`MetricColumn tint`) und Fern-`tint` behalten die Werkzeugfarbe.
  - **[D2]+[D6] Unterzeile der Chatzeile:** `ViewThatFits(in: .horizontal)` über die drei Fassungen aus
    `AgentsLayout.details(chat, cores: section.cores, sinceMinutes: sinceMinutes, expanded: expanded)`; jede Fassung ein `Text`, zusammengesetzt aus
    den Teilen mit `Text(" · ")` dazwischen; Teile mit `emphasized` in `Nebula.ink`, alle anderen und die Trenner in `Nebula.mute`; Schrift
    `.system(size: 10).monospacedDigit()`, `lineLimit(1)`; die letzte Fassung behält `.truncationMode(.tail)` als Rückfall. Leere Fassung → leerer
    `Text("")` (Zeilenhöhe bleibt). Punkt bleibt bei „wartet“ grau gefüllt, kein Pulsieren.
  - **[D3] Summenzeile** (`AgentsSummaryRow`, Zeile 2, nur wenn **kein** Hover-Text gezeigt wird und `summary != nil`): `ViewThatFits(in: .horizontal)`
    über `HistoryText.summaryLines(historySummary)`; Schrift, Farbe, Höhe 14, `lineLimit(1)` wie heute. Hover-Texte und „Reading the last hour…“
    unverändert.
  - **[D8] Balken:** keine Schrift mehr im Streifen; `HistoryGeometry.labelWidth`, `label(_:_:bar:)` und `HistoryPalette.label(on:)` entfallen.
    Kommentar an `HistoryPalette` letzte Zeile ersetzen durch: „Die Stufe bleibt ohne Farbe lesbar: Balkenhöhe (Legende „effort“), genau in der
    Unterzeile, den Agentenzeilen und unter der Maus.“ Die übrigen Kommentarzeilen bleiben (Berichtigung der Werkzeugfarben-Zeile ist K6).
  - **[D4] Legende:** `AgentsLegend(tones: [ModelAlias])`; `AgentsDashboard` berechnet die Töne mit `AgentsLayout.legendTones(rows:chats:now: historyNow)`
    über dieselben Zeilen, die `showsLegend` heute prüft (Reiter `All`: `combined.rows`; sonst je aktivem lokalem Abschnitt `AgentsLayout.rows(...)`,
    Töne vereinigt, Reihenfolge der Funktion), `chats` = alle lokalen Chats der Abschnitte. Sichtbar bleibt sie unter derselben Bedingung wie heute.
    Aufbau links nach rechts: Töne (je Kreis 6 pt im Ton + Name `ModelAlias.display`, 3 pt Abstand, 7 pt zwischen Tönen – wie heute); dann
    `Spacer(minLength: 8)`; dann Treppe: `HStack(alignment: .bottom, spacing: 1)` aus vier Rechtecken 3 pt breit, 2/4/6/8 pt hoch, Eckradius 0,5,
    `Nebula.mute`, danach 3 pt Abstand und Text „effort“; dann 8 pt Abstand und die heutigen Formen „main chat“/„agents“. Drei Fassungen in
    `ViewThatFits(in: .horizontal)`: (1) Töne + Treppe + Formen, (2) Töne + Treppe, (3) nur Töne. Schrift 9 pt `Nebula.mute`, `fixedSize`,
    Höhe `AgentsLayout.legendHeight` (14), Rand 6 pt wie heute. Keine Töne → Treppe und Formen stehen allein. Bedienhilfe-Text:
    „Colour is the model. Bar height is the effort. Wide bar main chat, thin lines agents.“
  - **[D5]** braucht keine Ansichtsänderung (`count.text` kommt aus K7a-1).
- **Testbefehl:** `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b swift test --filter SnapshotTests`,
  danach `swift test`; Höhenvergleich:
  `for f in /tmp/headroom-mu2b-base/*.png; do n=$(basename "$f"); a=$(sips -g pixelHeight "$f" | tail -1); b=$(sips -g pixelHeight "/tmp/headroom-mu2b/$n" | tail -1); [ "$a" = "$b" ] || echo "$n: $a -> $b"; done`
- **Testfälle:** neu `testRenderWaiting` → `agents-waiting.png` (Blase, `AgentsDashboard` mit lokalem Abschnitt wie `testRenderAgentSince`,
  Reserve 4): (1) Claude-Hauptchat busy, Titel „Plan the cards for the polish milestone“, Modell „Sonnet 5.5“/medium, Tätigkeit `.editing`,
  `runningAgents = 2`, zugeklappt, `sinceMinutes` 12; (2) Claude idle, `.waitingForUser`, „Opus 5.5“/xhigh, `sinceMinutes` 8; (3) Claude busy
  „Haiku 4.5“/low, `.reading`; (4) Codex, `status nil`, Tätigkeit `.testing`. Gruppen passend (working/waiting).
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures` (ab K7a-2: `testRenderWaiting` ist ein Snapshot-Test mit XCTSkip) (Zahl der Tests wie nach K7a-1); Snapshot-Lauf ohne Fehler; der
  Höhenvergleich gibt **nichts** aus (neue Datei `agents-waiting.png` hat keine Basis und zählt nicht); in `agents-waiting.png` sind die Punkte
  von (1) Sonnet-Ton, (3) Haiku-Ton, (4) Codex-Grün, (2) grau, „Waiting for you“ heller als der Rest der Zeile, kein „…“ in einer Unterzeile;
  `history-board.png` ohne Schrift im Balken, Summenzeile ohne „…“, Legende mit Fable, Opus, Sonnet, Haiku (und Other nur, wenn eine Bahn ohne
  Modell da ist) und der Treppe.
- **Grenzen:** keine neue Höhe, kein neuer Zustand, keine Änderung an Regeln oder Texten in `AgentsLayout`/`HistoryText`. **Stoppsignal:** Passt
  eine Fassung der Legende oder der Unterzeile nur mit geänderten Maßen oder Schriftgrößen, oder ändert sich eine Fensterhöhe im Vergleich –
  nicht Maße ändern, nicht raten, melden.
- **Regeln:** Abschnitt „Regeln für alle Karten“ oben gilt wörtlich. **Größe:** 3 Dateien, ≈ 35 Aufrufe.

---

## K7b-1 – Layout-Regeln: Rechner als Überschrift, Reserve, Fernzeilen-Text, Blockteile (Sol medium)

- **Ziel:** Reiter `All` je Rechner gruppiert ([D10]) als reine Regel samt Reserve, „n working“ je Rechner und Fernzeilen-Text; dazu die Lage
  jeder Zeile im Block ihres Chats ([D9]). Warum: Leseregel „auf welchem Rechner“ und „zu welchem Chat“; die Höhe muss ohne Springen stimmen.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl selbst; Diff-Stichprobe `allRows` (Auswahl über die globale Reihenfolge, Ausgabe je Rechner) und `visibleRows`
  (`.all` ohne „+1“); `AgentsView.swift`-Diff nur an den drei genannten Stellen. Danach `zweitblick` beim Review-Punkt.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures` (ab K7a-2: `testRenderWaiting` ist ein Snapshot-Test mit XCTSkip); die 12 Tests unten stehen in `Tests/HeadroomTests/AgentsGroupedTests.swift`
  und waren vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Regeln für Konzept [D10] und [D9] in `AgentsLayout` bauen, genau mit den Namen aus Abschnitt „Vertrag“ (K7b-1) der Kartendatei. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  `allRows(local:groups:remote:hosts:frozen:expanded:limit:)`: (1) Reihenfolge `ordered` aller Chatzeilen (lokale `.chat` und `.remote`) genau wie heute bilden (gleicher Schlüssel, gleiche Festhalte-Regel `frozen`). (2) Ausgewählt sind die ersten `limit` Einträge von `ordered`; der Rest ist verborgen. (3) Ausgabe je Rechner in der Folge „local“, dann `hosts`, dann Fern-Aliase aus `remote`, die nicht in `hosts` stehen (in Reihenfolge ihres ersten Auftretens): zuerst `.host(<id>)`, dann die ausgewählten Zeilen dieses Rechners in der Reihenfolge von `ordered` (lokale Chats wie heute über `rows([chat], groups:, expanded:, frozen: nil)` mit ihren Unterzeilen), dann `.more(chatID: "host:<id>", count: n)`, wenn n > 0 Zeilen dieses Rechners verborgen sind. Ein Rechner ohne Zeilen bekommt nur `.host`. (4) `more` = Summe der verborgenen Chatzeilen. Überschriften, Unterzeilen und „more“-Zeilen zählen nicht gegen `limit`.
  `visibleRows(tab: .all, …)` mit Fernrechnern: `hosts` = `remoteStates.map(\.alias)` (alle, auch offline/unbekannt; deren Fernzeilen bleiben wie heute leer); Ergebnis `max(1, allRows(...).rows.count)` (kein „+1“ mehr für `more`). Ohne Fernrechner bleibt der Reiter-lose Weg unverändert.
  `hostWorking(local:remote:)` = `AgentsCounting.header(local:, groups: [:], remote:)` → `chats + agents`.
  `remoteDetail(agent)` = [`ModelName.display(agent.model)`, `ModelName.effort(agent.effort)`, „1 agent working“/„n agents working“ wenn `subagents > 0`] ohne fehlende Teile, mit „ · “ verbunden; alles leer → „“.
  `blockParts(rows)`: für jede Zeile ein `ChatBlock`. `.chat(c)`: `.top`, wenn die nächste Zeile eine Unterzeile von `c.id` ist (`.agent`, `.more`, `.timeline`, `.summary`, `.pastAgent`, `.earlier` mit `chatID == c.id`), sonst `.single`; `dashed = (c.role == .main)`. Unterzeile direkt nach ihrem Chat oder nach einer Unterzeile desselben Chats: `.middle`, die letzte davon `.bottom`; `dashed` wie ihr Chat. `.remote` → `.single`, `dashed false`. `.host` und jede Zeile ohne vorausgehenden eigenen Chat (z. B. `.more(chatID: "host:…")`) → `.none`, `dashed false`.
  Nötige kleine Änderungen in `Sources/Headroom/AgentsView.swift`, nur diese drei: in `AgentsDashboard.combined` den neuen Parameter `hosts: hosts` übergeben; in `AgentHostSectionView.body` im `switch row` den Fall `.host` als `Color.clear.frame(height: Self.rowHeight)` (Platzhalter für K7b-2); in `AgentHostSectionView.body` die Zeile `if more > 0 { AgentMoreRow(count: more) }` entfernen und in `used` den Summanden `(more > 0 ? 1 : 0)` streichen (die „more“-Zeilen stehen jetzt in `rows`).
Testbefehl: swift test --filter "AgentsGroupedTests|KeepExpandedTests|AgentsVisibleRowsTests|RemoteAgentsLayoutTests|AgentsReserveTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/AgentsGroupedTests.swift: testAllGroupsByHostInOrder (2 lokale Chats, Fernzeilen „mbp“ und „studio“, hosts ["studio", "mbp"] → .host("local"), lokale Chats, .host("studio"), …, .host("mbp"), …); testOrderInsideHostUnchanged (arbeitet, wartet, idle, left running innerhalb eines Rechners); testLimitCountsChatRowsOnly (limit 8, 10 lokale idle + 3 Fern busy → alle 3 Fernzeilen sichtbar, 5 lokale sichtbar, `.more(chatID: "host:local", count: 5)`, more == 5; Überschriften zählen nicht); testMorePerHost (verborgene Zeilen auf zwei Rechnern → je eine „more“-Zeile am Ende ihres Rechners); testEmptyHostOnlyHeader (Alias in hosts ohne Zeilen → nur .host); testUnknownRemoteHostAppended (Fernzeile mit Alias nicht in hosts → eigene Gruppe am Ende); testExpandedChildrenStayUnderChat (aufgeklappter lokaler Hauptchat: .timeline, .summary direkt nach seinem Chat in der Gruppe „local“); testFrozenOrderInsideGroups (frozen hält lokale Reihenfolge, Gruppen bleiben); testVisibleRowsAllCountsHeaders (zwei Fernrechner, einer offline → Überschrift des offline-Rechners zählt; Ergebnis == allRows(...).rows.count); testHostWorking (je Rechner ein eigener Aufruf: lokal 1 busy Chat mit 2 laufenden Agenten → 3; fern 1 busy Zeile mit `subagents` 1 → 2; ohne Arbeit → 0); testRemoteDetailText ((„opus“, „high“, 2) → „Opus · high · 2 agents working“; (nil, nil, 0) → „“; („gpt-6.1-sol“, „xhigh“, 1) → „xhigh · 1 agent working“; Stufe „ultra“ → entfällt); testBlockParts (zugeklappter Hauptchat → .single dashed; aufgeklappter Hauptchat mit .timeline, .summary, zwei .agent, .earlier → .top, .middle ×4, .bottom, alle dashed; aufgeklappter Nicht-Hauptchat mit Agent → .top/.bottom ohne dashed; .remote → .single; .host → .none; .more(chatID: "host:local") → .none). Bestehende Erwartungen anpassen, nur an die neue Regel und den neuen Parameter `hosts:` (keinen Test löschen): KeepExpandedTests `testAllRowsIncludeExpandedAgents`, `testAllRowsLimitCountsOnlyChats`, `testRemoteRowsNeverExpand` und dort die `visibleRows(tab: .all…)`-Erwartung; AgentsVisibleRowsTests `testAllRowsLimitDefaultIsEight`, `testAllRowsBoardLimitForty` und die `visibleRows(tab: .all…)`-Erwartungen; RemoteAgentsLayoutTests `testAllMixesLocalAndRemote`, `testFrozenOnlyLocal`; außerdem KeepExpandedTests `testVisibleRowsAllCountsExpanded` (base 2 → 3), `testReserveGrowsInSameApplyAsKeepExpanded` (4 → 6, `limited` neu) und AgentsVisibleRowsTests `testEmptyReservesOneRow` (.all mit [state(0)]: 1 → 2). Jede geänderte Zahl im Testkommentar kurz begründen („+2 Überschriften“).
Umfang: ändern Sources/Headroom/AgentsLayout.swift (`enum AgentRow`, `allRows`, `visibleRows`, neue Funktionen und `ChatBlock` nach Vertrag), Sources/Headroom/AgentsView.swift (nur die drei genannten Stellen); neu Tests/HeadroomTests/AgentsGroupedTests.swift; in Tests/HeadroomTests/KeepExpandedTests.swift, AgentsVisibleRowsTests.swift, RemoteAgentsLayoutTests.swift nur die genannten Erwartungen und Aufrufe.
Verboten: weitere Änderungen in `AgentsView.swift` (Überschrift zeichnen, Rahmen, `AgentHostName` – das ist K7b-2); `AgentsHistoryView.swift`, `SnapshotTests.swift`, `MonitorModel.swift` ändern; `rows(_:groups:expanded:frozen:)`, `needed`, `slots`, `listHeight`, `AgentsReserve` und die in K7a-1 gebauten Funktionen ändern; `AgentsCounting` ändern; SwiftUI in `AgentsLayout.swift`; andere Tests ändern oder löschen; commit. Passt eine bestehende Erwartung nicht zur Regel und ist der Grund unklar: nicht raten, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md, docs/architektur/verlauf-codex-agy-konzept.md, Sources/Headroom/AgentsLayout.swift, Sources/Headroom/AgentsCount.swift, Sources/Headroom/AgentWork.swift, Sources/HeadroomQueryCore/QueryDecode.swift, Sources/Headroom/AgentsView.swift, Tests/HeadroomTests/KeepExpandedTests.swift, Tests/HeadroomTests/AgentsVisibleRowsTests.swift, Tests/HeadroomTests/RemoteAgentsLayoutTests.swift, Tests/HeadroomTests/AgentsReserveTests.swift

Hinweis für den Chat: `AgentsView.swift` hat 1 165 Zeilen; im Auftrag nur die Anker `AgentsDashboard.combined` und `AgentHostSectionView.body`
(ab `ScrollView(.vertical)` bis `.scrollIndicators`) nennen, Sol liest die Datei nicht ganz.

---

## K7b-2 – Ansicht: ein Rahmen je Chat, Rechner-Überschrift im Reiter `All`

- **Ziel:** [D9] Ein Chat mit allem, was zu ihm gehört, liegt auf einer Fläche mit einem Rahmen; [D10] im Reiter `All` steht über den Zeilen
  jedes Rechners seine Rechnerzeile, die Spalte mit dem Rechnernamen entfällt. Warum: Leseregel „zu welchem Chat“ und „auf welchem Rechner“.
- **Ausführer:** `oberflaeche` sonnet high (Rollenkopf; Gestaltung steht vollständig in der Karte).
- **Abnahme (Chat):** `history-board.png` (ein gestrichelter Rahmen um Chatzeile, Streifen, Summe und Agentenzeilen, keine Linie zwischen den
  Zeilen), `agents-tabs-all.png` und `agents-tabs-all-offline.png` (Überschriften This Mac, mbp; keine Namensspalte), `agents-keep-expanded-all.png`;
  Höhenvergleich. Danach Sol `pruefen`; dann die Bilder dem Nutzer zeigen (Übergabe Schritt 5), bevor K1 beginnt.
- **Dateien:** geändert `Sources/Headroom/AgentsView.swift` (Anker: `AgentHostSectionView` – `body`, `hostHeader`; `AgentChatRow` – `body`,
  Parameter `hostName`; `AgentSubRow` – `body`; `AgentHostName` entfernen; `RemoteAgentChatRow` – `detail`, `showsHost`, `body`; neue private
  Ansicht `ChatBlockBackground` und Form `ChatBlockEdge` vor `AgentMoreRow`), `Sources/Headroom/AgentsHistoryView.swift` (nur `AgentPastRow.body`
  Hintergrund), `Tests/HeadroomTests/SnapshotTests.swift` (`testRenderAgentsTabs`, `testRenderKeepExpandedAll`). **Nicht anfassen:**
  `AgentsLayout.swift` (Regeln stehen fest), Last-Block, Reiterleiste, Kopfzeile, Legende, `AgentsTimelineRow`, `AgentsSummaryRow`.
- **Vorbild:** heutiger gestrichelter Rahmen in `AgentChatRow.body` (`StrokeStyle(lineWidth: 1, dash: [3, 2])`, `Nebula.mute`, Radius 6) und
  `hostHeader` (Rechnerzeile der Einzelreiter).
- **Lesepaket:** diese Kartendatei (Regeln, Vertrag, K7b-1); Konzept §4 [D9], [D10]; `Sources/Headroom/AgentsLayout.swift` (Suche nach
  `ChatBlock`, `blockParts`, `hostWorking`, `remoteDetail`, `case host`); `Sources/Headroom/AgentsView.swift` Bereiche `AgentsDashboard` bis Ende
  `body`, `AgentHostSectionView` ganz (~300 Zeilen), `AgentChatRow.body` bis Ende `AgentMoreRow` (~100 Zeilen), `AgentHostName` und
  `RemoteAgentChatRow` (~55 Zeilen); `Sources/Headroom/AgentsHistoryView.swift` ab `struct AgentPastRow`; `Tests/HeadroomTests/SnapshotTests.swift`
  Bereiche `testRenderAgentsTabs`, `testRenderKeepExpandedAll`, `testRenderHistory`. Sonst nichts.
- **Fest (Aussehen):**
  - **[D9] Fläche und Rahmen:** In `AgentHostSectionView.body` bekommt jede Zeile von `rows` den Hintergrund
    `ChatBlockBackground(block: AgentsLayout.blockParts(rows)[i])`. Fläche `Color.white.opacity(0.04)`: `.single` = `RoundedRectangle(cornerRadius: 6,
    style: .continuous)`; `.top` = `UnevenRoundedRectangle` mit 6 pt oben links/rechts, unten 0; `.middle` = `Rectangle`; `.bottom` = 6 pt unten
    links/rechts, oben 0; `.none` = nichts. Ist `dashed`, darüber der Rahmen aus `ChatBlockEdge(part:)` (offener Pfad, um 0,5 pt eingerückt,
    `Nebula.mute`, `StrokeStyle(lineWidth: 1, dash: [3, 2])`): `.single` alle vier Seiten mit Radius 6; `.top` linke Seite, obere Kante mit beiden
    Ecken, rechte Seite, **keine** untere Kante; `.middle` nur linke und rechte Seite; `.bottom` linke Seite, untere Kante mit beiden Ecken, rechte
    Seite, **keine** obere Kante. Damit entfallen: Hintergrund und Rahmen in `AgentChatRow.body`, Hintergrund in `RemoteAgentChatRow.body`; in
    `AgentSubRow` und `AgentPastRow` wird der Hintergrund zu `Rectangle().fill(Color.white.opacity(highlighted ? 0.04 : 0))` (Hervorhebung
    unter dem Zeiger bleibt, Grundfläche kommt vom Block). Einzug, Zeilenhöhen, Reihenfolge unverändert; zugeklappt sieht jede Zeile aus wie heute.
  - **[D10] Überschriftzeile** (`case .host(let id)` im `switch row`, ersetzt den Platzhalter aus K7b-1): Höhe `AgentsLayout.rowHeight` (40);
    oben 6 pt frei, darunter die heutige Rechnerzeile (34 pt) für den Abschnitt mit dieser id aus `allSections` (`hostHeader` dafür zu
    `hostHeader(for: AgentHostSection, working: Int)` machen; die Einzelreiter rufen sie mit ihrem Abschnitt und `working: 0` auf und sehen aus
    wie heute). Ergänzung nur in der `All`-Überschrift: zwischen `Spacer` und Watt `Text("<n> working")`, 11 pt, `Nebula.body`, `monospacedDigit`,
    8 pt Abstand zum Watt-Wert, nur wenn n > 0; n = `AgentsLayout.hostWorking` mit den lokalen Chats bzw. den Fernzeilen dieses Rechners. Ab der
    zweiten Überschrift oben eine Haarlinie `Nebula.hair`, 1 pt, als Überlagerung (keine Höhe). Rechner ohne Daten (Abschnitt mit `notice`):
    Name in `Nebula.mute` statt `Nebula.ink`, statt Punkte/Werte der Hinweistext `section.notice`, 11 pt, `Nebula.mute`, `lineLimit(1)`,
    `.truncationMode(.tail)`; kein „working“.
  - **Reiter `All`, Rand oben:** Der heutige leere Block `Color.clear.frame(height: 34 + AgentsLayout.loadBlockHeight)` steht im Reiter `All`
    **unter** der Liste statt darüber (gleiche Gesamthöhe wie die Einzelreiter, die Liste beginnt direkt unter der Reiterleiste). Einzelreiter
    unverändert.
  - **Namensspalte:** `AgentHostName` entfällt samt Parameter `hostName` an `AgentChatRow` und `showsHost` an `RemoteAgentChatRow`; der Titel
    bekommt die Breite. Fernzeile Zeile 2 = `AgentsLayout.remoteDetail(row.agent)`.
- **Testbefehl:** `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b swift test --filter SnapshotTests`,
  danach `swift test`; Höhenvergleich wie in K7a-2.
- **Testfälle:** `testRenderAgentsTabs`: Gleichheit der Größe nur noch zwischen `agents-tabs-local`, `-mbp`, `-offline`; für `agents-tabs-all`
  gilt Höhe = Höhe der anderen + 2 × 40 (zwei Überschriften bei Reserve 6; Kommentar dazu); neu im selben Test `agents-tabs-all-offline.png`
  (Reiter `All` mit `offline`-Zustand: gedimmte Überschrift „mbp“ mit Hinweis). `testRenderKeepExpandedAll`: Erwartungen `visibleRows`/
  `reserve.rows` um die Überschriften erhöhen (heute 3, neu 3 + Zahl der Überschriften laut `allRows`), Höhenvergleich im Test bleibt.
  `testRenderAgentsBoard` (Reiter `All` mit mbp, Reserve 3): zwei Überschriften → 5 Zeilen, `agents-board.png` 80 pt höher als die Basis
  (Erwartung und Kommentar anpassen).
- **Fertig wenn:** Snapshot-Lauf und `swift test` → `with 14 tests skipped and 0 failures` (ab K7a-2: `testRenderWaiting` ist ein Snapshot-Test mit XCTSkip); der Höhenvergleich nennt nur `agents-tabs-all.png`,
  `agents-board.png` (Reiter `All` mit mbp: +2 × 40 pt) und `agents-keep-expanded-all.png` (neue Dateien ohne Basis zählen nicht); in `history-board.png` ist genau ein gestrichelter Rahmen um den
  aufgeklappten Hauptchat ohne Querlinie zwischen den Zeilen; in `agents-tabs-all.png` stehen „This Mac“ und „mbp“ als Überschriften mit
  Punkten und Werten, keine Spalte „Mac“/„mbp“ in den Zeilen, „1 working“ bzw. die richtige Zahl bei This Mac.
- **Grenzen:** keine Änderung an Regeln in `AgentsLayout`; keine neue Höhe außer den Überschriftzeilen. **Stoppsignal:** Ändert sich die Höhe
  eines anderen Snapshots als der beiden genannten, oder lässt sich der Rahmen nur mit Überlagerung über mehrere Zeilen bauen – nicht umbauen,
  nicht raten, melden.
- **Regeln:** Abschnitt „Regeln für alle Karten“ oben gilt wörtlich. **Größe:** 3 Dateien, ≈ 40 Aufrufe.

---

## Platzhalter (nicht ausgearbeitet)

- **K1–K6:** ausgearbeitet im Abschnitt „Zweite Welle“ unten (nach Tor K0: agy Stufe B, [B3] geht).
- **K8, K9, K10:** wie Konzept §8; K10 erst, wenn Solo `HEADROOM_TASK` setzt ([V3]).
- **K12 (neu, Nutzerwunsch 2026-11-17, noch nicht ausgearbeitet):** Codex-Läufe (`codex exec`) unter einem Claude-Chat und als eigene Zeile
  zeigen ihren Lastanteil wie Claude-Agenten: ein Wert = max(CPU-Anteil, GPU-Anteil), so berechnet, dass die Anteile aller Zeilen zusammen 100 %
  ergeben (wie heute bei Claude). Nutzer wörtlich: „wie viel Prozent er vom Usage braucht. CPU, GPU. Ich kann das auch zusammenfassen, immer das
  Größere von beiden nehmen“. Das Modell am Lauf zeigt bereits K1–K6. Vor dem Kartenschreiben am Code klären: woher heute der Anteil der
  Claude-Agenten kommt und warum er bei Codex-Läufen fehlt. Hinweis: Ein Codex-Lauf ist ein eigener Prozess (PID im `RunLedger`), CPU und
  Speicher sind also je Lauf messbar; die rechte Spalte der Lauf-Zeile (bei Chats: MB und Balken) ist heute leer und der Platz dafür.
  Reihenfolge: direkt nach K6-2, vor dem Commit der Welle nur, wenn der Nutzer es so will.

---

# Zweite Welle: K1–K6 (Codex- und agy-Läufe im Verlauf)

Quelle: Konzept §2–§3 ([B1]–[B14]), §4 [D1]/[D4] (Codex/agy-Teil), §5, §6, §8; Messung `messung-mu2b.md`, Tor: **agy: Stufe B**, **[B3] in Swift: geht**,
Nachlauf des agy-Transkripts nicht gemessen. Anker am Code HEAD `e39783d` plus Arbeitsbaum der ersten Welle (K7a-1 fertig) geprüft. K6 läuft erst nach
K7b-2; ihre Anker sind deshalb Typ- und Funktionsnamen, nie Zeilen. Nach Review S1 an HEAD `448a05e` (Welle 1 committet) nachgeschärft, siehe
Abschnitt „Review S1 eingearbeitet“ am Ende; Zählbasis dort: `swift test` → 772 Tests, 14 übersprungen, 0 Fehler.

## Entscheidungen dieser Welle (fest, nicht in den Karten neu verhandeln)

- **Entschieden (Hauptchat, 2026-11-17):** E-W1, E-W2, E-W3 gelten wie unten vorgeschlagen (E-W1 nach Konzept §10 „im Zweifel keine Datei“;
  Kennzeichen „interaktiv“ später zusammen mit K10; Teilen der Zustandsmaschine später als eigener Umbau). Vor dem Bau: Review S1 dieser Welle
  (`zweitblick` + Sol `pruefen`, 3 Risiko-Karten, 9 Karten).
- **E-W1 Mehrere offene Rollouts eines Prozesses** (Messung (a): Codex-Desktop-Prozesse halten 0 oder 4 Rollouts offen): Es zählt nur ein Prozess,
  bei dem **genau ein** Pfad die Prüfung [B8] besteht. Zwei oder mehr bestehende Pfade → „mehrdeutig“ → Lauf sofort „ohne Datei“ (Konzept §10
  „Im Zweifel keine Datei“; der Satz „genommen wird der erste Pfad“ in [B3] gilt damit nur für den eindeutigen Fall). Kein Treffer → nächster
  Abtastlauf, höchstens 8 Versuche ([B3]).
- **E-W2 Kennzeichen „interaktiv“ ([B6]):** Der Klassifizierer unterscheidet heute **nicht** zwischen `codex exec` und interaktivem Codex (die
  Zeilenart „codex exec“ in `AgentClassifier` steht für jeden Codex-Lauf; `LaunchEnvironment.parse` überspringt argv). Diese Welle baut die Regel
  [B6] in `RunTimelineBuilder` (Parameter `interactive`, getestet), der Sampler übergibt aber immer `false`: kein „wartet“ für Läufe. Quelle des
  Kennzeichens → Frage 2.
- **E-W3 Zustandsmaschine nicht teilen:** `RolloutScan` bekommt eine **eigene** Byte-Zustandsmaschine nach dem Muster von `TranscriptScan`
  (Abschrift der Grammatik: Rahmen, Zeichenkette, Escape, UTF-8, Zahl, Literal, Zeitstempel). `TranscriptScan.swift` und `TranscriptHistory.swift`
  bleiben unberührt. Grund: Die Feldwahl ist in `TranscriptScan` mit der Grammatik verflochten (`selected`, `endString`, `stringByte`); Teilen hieße
  den Claude-Pfad umbauen, den das Konzept unverändert verlangt. Abweichung von Konzept §7/§8 K2 → Frage 3.
- **E-W4 agy Stufe B** ([B5]): kein `AgyScan`, keine agy-Datei, `RunFileKind.agyTranscript` wird gebaut (K3, [B8] nennt beide), aber nirgends benutzt.
- **E-W5 Ende eines Laufs** ([B2]): Fehlt ein Prozess erstmals im Lauf zur Zeit t, gilt `end = t`; liegt das Ende des letzten Turns der Datei
  im Bereich `[lastSeen, t]`, gilt dieses Ende.
- **E-W6 Topf** (§5): Reihenfolge je Abtastlauf: (1) Lauf-Dateien mit höchstens 524 288 Byte, (2) Claude-Transkripte mit `2 097 152 − verbraucht(1)`,
  (3) Lauf-Dateien noch einmal mit dem Rest. Haben Lauf-Dateien nichts zu lesen, entfallen (1) und (3). Summe nie über `historyBytesPerRun`.
- **E-W7 Zeilentext** [B13]: Lauf-`SubagentInfo` heißt `type` = „codex“ bzw. „agy“, `description` = „run“ (bis K10). Zeile 2 ist der bestehende
  `AgentsLayout.agentDetail`/`pastAgentDetail`, mit „No activity“ statt „Working“, wenn das letzte Stück der Bahn `.stale` ist.

## Schnitt, Ausführer, Reihenfolge

| Karte | Inhalt | Ausführer | Risiko |
|---|---|---|---|
| K1 | [B10] Modellnamen, `SubagentInfo.tool`, `AgentRun`/`AgentLane` mit `tool`/`segments`, `RunTotal`, Ton der Bahn | Sol low (Codex) | nein |
| K2-1 | `RolloutScan` + `RunTimelineBuilder` ([B4], [B6]) | Sol medium (Codex) `--risiko` | ja (fremde Datei, Tests zuerst) |
| K3 | `OpenFiles` + `RunFile` + `RunFileProbe` ([B3], [B8], E-W1) | Sol medium (Codex) `--risiko` | ja (fremder Prozess, Tests zuerst) |
| K2-2 | `RolloutReader` (rückwärts/vorwärts am Deskriptor, Budget) | Sol medium (Codex) `--risiko` | ja (fremde Datei, Tests zuerst) |
| K4-1 | `RunLedger` rein ([B2], [B12]-Band, E-W5) | Sol medium (Codex) | nein |
| K4-2 | Sampler: Ledger fortschreiben, Datei suchen und lesen, Topf (E-W6), Bahnen, `pastAgents`, eigenständige Zeile | Sol medium (Codex) | nein |
| K5 | agy Stufe B: Bahn nur unter Claude-Chat | Sol medium (Codex) | nein |
| K6-1 | Ansichtsregeln: Zeilentext (E-W7), Agentenpunkt, Legenden-Töne mit Codex/agy, Hover [B14] samt Treffer nur auf Stücken, Band/Summe und Aufklappen der eigenständigen Zeile, Summe [B12], Farbprüfung [B11] | Sol low (Codex) | nein |
| K6-2 | Ansicht: Bahnen in Werkzeugfarbe mit Stücken, Punkte, Legende, eigenständige Zeile, drei Snapshots | `oberflaeche` sonnet high | nein |

```
K1 ─► K2-1 ─► K3 ─► K2-2 ─► K4-1 ─► K4-2 ─► K5 ─► (K7b-2 abgenommen) ─► K6-1 ─► K6-2 ─► K8
```
- **Fachlich** sind K2-x und K3 unabhängig (keine gemeinsame Datei; K3 braucht K1 nicht). **Gestartet** werden sie nacheinander: alle bauen im selben
  `.build`, nie zwei `swift build`/`swift test` gleichzeitig. K3 steht zwischen K2-1 und K2-2, damit der `zweitblick` von K2-1 parallel zu K3 laufen kann.
- K2-2 braucht `RunTimelineBuilder` (K2-1); K4-1 braucht K1, K2-2 (`RolloutCursor`) und K3 (`RunFileProbe`); K4-2 braucht alles davor; K5 braucht K4-2.
- K6-1/K6-2 ändern dieselben Dateien wie K7a/K7b: erst nach Abnahme von K7b-2. K1–K5 berühren keine Ansichtsdatei; K1–K5 dürfen laufen, während der
  Nutzer die K7-Bilder ansieht, aber nicht gleichzeitig mit einer K7-Karte (gemeinsames `.build`, `AgentsLayout.swift` in K6-1).
- **Zwischenstände:** nach jeder Karte `swift test` grün. Nach K4-2 tragen Codex-Läufe unter einem aufgeklappten Claude-Chat Bahnen (noch im
  Claude-Ton „Other“, weil die Ansicht `lane.tone` erst in K6-2 nutzt) und bleiben 60 min als beendete Zeilen; Zeilentext noch „codex exec / since …“.
  Nach K5 dasselbe für agy. Nach K6-2 ist alles nach Konzept.
- **Prüfer:** K2-1, K3, K2-2 (Risiko) → sofort `zweitblick` auf den Diff; K1, K4-1, K4-2, K5, K6-1 (Sol gebaut) → `zweitblick` beim Review-Punkt;
  K6-2 (`oberflaeche`) → Sol `pruefen`. 9 Karten mit Risiko-Karten: S1 `zweitblick` + Sol `pruefen`.

## Regeln für alle Karten dieser Welle (wörtlich in jeden Auftrag übernehmen)

- Alles aus „Regeln für alle Karten“ oben gilt (Englisch für Oberflächentexte, Kommentare Deutsch, Swift 5.9/macOS 14, keine Abhängigkeit, kein
  Netzwerk, kein `TimelineView`, kein neuer Timer, keine Animation, kein Springen, keine neue Farbe außer der in K6-1 berechneten, Testdaten erfunden,
  nicht committen, nur genannte Dateien, keinen Test löschen).
- **Lesen fremder Dateien:** nur die Felder aus [B4] (Tiefe 1 `timestamp`, `type`; Tiefe 2 `payload.type`, `payload.model`, `payload.effort`);
  je Wert höchstens 64 Byte; alles andere überspringen ohne Kopie; nie ein Wert, ein Pfad oder eine Zeile aus `~/.codex`/`~/.gemini` in Log,
  `print`, Socket, SSH, Tooltip oder Testausgabe. Kein Schreibzugriff, kein Sperren. Lesefehler jeder Art → „ohne Datei“, nie Absturz, nie
  Wiederholung im selben Abtastlauf. `~/.claude/solo-daten` nie lesen ([B7]).
- **Kein neuer Systemaufruf** außer in K3 (`proc_pidinfo`, `proc_pidfdinfo`, `open`, `fstat`, `fcntl(F_GETPATH)`, `realpath`, `close`) und den
  `pread`-Lesungen in K2-2.
- Leichtgewicht (§5): Dateien nur bei `keepReport` (Takt `.foreground`/`.pinned`), aufgeklappter Zeile; offene Dateien höchstens eines Laufs je
  Abtastlauf; Topf 2 MiB je Abtastlauf nach E-W6.
- Testbefehl immer zuerst gefiltert, dann ganz `swift test`; erwartete Kernzeile `with <k> tests skipped and 0 failures` (k = 14 nach K7b-2, bis
  K6-2 unverändert; Stand HEAD `448a05e`: `Executed 772 tests, with 14 tests skipped and 0 failures`; die Zahl „Executed“ wächst mit jeder Karte
  um ihre neuen Tests und wird nicht verglichen, nur `skipped`/`failures`).

## Vertrag (gilt für K1–K6; Namen genau so)

**K1, `Sources/Headroom/AgentWork.swift`:**
```swift
// ModelName.display zusätzlich (vor der claude-Regel), sonst unverändert:
//   "gpt-<v>-<f>"            v = 1–2 Ziffern, optional "." + 1–2 Ziffern; f = [a-z]{2,12}            → "F" (erster Buchstabe groß), z. B. "Sol"
//   "gemini-<n>-<f>[-<s>]"   n = 1–2 Ziffern; f = [a-z]{2,12}; s ∈ low|medium|high|xhigh|max          → "F", z. B. "Hydrogen"
static func trailingEffort(_ raw: String?) -> String?   // "gemini-…-<s>" → s, sonst nil (für K5/später; heute nur getestet)
struct SubagentInfo { …; var model: ModelInfo? = nil; var tool: AgentTool = .claude }   // tool neu, nach model
```
**K1, `Sources/Headroom/HistoryRules.swift`:**
```swift
struct LaneSegment: Equatable {
    enum State: Equatable { case working, waiting, stale }
    var start: TimeInterval
    var end: TimeInterval?          // nil = offen bis jetzt
    var state: State = .working
    var effort: Effort? = nil
    var model: String? = nil        // Anzeigename nach ModelName.display, nur für Summen [B12]
}
struct RunTotal: Equatable { let name: String; let seconds: TimeInterval }   // name = Modell-Anzeigename oder "Codex"/"agy"
// AgentRun: am Ende neu  var tool: AgentTool = .claude;  var segments: [LaneSegment] = []
// AgentLane: am Ende neu var tool: AgentTool = .claude;  var segments: [LaneSegment] = []
// ChatHistory: am Ende neu var runTotals: [RunTotal] = []
extension AgentLane { var tone: DotTone { get } }   // .claude → .model(model ?? .other); .codex → .tool(.codex); .agy → .tool(.agy)
```
**K2-1, `Sources/Headroom/RolloutScan.swift` (neu):**
```swift
struct RolloutRecord: Equatable {
    enum Kind: Equatable { case taskStarted, taskComplete, turnAborted, turnContext, other }
    var kind: Kind = .other
    var time: TimeInterval? = nil
    var model: String? = nil        // nur bei .turnContext: ModelName.display(Rohwert ≤ 64 Byte), sonst nil
    var effort: Effort? = nil       // nur bei .turnContext
    var offset: Int64 = 0           // Byte-Stelle des Zeilenanfangs
}
struct RolloutScan {
    static let maxValueBytes = 64, chunkBytes = 262_144
    init(startOffset: Int64, skipFirstPartial: Bool)
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (RolloutRecord) -> Void)
    private(set) var consumedOffset: Int64
}
struct RunTurn: Equatable { var start: TimeInterval; var end: TimeInterval?; var aborted = false; var model: String? = nil; var effort: Effort? = nil }
struct RunTimeline: Equatable { var turns: [RunTurn] = []; var lastLine: TimeInterval? = nil; static let maxTurns = 40 }
struct RunTimelineBuilder: Equatable {
    static let staleAfter: TimeInterval = 600, waitCap: TimeInterval = 300, startSlack: TimeInterval = 2
    init(processStart: TimeInterval, openAtFirstRecord: Bool = false)   // true: Lesen begann mitten in der Datei (Review S1 Nr. 7)
    mutating func add(_ record: RolloutRecord)
    var timeline: RunTimeline { get }
    func segments(now: TimeInterval, alive: Bool, end: TimeInterval?, interactive: Bool) -> [LaneSegment]
}
```
**K3, `Sources/ProcessCore/OpenFiles.swift` (neu) und `Sources/Headroom/RunFile.swift` (neu):**
```swift
public enum OpenFiles {
    public static let maxDescriptors = 4096
    /// Pfade der Vnode-fds in fd-Reihenfolge; nil, wenn die Listenabfrage scheitert; [] = gelesen, nichts offen.
    public static func vnodePaths(pid: pid_t) -> [String]?
}
enum RunFileKind: Equatable { case codexRollout, agyTranscript }
struct RunFileOpened { let descriptor: Int32; let identity: FileIdentity; let size: Int64 }   // Aufrufer schließt descriptor
enum RunFileMatch: Equatable { case found(String), none, ambiguous }
enum RunFile {
    static let maxPathBytes = 1024
    static func root(for kind: RunFileKind, home: String) -> String   // home + "/.codex/sessions" bzw. home + "/.gemini/antigravity-cli/brain"
    static func passesNameFilter(_ path: String, kind: RunFileKind) -> Bool
    static func open(_ path: String, kind: RunFileKind, root: String, uid: uid_t = getuid()) -> RunFileOpened?
    static func match(_ paths: [String], kind: RunFileKind, root: String, uid: uid_t = getuid()) -> RunFileMatch
}
struct RunFileProbe: Equatable {
    enum State: Equatable { case searching, found(String), withoutFile }
    static let maxAttempts = 8
    private(set) var attempts = 0
    private(set) var state: State = .searching
    mutating func record(_ match: RunFileMatch)
    mutating func giveUp()          // Lesefehler/Identitätswechsel ohne neue Datei → .withoutFile
}
```
**K2-2, `Sources/Headroom/RolloutHistory.swift` (neu):**
```swift
struct RolloutCursor: Equatable {
    let identity: FileIdentity
    var readOffset: Int64
    var builder: RunTimelineBuilder
    var loaded: Bool
    // weitere fileprivate Fortsetzungsstellen wie HistoryCursor, darunter `fileprivate var scanner: RolloutScan?`;
    // kein Lesepuffer; einziges Inhaltsbyte über den Aufruf hinaus: der feste ≤ 64-Byte-Puffer für `payload.model` im Scanner (Review S1 Nr. 5)
}
enum RolloutReader {
    static func build(descriptor: Int32, identity: FileIdentity, size: Int64, processStart: TimeInterval,
                      now: TimeInterval, budget: inout Int) -> RolloutCursor?
    static func advance(_ cursor: inout RolloutCursor, descriptor: Int32, identity: FileIdentity, size: Int64,
                        now: TimeInterval, budget: inout Int) -> TranscriptHistoryReader.Advance
}
```
**K4-1, `Sources/Headroom/RunLedger.swift` (neu):**
```swift
struct ObservedRun: Equatable { let key: String; let tool: AgentTool; let ownerID: String; let start: TimeInterval; let pid: pid_t }
struct RunEntry: Equatable {
    let key: String; let tool: AgentTool; var ownerID: String; let start: TimeInterval; let pid: pid_t
    var lastSeen: TimeInterval
    var end: TimeInterval? = nil
    var probe = RunFileProbe()
    var cursor: RolloutCursor? = nil
    var lastRead: TimeInterval? = nil
}
struct RunLedger: Equatable {
    static let maxEntries = 64, keep: TimeInterval = 3600
    private(set) var entries: [String: RunEntry] = [:]
    mutating func observe(_ runs: [ObservedRun], at time: TimeInterval)
    mutating func update(_ entry: RunEntry)                     // ersetzt den Eintrag gleichen Schlüssels, sonst nichts
    func runs(owner: String, now: TimeInterval) -> [AgentRun]   // tool, segments, model/effort des jüngsten Turns
    func agents(owner: String) -> (running: [SubagentInfo], past: [SubagentInfo])
    func standaloneHistory(owner: String, now: TimeInterval) -> ChatHistory?
}
```
**K6-1, `Sources/Headroom/AgentsLayout.swift` und `HistoryRules.swift` (`enum HistoryText`):**
```swift
static func agentDot(_ agent: SubagentInfo, lane: AgentLane?) -> DotTone        // AgentsLayout
static func legendEntries(rows: [AgentRow], chats: [AgentChat], now: TimeInterval?) -> [DotTone]   // AgentsLayout
static func isStandaloneRun(_ chat: AgentChat) -> Bool   // AgentsLayout (Review S1 Nr. 2, 3):
//   kind == .chat(.codex) && parentID == nil && (id.hasPrefix("codex-run:") || id == "codex:\(rootPID):\(rootStartMicroseconds)")
//   (Projektgruppe M-X1 oder Einzelprozess; der Server-Chat "codex:<pfad>" nie)
// geändert in K6-1: AgentsLayout.rows (Band/Summe auch für isStandaloneRun mit history), canExpand (Einzelprozess Codex),
//                   historyHit (Bahn mit segments trifft nur auf Stücken) – Signaturen unverändert
static func runHover(_ lane: AgentLane, agent: SubagentInfo?, now: TimeInterval, zone: TimeZone = .current) -> [String]  // HistoryText, genau 2
static func runSummaryLines(_ totals: [RunTotal]) -> [String]                   // HistoryText, genau 3
enum ToneContrast { static func deltaE(_ a: (Double, Double, Double), _ b: (Double, Double, Double), view: View) -> Double; enum View { case normal, protan, deutan, tritan } }   // neu Tests/HeadroomTests/ToneContrastTests.swift, nicht im App-Code
```

---

## K1 – Modellnamen, Lauf-Kennzeichen, Bahn mit Werkzeug und Stücken (Sol low)

- **Ziel:** Die reinen Datenformen und Namensregeln, auf denen K2–K6 bauen: `gpt-…`/`gemini-…` als geprüfte Anzeigenamen ([B10]), `tool` an
  Subagent, Lauf und Bahn, Turn-Stücke einer Bahn, Ton einer Bahn ([B11]). Warum: K2–K6 teilen diese Namen; ohne sie lässt sich nichts parallel testen.
- **Ausführer:** Sol low (Codex), `--klasse sol --stufe low` (Konzept §8).
- **Abnahme (Chat):** Testbefehl selbst; Diff-Stichprobe `ModelName.display` (Rohtext kommt nie zurück) und `HistoryBuilder.history(runs:now:)`.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die 7 Tests unten stehen in `Tests/HeadroomTests/RunModelTests.swift` und waren vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Datenformen und Namensregeln aus Abschnitt „Vertrag“ (K1) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md` genau mit diesen Namen bauen, Konzept [B10], [B11]. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest: `ModelName.display` erkennt zusätzlich `gpt-<v>-<f>` und `gemini-<n>-<f>[-<s>]` (Vertrag K1) und baut den Namen aus dem geprüften Teil f neu (erster Buchstabe groß), nie den Rohtext; alle bisherigen Fälle unverändert (Länge ≤ 80, `claude-…`, Einzelwort, `inherit`/`default` → nil). `trailingEffort` liefert das letzte Glied eines gültigen `gemini-…`-Namens, wenn es eine Stufe ist, sonst nil. `SubagentInfo.tool` (Vorgabe `.claude`); in `AgentClassifier` beim Bau der Lauf-`SubagentInfo` (Stelle mit `type: key.tool == .codex ? "codex exec" : "agy"`) zusätzlich `tool: key.tool` setzen, `type` und `description` dort **nicht** ändern. `AgentRun` und `AgentLane` bekommen am Ende `tool` und `segments` mit Vorgaben (bestehende Aufrufe bleiben gültig); `HistoryBuilder.history(runs:now:)` übernimmt beide in die Bahn und kürzt `segments` auf das Fenster: Stücke mit `end != nil && end < now − 3600` entfallen, `start` unter `now − 3600` wird auf `now − 3600` gesetzt, `end > now` wird `now`; Packregel, Bahnzahl, `hiddenAgents` unverändert. `ChatHistory.runTotals` (Vorgabe leer). `AgentLane.tone` nach Vertrag.
Testbefehl: swift test --filter "RunModelTests|AgentWorkTests|HistoryRulesTests|CodexRunGroupTests|RunNestingTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RunModelTests.swift: testGptNames („gpt-6.1-sol“ → „Sol“, „gpt-6-astra“ → „Astra“, „gpt-10.12-sol“ → „Sol“); testGptRejected („gpt-5“, „gpt-6.1“, „gpt-6.123-sol“, „gpt-6.1-SOL“, „gpt-6.1-s“, „gpt-6.1-abcdefghijklm“ (13 Buchstaben), „gpt-x-sol“, „gpt-6.1-sol-extra“ → nil); testGeminiNames („gemini-4-hydrogen-high“ → „Hydrogen“, „gemini-4-hydrogen“ → „Hydrogen“, „gemini-4-hydrogen-ultra“ → nil, „gemini-hydrogen“ → nil); testTrailingEffort („gemini-4-hydrogen-xhigh“ → „xhigh“, „gemini-4-hydrogen“ → nil, „gpt-6.1-sol“ → nil, nil → nil); testSubagentToolDefault (`SubagentInfo(id:type:description:)` hat `.claude`; ein Codex-Lauf aus dem Klassifizierer trägt `.codex`, Aufbau wie ein bestehender Test in CodexRunGroupTests); testLaneCarriesToolAndSegments (`history(runs:now:)` mit einem `.codex`-Lauf mit zwei Stücken → Bahn mit `tool == .codex` und beiden Stücken; ein Stück, das 2 h vor now endet, fehlt; ein Stück ab now − 2 h bis now − 30 min beginnt bei now − 3600); testLaneTone (Claude-Bahn Opus → `.model(.opus)`, Claude-Bahn ohne Modell → `.model(.other)`, Codex → `.tool(.codex)`, agy → `.tool(.agy)`). In Tests/HeadroomTests/AgentWorkTests.swift bleibt die Liste `rejected` gültig (enthält „gpt-5“, bleibt nil). In Tests/HeadroomTests/AgentsGroupedTests.swift `testRemoteDetailText` wird die Erwartung für „gpt-6.1-sol“ von „xhigh · 1 agent working“ zu „Sol · xhigh · 1 agent working“ – nur diese Erwartung, Kommentar „K1: gpt-Namen“. In Tests/HeadroomTests/CodexRunGroupTests.swift baut der Helfer `expectedAgent(_:type:)` die Erwartung ohne `tool` (also `.claude`); nach `tool: key.tool` werden die Gleichheitstests dort rot (z. B. `testCodexRootsShareProjectAndSumAllMembers`, `testEqualStartsSortByPID`, `testAgyGroupsSeparatelyFromCodex`). Nur diesen Helfer ändern: im `SubagentInfo(…)`-Aufruf zusätzlich `tool: type == "agy" ? .agy : .codex`, Kommentar „K1: Lauf-Kennzeichen“; keine Testerwartung und keinen anderen Test dort ändern.
Umfang: ändern Sources/Headroom/AgentWork.swift (`ModelName.display`, `trailingEffort`, `SubagentInfo.tool`), Sources/Headroom/HistoryRules.swift (`LaneSegment`, `RunTotal`, Felder an `AgentRun`/`AgentLane`/`ChatHistory`, `HistoryBuilder.history(runs:now:)`, `AgentLane.tone`), Sources/Headroom/AgentClassifier.swift (nur `tool: key.tool` an der genannten Stelle); neu Tests/HeadroomTests/RunModelTests.swift; in Tests/HeadroomTests/AgentsGroupedTests.swift nur die genannte Erwartung; in Tests/HeadroomTests/CodexRunGroupTests.swift nur der Helfer `expectedAgent`. Wird außerhalb dieser Dateien ein Test rot: nicht anpassen, melden.
Verboten: Ansichtsdateien (`AgentsView.swift`, `AgentsHistoryView.swift`, `SnapshotTests.swift`) ändern; `AgentsLayout.swift` ändern; `type`/`description` der Lauf-Zeilen ändern (das ist K6-1); `ModelAlias`, `QueryState`, `HistoryPalette` ändern; den Rohtext eines Modellnamens zurückgeben; andere Tests ändern oder löschen; commit. Widerspricht ein Testfall einer Regel: nicht wählen, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B10], §3 [B11]), Sources/Headroom/AgentWork.swift, Sources/Headroom/HistoryRules.swift (Zeilen 1–185), Sources/Headroom/AgentClassifier.swift (Bereich `for (key, group) in runGroups`), Tests/HeadroomTests/AgentWorkTests.swift, Tests/HeadroomTests/CodexRunGroupTests.swift

---

## K2-1 – `RolloutScan` und `RunTimelineBuilder` (Sol medium, Risiko)

- **Ziel:** Aus Bytes einer Codex-Sitzungsdatei nur Turn-Beginn/-Ende, Modell und Stufe gewinnen ([B4]) und daraus die Turns der eigenen Laufzeit
  und die Stücke einer Bahn bauen ([B4], [B6], E-W2). Warum: Kern der Codex-Bahn; liest fremde Dateien mit Geheimnissen → Risiko-Karte, Tests zuerst.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium --risiko`. Danach sofort `zweitblick` auf den Diff.
- **Abnahme (Chat):** Testbefehl selbst; `RolloutScanTests` lesen (16 Testnamen); Diff-Stichprobe: kein `String(` aus Eingabebytes außer dem Modellwert ≤ 64 Byte, kein `print`/`Logger`.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die 16 Tests unten stehen in `Tests/HeadroomTests/RolloutScanTests.swift` und waren vor der Umsetzung rot (erst Tests mit leerer Hülle `RolloutScan`/`RunTimelineBuilder` anlegen, Lauf rot zeigen, dann umsetzen).

**Auftrag (Kurzvorlage):**

Ziel: Neue Datei `Sources/Headroom/RolloutScan.swift` mit `RolloutRecord`, `RolloutScan`, `RunTurn`, `RunTimeline`, `RunTimelineBuilder` genau nach Abschnitt „Vertrag“ (K2-1) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md`, Konzept [B4], [B6], Entscheidungen E-W2 und E-W3 der Kartendatei. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  Scanner: eigene Byte-Zustandsmaschine nach dem Muster von `TranscriptScan` (gleiche Grammatik: Rahmen-Zustände 0–7, Tiefe ≤ 64, Zeichenkette, Escape, `\u`, UTF-8-Prüfung, Zahl, Literal; kaputte Zeile → bis LF überspringen, nichts ausgeben; unvollständige letzte Zeile wird nicht ausgegeben; `skipFirstPartial` wie dort). `TranscriptScan.swift` nicht ändern, nichts daraus umbauen (E-W3). Erfasst: Tiefe 1 `timestamp` (ISO-8601 UTC mit „Z“ und optionalem Bruchteil wie `TranscriptScan.timestamp`, sonst nil), Tiefe 1 `type` (Wörter „turn_context“, „event_msg“), Tiefe 2 unter Tiefe-1-Schlüssel `payload`: `type` (Wörter „task_started“, „task_complete“, „turn_aborted“), `model` (Bytes bis 64 in einen festen Puffer, der nur dieses Feld aufnimmt; der Puffer wird an jedem Zeilenende und bei jeder kaputten Zeile geleert, so dass zwischen zwei Zeilen kein Inhaltsbyte im Scanner steht; mitten in einer Zeile darf er über mehrere `feed`-Aufrufe hinweg Bytes halten), `effort` (Wörter low|medium|high|xhigh|max). Werte über 64 Byte oder mit Escape → ungültig (nil). Die Schlüsselreihenfolge ist frei: `payload` darf vor `type` stehen; ob `model`/`effort` gelten, entscheidet sich am Zeilenende. Kind: `type == turn_context` → `.turnContext` (dann `model = ModelName.display(Wert)`, `effort`); `type == event_msg` und `payload.type` ∈ {task_started, task_complete, turn_aborted} → entsprechender Kind; sonst `.other` (ohne Modell und Stufe). Kein anderer Wert wird gehalten oder ausgegeben.
  Builder: `add` nimmt Records mit `time != nil`; Zeit monoton: t = max(t, größte bisherige). `.turnContext` setzt das aktuelle Modell/Stufe. `.taskStarted` öffnet einen Turn (ist schon einer offen, endet dieser bei dieser Zeit, nicht abgebrochen). `.taskComplete`/`.turnAborted` schließt den offenen Turn (`aborted` bei `.turnAborted`) und schreibt Modell/Stufe = aktuelles turn_context; ohne offenen Turn wird es ignoriert. Ein offener Turn trägt das aktuelle Modell/Stufe. `lastLine` = Zeit des letzten Records. Eigene Laufzeit: Turns mit `end < processStart − 2` werden verworfen; sonst `start = max(start, processStart)` und danach `end = max(end, start)` (ein Turn, der in `[processStart − 2, processStart)` endet, bleibt also als Turn der Länge 0 bei processStart; nie `start > end`). Höchstens 40 Turns: die ältesten fallen.
  Beginn mitten in der Datei (`openAtFirstRecord == true`, setzt K2-2, wenn das Lesen nicht beim Dateianfang beginnt): Der erste Record mit Zeit öffnet einen vorläufigen Turn bei seiner Zeit (Modell/Stufe = aktuelles turn_context, sonst nil). Ist der erste Record der Art `.taskStarted`/`.taskComplete`/`.turnAborted` ein `.taskStarted`, wird der vorläufige Turn ersatzlos verworfen (vorher lag kein Turn offen) und der neue Turn öffnet normal; ist es `.taskComplete`/`.turnAborted`, schließt er den vorläufigen Turn wie einen normalen. Kommt keiner, bleibt der vorläufige Turn offen. Bewusste Wahl (Review S4, Chat): beginnt der Ausschnitt nach einem schon geschlossenen Turn und folgen nur `.other`-Records, entsteht ein falscher offener Turn; das wird hingenommen, weil Codex außerhalb von Turns kaum Records schreibt und die Stale-Regel in `segments` ihn nach 600 s ohne neue Zeile zu `.stale` macht – die Alternative verlöre jeden Turn, der länger als das Lesefenster läuft. Mit `openAtFirstRecord == false` (Vorgabe) gibt es keinen vorläufigen Turn.
  `segments(now:alive:end:interactive:)`: je Turn ein `.working`-Stück mit `effort`, `model`; Zeiten über `now` → `now`. Offener Turn: lebt der Prozess (`alive`), Stück bis offen (`end nil`), außer `now − lastLine > 600`: dann `.working` bis `lastLine + 600` und danach `.stale` offen; lebt er nicht, endet er bei `end ?? lastLine`. Nur bei `interactive == true`: nach jedem nicht abgebrochenen geschlossenen Turn ein `.waiting`-Stück bis zum Beginn des nächsten Turns bzw. (letzter Turn, `alive`) bis now, jeweils höchstens 300 s; sonst nie `.waiting`.
Testbefehl: swift test --filter "RolloutScanTests|TranscriptScanTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RolloutScanTests.swift (Vorlagen erfunden, im Test als Text gebaut): testTurnsFromStartAndComplete (zwei Turns mit turn_context „gpt-6.1-sol“/„medium“ → 2 Turns, Modell „Sol“, Stufe medium, Zeiten aus `timestamp`); testAbortedTurn (`turn_aborted` → `aborted == true`); testOpenTurnRunsUntilNow (alive, letzte Zeile 30 s alt → letztes Stück `end == nil`, `.working`); testOpenTurnStale (alive, letzte Zeile 11 min alt → `.working` bis lastLine + 600, dann `.stale` offen); testOpenTurnProcessGone (alive false, end gesetzt → Stück endet bei end); testModelChangeBetweenTurns (Turn 1 „gpt-6.1-sol“/high, Turn 2 „gpt-6-astra“/low → je Turn eigenes Modell und Stufe); testResumeCutsToOwnRuntime (Turns, die 10 min vor processStart enden, fehlen; einer, der 1 min vorher beginnt und danach endet, beginnt bei processStart; einer, der 1 min vorher beginnt und 1 s vor processStart endet, bleibt mit `start == end == processStart`; für jeden Turn gilt `start <= end`); testOpenAtFirstRecord (mit `openAtFirstRecord: true`: Zeilen `.other` ab t1, dann `task_complete` bei t2 → genau ein Turn t1…t2; `.other` bei t1, `task_started` bei t2, `task_complete` bei t3 → genau ein Turn t2…t3; nur `.other`-Zeilen ab t1 → ein offener Turn ab t1; dieselben drei Folgen mit `false` → kein, ein, kein Turn); testNoTurnContext (Datei ohne turn_context → Turns ohne Modell und Stufe, kein Fehler); testUTCTimestamp („2026-11-17T11:02:03.500Z“ → derselbe Wert wie `ISO8601DateFormatter` mit `.withFractionalSeconds` im Test, Abweichung < 0,001 s; Zeitstempel ohne „Z“ → Zeile ohne Zeit, kein Turn); testKeyOrderPayloadFirst (`{"payload":{"model":"gpt-6.1-sol","effort":"high"},"type":"turn_context",…}` → Modell „Sol“; dieselbe Zeile mit `type` „event_msg“ → kein Modell); testHugeLineWithoutGrowth (eine 17-MB-Zeile mit `payload.message` als langer Zeichenkette, in 256-KB-Stücken gefüttert, zwischen zwei gültigen Turn-Zeilen → beide Turns erkannt; `MemoryLayout.size(ofValue:)` des Scanners vor und nach gleich und der Scanner enthält kein Array, das mit der Eingabe wächst – geprüft über `Mirror` aller gespeicherten Eigenschaften: keine Sammlung länger als 64); testSecretTemplate (Vorlage mit „sk-live-ABC123“, „ghp_SECRET“ und „-----BEGIN PRIVATE KEY-----“ in `payload.message`, `payload.cmd`, `cwd`, `session_meta`, in `payload.model` einer `event_msg`-Zeile und in einem 65-Byte-`payload.model` einer turn_context-Zeile → `String(describing:)` aller Records, der Timeline und der Segmente enthält keines dieser Muster); testBrokenLineSkipped (kaputte Zeile zwischen zwei gültigen → nur die gültigen); testWindowOfFortyTurns (45 Turns → 40, die jüngsten) ; testInteractiveWaitingCapped (interactive true: Lücke 2 min → `.waiting` 2 min; Lücke 9 min → `.waiting` 300 s; interactive false → kein `.waiting`).
Umfang: neu Sources/Headroom/RolloutScan.swift, neu Tests/HeadroomTests/RolloutScanTests.swift. Sonst keine Datei.
Verboten: `TranscriptScan.swift`, `TranscriptHistory.swift` und jede andere bestehende Datei ändern; echte Sitzungsdateien lesen oder als Testdaten nehmen (auch nicht unter `~/.codex`); `JSONSerialization`/`JSONDecoder` für Sitzungsbytes; Feldwerte außer `model` puffern; `print`, `Logger`, `NSLog`; Dateien öffnen (das ist K2-2/K3); commit. Lässt sich eine Regel nur mit Kopieren eines weiteren Feldwerts erfüllen: nicht raten, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§1.2, §2 [B4], [B6], §6), docs/architektur/messung-mu2b.md (Abschnitt „## (c)“), Sources/Headroom/TranscriptScan.swift, Sources/Headroom/AgentWork.swift (`ModelName`), Sources/Headroom/HistoryRules.swift (Zeilen 1–60, `LaneSegment`), Tests/HeadroomTests/TranscriptScanTests.swift

---

## K3 – Offene Dateien eines Prozesses und Prüfung am Deskriptor (Sol medium, Risiko)

- **Ziel:** Den Pfad der Sitzungsdatei eines laufenden Codex-Prozesses über seine offenen Dateien finden ([B3]) und jede Datei erst am geöffneten
  Deskriptor prüfen ([B8]); mehrdeutig → ohne Datei (E-W1). Warum: einziger Weg Prozess → Datei; Pfade aus fremdem Prozess sind Angreifer-Eingaben.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium --risiko`. Danach sofort `zweitblick` auf den Diff.
- **Abnahme (Chat):** Testbefehl selbst; `RunFileTests` lesen (12 Testnamen); Diff-Stichprobe `RunFile.open` (Reihenfolge `open` → `fstat` → `F_GETPATH`, kein `stat`/`lstat` vor dem Öffnen als Entscheidung).
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; Tests unten in `Tests/HeadroomTests/RunFileTests.swift` und `Tests/ProcessCoreTests/OpenFilesTests.swift`, vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: `OpenFiles`, `RunFileKind`, `RunFileOpened`, `RunFileMatch`, `RunFile`, `RunFileProbe` genau nach Abschnitt „Vertrag“ (K3) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md` bauen, Konzept [B3], [B8], Entscheidung E-W1. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  `OpenFiles.vnodePaths(pid:)`: `proc_pidinfo(pid, PROC_PIDLISTFDS, …)` für die Größe, Puffer für höchstens `maxDescriptors` Einträge, zweiter Aufruf; nur `PROX_FDTYPE_VNODE`; je fd `proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, …)` → `vip_path` als String (NUL-begrenzt, höchstens `MAXPATHLEN`); fd-Abfrage, die scheitert, wird übersprungen; scheitert die Listenabfrage (≤ 0 bei der Größe ist nur dann Fehler, wenn `errno` gesetzt ist; sonst leere Liste) → nil. Dafür unmittelbar vor **jedem** der beiden `proc_pidinfo(…, PROC_PIDLISTFDS, …)`-Aufrufe `errno = 0` setzen und `errno` direkt nach dem Aufruf lesen (kein anderer Aufruf dazwischen); zweiter Aufruf ≤ 0 mit `errno != 0` → nil, ≤ 0 mit `errno == 0` → []. Keine Ausgabe, kein Log.
  `RunFile.passesNameFilter`: Pfad ≤ 1024 Byte UTF-8, absolut, letzter Teil `rollout-*.jsonl` (`.codexRollout`) bzw. genau `transcript.jsonl` (`.agyTranscript`).
  `RunFile.open(path, kind:, root:, uid:)`: (1) `passesNameFilter`, sonst nil. (2) `open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)`. (3) Am Deskriptor: `fstat` → reguläre Datei, `st_uid == uid`, `st_nlink == 1`; `fcntl(fd, F_GETPATH, buf)` → tatsächlicher Pfad beginnt mit `realpath(root) + "/"` und hat denselben letzten Teil wie `path`. Besteht ein Punkt nicht: `close`, nil. Sonst `RunFileOpened(descriptor, FileIdentity.of(descriptor:).identity, size)`.
  `RunFile.match(paths, kind:, root:, uid:)`: jeden Pfad, der `passesNameFilter` besteht, mit `open` prüfen und sofort schließen; doppelte Pfade zählen einmal; genau einer besteht → `.found(path)`; keiner → `.none`; zwei oder mehr → `.ambiguous`.
  `RunFileProbe.record`: nur im Zustand `.searching`: `.found(p)` → `.found(p)`; `.ambiguous` → `.withoutFile`; `.none` → `attempts += 1`, bei 8 → `.withoutFile`. In anderen Zuständen ohne Wirkung. `giveUp()` → `.withoutFile`.
  `root(for:home:)` nach Vertrag; `home` kommt vom Aufrufer (Tests: temporäres Verzeichnis).
Testbefehl: swift test --filter "RunFileTests|OpenFilesTests" und danach swift test
Testfälle: neu in Tests/ProcessCoreTests/OpenFilesTests.swift: testOwnOpenFileListed (eigener Prozess, temporäre Datei offen halten → `vnodePaths(pid: getpid())` enthält ihren realpath); testDeadPidIsNil (PID eines eben beendeten Kindprozesses `/usr/bin/true` → nil oder [], kein Absturz). Neu in Tests/HeadroomTests/RunFileTests.swift (alles unter einem temporären `root`, Dateien erfunden): testValidFileOpens (`<root>/2026/11/17/rollout-x-1.jsonl` → nicht nil, Größe stimmt, Deskriptor lesbar, danach geschlossen vom Test); testSymlinkAsFile (letzter Teil ist Symlink auf gültige Datei → nil); testSymlinkInParentOutside (Elternordner ist Symlink auf einen Ordner außerhalb von root → nil); testHardLink (`st_nlink == 2` durch `link()` → nil); testOutsideRoot (gültiger Name außerhalb root → nil); testForeignOwner (`uid: getuid() + 1` → nil); testFifo (`mkfifo` mit passendem Namen → nil, kein Hängen); testWrongName (`notes.jsonl`, Pfad mit 1025 Byte → nil, ohne Öffnen: `passesNameFilter` false); testReplacedAfterOpenChangesIdentity (öffnen, Identität merken, Datei durch `rename` einer neuen ersetzen, erneut `open` → andere `FileIdentity`); testMatchNone (keine passende Datei → `.none`); testMatchAmbiguous (zwei gültige Rollouts → `.ambiguous`; derselbe Pfad zweimal → `.found`); testProbeEightAttempts (7 × `.none` → `.searching`, 8. → `.withoutFile`; `.ambiguous` → sofort `.withoutFile`; `.found` danach ohne Wirkung).
Umfang: neu Sources/ProcessCore/OpenFiles.swift, Sources/Headroom/RunFile.swift, Tests/ProcessCoreTests/OpenFilesTests.swift, Tests/HeadroomTests/RunFileTests.swift. Sonst keine Datei.
Verboten: bestehende Dateien ändern (auch `Package.swift`, `ProcessTable.swift`, `TranscriptHistory.swift`); einen Pfad, Dateinamen oder fd-Pfad in Log, `print`, Fehlermeldung oder Testausgabe schreiben (Testmeldungen nur mit Namen der Testdatei, nie mit Pfaden aus `vnodePaths` fremder Prozesse); andere Prozesse als den eigenen und `/usr/bin/true` abfragen; `~/.codex`, `~/.gemini` berühren; Rückfall über Dateinamen oder `cwd`; commit. Ist `F_GETPATH` oder `proc_pidfdinfo` im Test-Sandkasten nicht verfügbar: nicht umgehen, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B3], [B8], §6), docs/architektur/messung-mu2b.md (Abschnitt „## (a)“), Sources/ProcessCore/ProcessTable.swift, Sources/Headroom/TranscriptScan.swift (Zeilen 1–30, `FileIdentity`), Sources/Headroom/TranscriptHistory.swift (Zeilen 54–80), Tests/ProcessCoreTests/LaunchEnvironmentTests.swift (Aufbau)

---

## K2-2 – `RolloutReader`: Lesen am geprüften Deskriptor mit Budget (Sol medium, Risiko)

- **Ziel:** Eine Codex-Sitzungsdatei über den von `RunFile.open` gelieferten Deskriptor lesen: Erstaufbau rückwärts in 256-KB-Sprüngen, danach nur
  der Zuwachs, jeder Byte aus dem gemeinsamen Budget ([B4] „Lesen“, §5). Warum: liest fremde Dateien bis 18 MB → Risiko-Karte.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium --risiko`. Danach sofort `zweitblick`.
- **Abnahme (Chat):** Testbefehl selbst; Diff-Stichprobe: kein `open(`/`close(` in `RolloutHistory.swift`, Budget vor jedem `pread` geprüft.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die 12 Tests unten in `Tests/HeadroomTests/RolloutHistoryTests.swift`, vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Neue Datei `Sources/Headroom/RolloutHistory.swift` mit `RolloutCursor` und `RolloutReader` genau nach Abschnitt „Vertrag“ (K2-2) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md`, Konzept [B4] („Lesen“), §5. Vorbild ist `TranscriptHistoryReader` (`build`, `advance`, `resume`, `read`) in `Sources/Headroom/TranscriptHistory.swift`: dieselbe Rückwärtssuche, dieselben Konstanten (Sprung 262 144 Byte, dieselbe Höchstrückschau wie dort; als eigene Konstanten mit demselben Wert), dieselbe Budgetregel (vor jedem `pread` prüfen, kurze Lesungen einzeln verbuchen, `EINTR` wiederholen), aber mit `RolloutScan` und `RunTimelineBuilder` aus K2-1. Regeln, fest: Gelesen wird **nur** über den übergebenen Deskriptor mit `pread`; die Datei wird hier nie geöffnet oder geschlossen. Erstaufbau: von `size` rückwärts in Sprüngen, bis eine vollständige Zeile mit `time < max(now − 3600, processStart − 2)` gefunden ist, der Dateianfang erreicht ist oder die Höchstrückschau erschöpft ist; dann vorwärts von dort bis `size`; ist das Budget vorher leer, bleibt `loaded == false` und der nächste Aufruf setzt fort. Beim Übergang zum Vorwärtslauf (Stelle wie `beginForward(at: pos)` im Vorbild) wird der Builder neu angelegt: `RunTimelineBuilder(processStart: processStart, openAtFirstRecord: pos > 0)` – beginnt das Lesen mitten in der Datei, kann ein früher begonnener Turn noch offen sein (z. B. ein `codex exec`, der seit über einer Stunde in einem Turn läuft); K2-1 regelt den vorläufigen Turn. Gestoppt wird wie im Vorbild am **ersten** Record eines Sprungs: ist seine Zeit älter als die Grenze, endet die Suche; eine beliebige spätere Zeile entscheidet nicht. `advance`: Identität anders, Datei kürzer als `readOffset` oder Zuwachs größer als die Höchstrückschau → `.rebuild`; sonst nur neue Bytes lesen → `.advanced` (Budget verbraucht) bzw. `.unchanged`; eine unvollständige letzte Zeile wartet. Lesefehler → `nil` bzw. `.rebuild`. Puffer höchstens 256 KiB je Aufruf, nicht im Cursor. Fortsetzung wie im Vorbild: der Cursor hält den `RolloutScan` (`fileprivate var scanner`) und die Leseposition; endet das Budget mitten in einer Zeile (auch mitten in `payload.model`), setzt der nächste Aufruf mit demselben Scanner an der nächsten ungelesenen Byte-Stelle fort – kein Byte wird zweimal gelesen, kein Zurückspringen an den Zeilenanfang (eine 17-MB-Zeile würde sonst das Budget jedes Aufrufs verbrauchen). Kein Byte aus der Datei überlebt den Aufruf außer den Builder-Werten aus K2-1 und dem festen ≤ 64-Byte-Modellpuffer im Scanner (nur solange die Zeile unvollständig ist, Vertrag K2-1). `readOffset` = `consumedOffset` des Scanners (Ende der letzten vollständigen Zeile).
Testbefehl: swift test --filter "RolloutHistoryTests|RolloutScanTests|TranscriptHistoryTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RolloutHistoryTests.swift (temporäre Dateien mit erfundenen Zeilen, im Test mit `open` geöffnet und geschlossen): testBuildStopsAtWindow (Datei mit Turns von vor 3 h bis jetzt → Erstaufbau liest nicht bis zum Anfang, Turns nur der letzten Stunde); testBuildStopsAtProcessStart (processStart vor 20 min, Turns davor → keine davon, gelesene Bytes < Dateigröße); testBuildResumesWithinBudget (Budget 300 000 bei 1-MB-Datei → `loaded == false`, Budget genau 0 oder Rest; weitere Aufrufe → `loaded == true`, gleiche Turns wie ein Aufbau mit unbegrenztem Budget); testAdvanceReadsOnlyNewBytes (Zeile anhängen → `.advanced`, verbrauchtes Budget == Länge des Zuwachses); testAdvanceUnchanged (`.unchanged`, Budget unverändert); testAdvanceIncompleteLineWaits (halbe Zeile → kein neuer Turn, nach Rest der Zeile → Turn da); testRebuildOnTruncateAndReplace (kürzer → `.rebuild`; andere Identität → `.rebuild`); testHugeLineBetweenJumps (17-MB-Zeile zwischen zwei Turns, Budget 2 MiB je Aufruf → nach mehreren Aufrufen beide Turns, nie mehr als 2 MiB je Aufruf verbraucht); testBudgetNeverExceeded (zufällige Budgets 1…3 MiB über 20 Aufrufe → verbraucht ≤ Budget je Aufruf); testDescriptorNotClosed (nach `build` und `advance` ist der Deskriptor noch gültig: `fcntl(fd, F_GETFD) != -1`); testBudgetEndsInsideModel (geladener Cursor; angehängt werden eine turn_context-Zeile mit `"gpt-6.1-sol"` und ein Turn; erstes `advance` mit einem Budget, das mitten im Wert `gpt-6.1-sol` endet, zweites mit unbegrenztem Budget → der neue Turn trägt Modell „Sol“; Summe des in beiden `advance` verbrauchten Budgets == Länge des Angehängten, also kein Byte doppelt); testLongOpenTurnBeforeWindow (processStart vor 2 h, `task_started` bei processStart, danach alle 5 min eine `.other`-Zeile bis jetzt, kein `task_complete`, Datei groß genug, dass die Suche vor dem Dateianfang stoppt → letzter Turn offen (`end == nil`), `start` ≤ now − 3600; dieselbe Datei mit `task_complete` vor 30 min und neuem `task_started` vor 10 min → zwei Turns, der jüngere offen).
Umfang: neu Sources/Headroom/RolloutHistory.swift, neu Tests/HeadroomTests/RolloutHistoryTests.swift. Sonst keine Datei.
Verboten: `TranscriptHistory.swift`, `TranscriptScan.swift`, `RolloutScan.swift` (außer einem fehlenden `fileprivate`→`internal`-Zugriff, den der Bericht nennt) und alle anderen Dateien ändern; `open`/`close`/`FileManager`/`Data(contentsOf:)` in `RolloutHistory.swift`; echte Sitzungsdateien; `print`/Logs; commit. Passt die Rückwärtssuche aus dem Vorbild nicht auf die Regel „älter als processStart − 2“: nicht raten, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B4], §5), Sources/Headroom/TranscriptHistory.swift, Sources/Headroom/RolloutScan.swift, Tests/HeadroomTests/TranscriptHistoryTests.swift (Zeilen 1–130)

---

## K4-1 – `RunLedger` rein (Sol medium)

- **Ziel:** Das Lauf-Verzeichnis [B2] als reiner Wert: Läufe beobachten, Ende erkennen (E-W5), Ablauf 60 min, Grenze 64; daraus Bahnen, Lauf-Zeilen
  und das Band einer eigenständigen Zeile ([B12]). Warum: Der Sampler (K4-2) soll nur noch verdrahten; alle Regeln ohne Prozesse testbar.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl selbst; `RunLedgerTests` lesen (11 Testnamen).
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die Tests unten in `Tests/HeadroomTests/RunLedgerTests.swift`, vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Neue Datei `Sources/Headroom/RunLedger.swift` mit `ObservedRun`, `RunEntry`, `RunLedger` genau nach Abschnitt „Vertrag“ (K4-1) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md`, Konzept [B2], [B12], [B13], Entscheidung E-W5. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  `observe(runs, at: t)`: neuer Schlüssel → Eintrag mit `lastSeen = t`; bekannter → `lastSeen = t`, `ownerID` übernehmen, `end = nil` bleibt. Jeder Eintrag mit `end == nil`, dessen Schlüssel fehlt → `end = t`, außer der letzte Turn seines `cursor?.builder.timeline` hat ein `end` in `[lastSeen, t]`: dann dieses. Danach Ablauf: Einträge mit `end != nil && t − end > 3600` fallen; bleiben mehr als 64, fallen die mit dem ältesten `end` zuerst (laufende nie; sind alle 64 laufend, wird ein neuer Lauf nicht aufgenommen).
  `runs(owner:now:)`: nur Einträge mit diesem `ownerID` und `tool == .codex` (agy ist K5); je Eintrag ein `AgentRun(agentID: key, start: start, end: end, running: end == nil, model: nil, effort: <Stufe des jüngsten Turns>, tool: .codex, segments: …)`. Segmente: mit `cursor` → `cursor.builder.segments(now: now, alive: end == nil, end: end, interactive: false)` (E-W2); ohne `cursor` (Zustand `.searching`, `.withoutFile` oder noch nicht gelesen) → ein Stück `start … end` (offen, wenn laufend), `.working`, ohne Stufe.
  `agents(owner:)`: je Eintrag `SubagentInfo(id: key, type: "codex exec", description: "since HH:MM" wie heute in `AgentClassifier`, model: ModelInfo(model: <Modell des jüngsten Turns>, effort: <Stufe>.rawValue) oder nil ohne Modell, tool: .codex)`; laufende nach `start`, beendete nach `end` absteigend.
  `standaloneHistory(owner:now:)`: nur wenn Einträge mit diesem Owner und `tool == .codex` existieren, sonst nil. `phases` = Vereinigung aller `.working`-Stücke aller Läufe im Fenster [now − 3600, now] als `Phase(state: .working, model: nil, effort: <höchste Stufe der überlappenden Stücke>, planning: false, promptOffset: nil)`, zusammenhängend zusammengelegt, gleiche Stufe verbunden; `.stale`-Stücke als `Phase(state: .stale)`. `lanes` nur bei mehr als einem Lauf: `HistoryBuilder().history(runs: runs(owner:now:), now: now).lanes`. `runTotals` = Sekunden je Modellname der Stücke (`segment.model`, ohne Modell „Codex“), Reihenfolge erstes Auftreten, nur > 0. `loadedFrom = now − 3600`.
  `update(entry)` nach Vertrag.
Testbefehl: swift test --filter "RunLedgerTests|HistoryRulesTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RunLedgerTests.swift: testEndWhenProcessMissing (Lauf in t0, fehlt in t1 → `end == t1`); testEndFromLastTurn (Cursor mit letztem Turn-Ende zwischen lastSeen und t1 → `end ==` Turn-Ende; Turn-Ende vor lastSeen → `end == t1`); testExpiresAfterHour (end + 3601 → weg; end + 3599 → da); testCapSixtyFour (65 beendete → 64, der älteste fehlt; 64 laufende + 1 neuer → neuer fehlt); testNeverSeenNoEntry (`runs(owner:)` eines nie beobachteten Owners → []); testUnknownOwnerNothing (Owner „claude:1:2“ beobachtet, Abfrage „claude:9:9“ → [], `standaloneHistory` nil); testRunWithoutFileOneBlock (Probe `.withoutFile` → ein Stück start…end); testRunWithCursorSegments (Cursor aus erfundener Datei über `RolloutReader.build` mit zwei Turns → zwei Stücke, Modell „Sol“ in `agents`); testResumeCutToOwnRuntime (Datei mit Turns vor `start` → Stücke beginnen nicht vor start); testAgentsOrder (zwei laufende, zwei beendete → laufend nach start, beendet jüngstes Ende zuerst); testStandaloneBandAndLanes (ein Lauf → Phasen, keine Bahnen; zwei überlappende Läufe high/low → eine Phase mit Stufe high über die Überlappung, zwei Bahnen; `runTotals` „Sol“ und „Codex“).
Umfang: neu Sources/Headroom/RunLedger.swift, neu Tests/HeadroomTests/RunLedgerTests.swift. Sonst keine Datei.
Verboten: `AgentSampler.swift` und jede andere bestehende Datei ändern; Dateien öffnen außer in Tests (dort temporäre); agy-Einträge in `runs`/`agents`/`standaloneHistory` ausgeben (K5); commit. Widerspricht ein Testfall einer Regel: nicht wählen, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B2], §3 [B12], [B13]), Sources/Headroom/HistoryRules.swift (Zeilen 1–185), Sources/Headroom/RolloutScan.swift, Sources/Headroom/RolloutHistory.swift (nur Vertrag-Teile), Sources/Headroom/RunFile.swift (`RunFileProbe`), Sources/Headroom/AgentClassifier.swift (Bereich `for (key, group) in runGroups`)

---

## K4-2 – Sampler: Ledger fortschreiben, Datei suchen und lesen, Bahnen und `pastAgents` (Sol medium)

- **Ziel:** `AgentSampler` schreibt `RunLedger` in jedem Abtastlauf fort, sucht für **einen** Codex-Lauf je Abtastlauf die Datei, liest Lauf-Dateien
  im geteilten Topf (E-W6) und legt Bahnen, beendete Läufe und das Band eigenständiger Zeilen in den Bericht. Warum: macht [B1](a)/(b) sichtbar.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium`.
- **Abnahme (Chat):** Testbefehl selbst; Diff-Stichprobe `attachHistory` (Reihenfolge E-W6, `historyBytesThisRun` ≤ 2 MiB) und die Stelle von `RunNesting.nest` (unverändert); `HistorySamplerTests` grün ohne Änderung.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die Tests unten in `Tests/HeadroomTests/RunSamplerTests.swift`, vor der Umsetzung rot; keine bestehende Erwartung in `HistorySamplerTests`/`AgentSamplerTests` geändert.

**Auftrag (Kurzvorlage):**

Ziel: `RunLedger` (K4-1), `RunFile`/`OpenFiles` (K3) und `RolloutReader` (K2-2) in `Sources/Headroom/AgentSampler.swift` verdrahten, Konzept [B1], [B2], [B3], §5, Entscheidungen E-W1, E-W2, E-W5, E-W6 der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md`. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  Einschübe am Konstruktor `init(sessions: …)` (Muster wie `launchEnvironment:`): `openFiles: @escaping (pid_t) -> [String]? = { OpenFiles.vnodePaths(pid: $0) }`, `runHome: String = NSHomeDirectory()`, `runUID: uid_t = getuid()`. Neuer Zustand `private(set) var runLedger = RunLedger()`, Zähler `private(set) var runProbes = 0`.
  In `measure` nach der Klassifizierung und **vor** `annotate`/`attachHistory` (also auch bei `keepReport == false`): aus jedem Bericht-Chat mit `kind == .chat(.codex)` oder `.chat(.agy)` und jedem seiner `subagents` mit `tool != .claude` ein `ObservedRun(key: info.id, tool: info.tool, ownerID: chat.parentID ?? chat.id, start: <aus key "pid:mikrosekunden"> / 1e6, pid: <pid aus key>)`; dazu jeder Einzelprozess-Chat (Konzept [B1](b) „oder ein einzelner Prozess“): `kind == .chat(.codex)` oder `.chat(.agy)`, `parentID == nil`, `subagents.isEmpty` und `id == "<tool.rawValue>:<rootPID>:<rootStartMicroseconds>"` → `ObservedRun(key: "<rootPID>:<rootStartMicroseconds>", tool: <tool aus kind>, ownerID: chat.id, start: rootStartMicroseconds / 1e6, pid: rootPID)`; der Server-Chat `codex:<pfad>` passt nicht auf dieses Muster und bleibt draußen. `runLedger.observe(…, at: measuredAt)`. Keine Datei, kein Systemaufruf in diesem Schritt.
  Nur bei `keepReport`, in `attachHistory`: Owner gilt als offen, wenn er in `expanded` steht. (a) Suche: unter den Einträgen mit offenem Owner, `tool == .codex`, `end == nil`, `probe.state == .searching` genau der mit kleinstem `key` → `RunFile.match(openFiles(pid) ?? [], kind: .codexRollout, root: RunFile.root(for: .codexRollout, home: runHome), uid: runUID)` → `probe.record`; `runProbes += 1`; `openFiles` liefert nil → wie `.none`. (b) Lesen nach E-W6: Kandidaten = Einträge mit offenem Owner und `probe.state == .found(path)`; Reihenfolge laufende vor beendeten, dann `lastRead` aufsteigend (nil zuerst), dann `key`. Je Kandidat `RunFile.open(path, …)`; nil → `probe.giveUp()`, `cursor = nil`; sonst ohne Cursor `RolloutReader.build(descriptor:identity:size:processStart: entry.start, now: measuredAt, budget:)` – liefert `build` nil (Lesefehler), dann `probe.giveUp()`, `cursor = nil` (Fehlerregel „Lesefehler → ohne Datei“; sonst baute jeder Abtastlauf neu auf); mit Cursor `advance`: `.rebuild` → `cursor = nil`, im selben Lauf kein neuer Aufbau, der nächste Abtastlauf baut einmal neu auf (gekürzte oder ersetzte Datei); scheitert dieser Aufbau (`open` nil oder `build` nil) → `giveUp()` wie oben. Ein Eintrag mit `.withoutFile` wird nie wieder geöffnet und zeigt den Block aus K4-1. Deskriptor immer schließen; `lastRead = measuredAt`. Jede Änderung am Eintrag über `runLedger.update(entry)`. Schritt (1) mit Budget `min(524_288, Topf)` **vor** den Claude-Schleifen, Claude-Schleifen mit dem Rest, Schritt (3) mit dem, was danach übrig ist; `historyBytesThisRun` zählt alles. Gibt es keinen Kandidaten mit Lesebedarf, entfallen (1) und (3), Claude bekommt 2 MiB wie heute.
  Bericht: Für jeden Claude-Chat in `eligible` mit geladenem Cursor: `runs` (Claude-Agenten) um `runLedger.runs(owner: id, now: step)` ergänzen, bevor `history(runs:now:)` gerufen wird; `HistoryRefreshKey.Lane` bekommt zusätzlich `segments: [LaneSegment]`, damit sich die Ausgabe bei neuen Stücken erneuert; `pastAgents` = Claude-`past` plus `runLedger.agents(owner: id).past`, gemeinsam nach dem Ende ihrer Bahn absteigend (ohne Bahn ans Ende). Für jeden Chat mit `kind == .chat(.codex)`, `parentID == nil`, der in `expanded` steht (Projektgruppe `codex-run:<pfad>` oder Einzelprozess nach obigem Muster; der Server-Chat hat keinen Ledger-Eintrag und bekommt nil): `history = runLedger.standaloneHistory(owner: chat.id, now: step)`. Aufklappbar wird der Einzelprozess erst mit K6-1 (`canExpand`); die Tests hier setzen `expanded` direkt. Laufende Lauf-`SubagentInfo` im Bericht bekommen `model` aus `runLedger.agents(owner:).running` (gleiche `id`). `RunNesting.nest` bleibt an seiner Stelle und unverändert.
  `stop()`/`dropTranscripts()`: Cursor im Ledger verwerfen (`cursor = nil`, `lastRead = nil`), Einträge behalten.
Testbefehl: swift test --filter "RunSamplerTests|HistorySamplerTests|AgentSamplerTests|CodexRunGroupTests|RunNestingTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RunSamplerTests.swift (Aufbau wie `HistorySamplerTests`: erfundene Prozesse, temporäres `runHome`, `openFiles`-Einschub liefert Pfade temporärer Rollout-Dateien): testLedgerUpdatesWithoutKeepReport (keepReport false → Eintrag da, `runProbes == 0`, keine Datei geöffnet); testProbeOnlyExpandedAndOnePerRun (zwei Läufe unter aufgeklapptem Chat → je Abtastlauf `runProbes` +1, nach zwei Läufen beide gefunden; zugeklappt → 0); testAmbiguousGivesNoFile (`openFiles` liefert zwei gültige Rollouts → Bahn als ein Block ohne Modell); testEightAttemptsThenBlock (`openFiles` → [] achtmal → danach keine Probe mehr, Bahn als Block); testLaneUnderClaudeChat (Lauf mit zwei Turns → `history.lanes` enthält eine `.codex`-Bahn mit zwei Stücken, Claude-Phasen unverändert gegen einen Lauf ohne Codex); testPastRunStaysAnHour (Prozess fehlt → in `pastAgents` mit Modell „Sol“; 61 min später weg); testOwnerRowMissingNothingDrawn (Eltern-Chat verschwindet → kein Absturz, kein Bericht-Chat mit dieser Bahn); testResumeCutsTurns (Datei mit Turns vor Prozessstart → Bahn beginnt nicht vor Start); testBudgetNeverExceeded (drei große Claude-Transkripte + zwei große Rollouts → `historyBytesThisRun ≤ 2_097_152` in jedem Lauf); testQuarterRuleBothProgress (dieselbe Lage über 5 Läufe → in jedem Lauf wachsen sowohl ein Claude-Cursor als auch ein Rollout-Cursor, solange beide nicht geladen sind); testStandaloneRowHistory (eigenständige Codex-Gruppe aufgeklappt, zwei Läufe → `history.phases` nicht leer, zwei Bahnen; zugeklappt → `history == nil`); testSingleProcessStandalone (Codex-Einzelprozess ohne Projekt, Chat-`id` „codex:<pid>:<start>“, aufgeklappt, `openFiles` liefert eine gültige Datei mit einem Turn → Ledger-Eintrag mit `ownerID == chat.id`, `history.phases` nicht leer, keine Bahn; Server-Chat „codex:<pfad>“ aufgeklappt → kein Eintrag, `history == nil`); testReadFailureGivesUp (gefundene Datei wird vor dem Lesen gelöscht → `open` nil → `probe.state == .withoutFile`, Bahn als ein Block; in den folgenden 3 Abtastläufen (Datei inzwischen wieder angelegt) bleibt `.withoutFile`, `cursor` bleibt nil, `runProbes` steigt nicht; Datei gekürzt nach geladenem Cursor → im nächsten Lauf `cursor == nil`, im übernächsten neu geladen, Probe bleibt `.found`); testBuildFailureGivesUp (über den Test-Einschub `rolloutBuild` im `init(sessions: …)` – Vorgabe `RolloutReader.build`, sonst nirgends genutzt –: `open` gelingt, `build` liefert nil → `probe.state == .withoutFile`, `cursor == nil`, in 3 weiteren Läufen kein `open` mehr; zweiter Fall: Cursor geladen, `advance` → `.rebuild`, im nächsten Lauf `open` gelingt und `build` liefert nil → `.withoutFile`); testClaudeHistoryUnchangedWithoutRuns (ohne Läufe ist `history` bitgleich mit dem Stand vor der Karte – Vergleich gegen eine im Test gebaute Erwartung wie in `testHistoryStableWithinStep`).
Umfang: ändern Sources/Headroom/AgentSampler.swift (`init(sessions: …)`, `measure`, `attachHistory`, `stop`, `dropTranscripts`, `HistoryRefreshKey.Lane`); neu Tests/HeadroomTests/RunSamplerTests.swift. (`HistoryRefreshKey` steht in derselben Datei). Sonst keine Datei.
Verboten: `RunLedger.swift`, `RolloutScan.swift`, `RolloutHistory.swift`, `RunFile.swift`, `OpenFiles.swift` ändern (Fehler darin: melden); `RunNesting.swift`, `AgentClassifier.swift`, `MonitorModel.swift`, Ansichtsdateien ändern; einen neuen Timer oder Takt; `OpenFiles` außerhalb `keepReport` oder für mehr als einen Lauf je Abtastlauf; bestehende Erwartungen in `HistorySamplerTests`/`AgentSamplerTests` ändern; agy-Bahnen (K5); commit. Erzwingt ein bestehender Test eine Änderung seiner Erwartung: nicht ändern, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B1]–[B3], §5), Sources/Headroom/AgentSampler.swift (Bereiche `init(sessions:`, `func measure` ab `let launchCandidates` bis `return (AgentSummary`, `func attachHistory` bis Ende `pastHistoryAgents`, `func stop`, `func dropTranscripts`), Sources/Headroom/RunLedger.swift, Sources/Headroom/RunFile.swift, Sources/Headroom/RolloutHistory.swift (Vertrag-Teile), Tests/HeadroomTests/HistorySamplerTests.swift (Zeilen 1–200)

---

## K5 – agy Stufe B: Bahn nur unter einem Claude-Chat (Sol medium)

- **Ziel:** agy-Läufe unter einem Claude-Chat bekommen eine Bahn `start … end` in agy-Farbe, mittlere Dicke, ohne Schraffur, und bleiben 60 min als
  beendete Zeile; eine eigenständige agy-Zeile bekommt keinen Streifen ([B5] Stufe B, Tor K0). Warum: Tor K0 „agy: Stufe B“; keine agy-Datei.
- **Ausführer:** Sol medium (Codex), `--klasse sol --stufe medium` (keine Datei, kein Risiko).
- **Abnahme (Chat):** Testbefehl selbst; Diff-Stichprobe: kein `RunFile`/`OpenFiles` für agy.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; die Tests unten in `Tests/HeadroomTests/AgyRunTests.swift`, vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: agy-Läufe nach Konzept [B5] Stufe B und Entscheidung E-W4 der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md` in `RunLedger` und `AgentSampler` aufnehmen. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest: `RunLedger.runs(owner:now:)` liefert zusätzlich Einträge mit `tool == .agy`, **nur wenn** `ownerID` mit „claude:“ beginnt: `AgentRun(…, tool: .agy, effort: nil, segments: [ein Stück start … end, .working, ohne Stufe, offen solange laufend])`, nie `.stale`, nie `.waiting`. `RunLedger.agents(owner:)` liefert agy-Einträge unter denselben Bedingungen (`type: "agy"`, `description` „since HH:MM“ wie heute, `model: nil`, `tool: .agy`). `standaloneHistory` bleibt für agy nil (eine eigenständige agy-Zeile hat keinen Streifen). Im Sampler gibt es für agy weder Suche noch Lesen (die Auswahl in K4-2 nimmt nur `tool == .codex`, das bleibt so); die Ergänzung von `runs` und `pastAgents` in `attachHistory` nimmt agy-Einträge über dieselben `RunLedger`-Aufrufe mit. Reihenfolge der laufenden Zeilen bleibt `RunNesting` (Codex vor agy).
Testbefehl: swift test --filter "AgyRunTests|RunLedgerTests|RunSamplerTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/AgyRunTests.swift: testAgyLaneUnderClaude (agy-Lauf mit Owner „claude:…“ → eine `.agy`-Bahn, ein Stück, Stufe nil); testAgyEndedStaysAnHour (Prozess fehlt → `pastAgents` enthält ihn ohne Modell; nach 61 min weg); testStandaloneAgyNoStrip (agy-Gruppe ohne Eltern-Chat, aufgeklappt → `history == nil`, `runs(owner:)` leer); testAgyNeverProbed (agy-Lauf unter aufgeklapptem Chat über 10 Abtastläufe → `runProbes == 0`); testAgyNeverStale (Lauf 2 h ohne Ende → Stück offen, Zustand `.working`); testMixedOrder (Codex- und agy-Lauf unter einem Chat → beide Bahnen, Codex-Bahn mit Stücken, agy als Block). In Tests/HeadroomTests/RunLedgerTests.swift nur Erwartungen, die agy ausdrücklich ausschließen, an die neue Regel anpassen (Kommentar „K5: agy Stufe B“).
Umfang: ändern Sources/Headroom/RunLedger.swift (`runs`, `agents`), bei Bedarf Sources/Headroom/AgentSampler.swift nur in `attachHistory`; neu Tests/HeadroomTests/AgyRunTests.swift; Tests/HeadroomTests/RunLedgerTests.swift nur wie genannt.
Verboten: `AgyScan` oder ein Lesen von `~/.gemini` bauen; `RunFile.match`/`OpenFiles` für agy aufrufen; Ansichtsdateien, `RunNesting.swift`, `AgentClassifier.swift` ändern; andere Tests ändern; commit.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“), docs/architektur/verlauf-codex-agy-konzept.md (§2 [B5]), docs/architektur/messung-mu2b.md (Abschnitte „## (b)“, „## Tor“), Sources/Headroom/RunLedger.swift, Sources/Headroom/AgentSampler.swift (Bereich `func attachHistory`), Tests/HeadroomTests/RunLedgerTests.swift, Tests/HeadroomTests/RunSamplerTests.swift

---

## K6-1 – Ansichtsregeln der Läufe und Farbprüfung (Sol low; erst nach Abnahme K7b-2)

- **Ziel:** Alle Regeln, die die Ansicht der Läufe braucht, ohne SwiftUI: Zeilentext (E-W7, [B13]), Agentenpunkt ([D1] zweiter Spiegelstrich),
  Legenden-Töne mit Codex/agy ([D4]), Text unter der Maus ([B14]) und Treffer nur auf Stücken, Band, Summe und Aufklappen der eigenständigen Zeile ([B1](b), [B12]), Farbprüfung [B11]. Warum: K6-2 wählt nur aus.
- **Ausführer:** Sol low (Codex), `--klasse sol --stufe low` (Konzept §8: Logik vorher Sol low).
- **Abnahme (Chat):** Testbefehl selbst; `messung-mu2b.md` Abschnitt `## K6 Farbprüfung` lesen (Tabelle 21 Paare × 4 Sichten + 7 Töne gegen `Nebula.void`, Urteil); Diff-Stichprobe `legendEntries`.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; Tests unten in `Tests/HeadroomTests/RunViewRulesTests.swift` und `Tests/HeadroomTests/ToneContrastTests.swift`, vor der Umsetzung rot; Abschnitt in `messung-mu2b.md` steht.

**Auftrag (Kurzvorlage):**

Ziel: Reine Regeln aus Abschnitt „Vertrag“ (K6-1) der Kartendatei `docs/architektur/verlauf-codex-agy-karten.md` bauen, Konzept [B11]–[B14], [D1], [D4], Entscheidung E-W7. Erst die Tests schreiben (rot), dann umsetzen. Anker sind Typ- und Funktionsnamen (die Dateien haben sich in K7a/K7b geändert). Regeln, fest:
  Zeilentext (E-W7): in `AgentClassifier` an der Stelle, die Lauf-`SubagentInfo` baut (`type: key.tool == .codex ? "codex exec" : "agy"`), `type = key.tool.rawValue` („codex“, „agy“) und `description = "run"`; in `RunLedger.agents(owner:)` ebenso. `AgentsLayout.agentDetail`: letzter Teil „No activity“ statt „Working“, wenn `lane?.segments.last` den Zustand `.stale` hat; sonst unverändert (Modell · Stufe aus `agent.model`, Zeitraum aus der Bahn, „Working“). `pastAgentDetail` unverändert.
  `agentDot(agent, lane:)`: `agent.tool == .claude` → `.model(ModelAlias.of(display: agent.model?.model) ?? .other)` (gleich dem Ton seiner Bahn); `.codex` → `.tool(.codex)`; `.agy` → `.tool(.agy)` – mit oder ohne bekanntes Modell.
  `legendEntries(rows:chats:now:)`: eigene Funktion, ruft `legendTones` nicht auf (`legendTones` bleibt unverändert). Regeln: (1) Zeile `.chat(c)` mit `chatDot(c) == .working(.model(m))` → `.model(m)`; Zeile `.remote(r)` mit `remoteDot(r.agent) == .working(.model(m))` → `.model(m)` (wie `legendTones`). (2) Zeile `.timeline(id)` eines Chats mit `kind == .chat(.claude)`: Phasen wie in `legendTones` (`.working`/`.delegated`/`.waiting`) → `.model(phase.model ?? .other)`. (3) Sichtbare Bahn (Fensterregel wie `legendTones`) mit `lane.tool == .claude` → `.model(lane.model ?? .other)` – **nur** Claude-Bahnen; Codex/agy-Bahnen haben `model == nil` (K4-1) und erzeugen nie `.model(.other)`. (4) Sichtbare Bahn mit `tone == .tool(t)` → `.tool(t)`. (5) Zeile `.agent`/`.pastAgent` mit `agentDot == .tool(t)` bzw. `.model(m)` → dieser Ton. (6) Zeile `.timeline(id)` eines Chats mit `kind == .chat(.codex)` bzw. `.chat(.agy)` und mindestens einer `.working`-Phase → `.tool(.codex)` bzw. `.tool(.agy)`; seine Phasen erzeugen nie einen `.model`-Ton. (7) Zeile `.chat(c)` mit `chatDot(c) == .working(.tool(t))` bzw. Zeile `.remote(r)` mit `remoteDot(r.agent) == .working(.tool(t))`, t ∈ {codex, agy} → `.tool(t)`.
  `isStandaloneRun(chat)` nach Vertrag. `rows(…)`: hängt `.timeline`/`.summary` außer bei `role == .main` auch dann an, wenn `isStandaloneRun(chat)` und `chat.history != nil` (aufgeklappt; die History setzt der Sampler nur dann, K4-2); Reihenfolge wie beim Hauptchat: `.chat`, `.timeline`, `.summary`, dann Agentenzeilen. Ohne `history` bleibt es bei der heutigen Ausgabe. `canExpand(chat)`: zusätzlich `true` für einen Codex-Einzelprozess (`isStandaloneRun(chat)` und `id` beginnt nicht mit „codex-run:“) – Konzept [B1](b) „aufklappbar“; sonst unverändert (eine eigenständige agy-Zeile hat keinen Streifen, [B5] Stufe B, und bleibt wie heute). `blockParts` unverändert.
  `historyHit(…)`: Signatur unverändert. Für eine Bahn mit nicht leerem `segments` gilt sie nur als getroffen, wenn die Zeit in einem ihrer Stücke liegt (`contains(segment.start, segment.end ?? now)`, gleiche Randregel wie heute); Lücken zwischen Stücken treffen nichts (Ergebnis nil, keine andere Bahn derselben Reihe, weil die Packregel keine Überlappung in einer Reihe kennt). Die zurückgegebene `Phase` bleibt wie heute über die ganze Bahn (`lane.start … lane.end ?? now`), damit der Hover-Text [B14] den Gesamtzeitraum zeigt. Bahnen mit leerem `segments` (Claude) wie heute. Ausgabe in der festen Reihenfolge `.model(.fable)`, `.model(.opus)`, `.model(.sonnet)`, `.model(.haiku)`, `.tool(.codex)`, `.tool(.agy)`, `.model(.other)`; `.tool(.claude)` nie.
  `HistoryText.runHover(lane, agent:, now:, zone:)`: Zeile 1 = [Werkzeug klein („codex“/„agy“), `agent?.model?.model`, Stufe, „Working“ (laufend und letztes Stück nicht `.stale`) bzw. „No activity“ (`.stale`) bzw. nichts (beendet), „HH:MM–now“ (laufend) bzw. „HH:MM–HH:MM“, `HistoryText.duration`] ohne fehlende Teile mit „ · “; Zeile 2 = `agent?.description` wenn ≠ „run“, sonst „“.
  `HistoryText.runSummaryLines(totals)`: genau 3; Fassung 1 = „<name> <duration>“ je Eintrag mit „ · “ (`HistoryText.duration`); Fassung 2 = „<name> <m>“ je Eintrag, einmal „ min“ hinter dem letzten (m wie in `summaryLines`); Fassung 3 = die zwei mit den meisten Sekunden in Reihenfolge ihres Auftretens, Schreibweise wie 2; leer → dreimal „No activity in the last hour“.
  Farbprüfung [B11]: `ToneContrast` nur im Testziel. sRGB → linear → XYZ (D65) → CIE-Lab, ΔE 1976. Simulationen Machado, Oliveira, Fernandes 2009, Stärke 1,0, Matrizen auf lineares RGB, Werte auf [0, 1] begrenzt. Töne: die fünf aus `HistoryPalette` (Hex aus `AgentsHistoryView.swift`), Codex #10A37F, agy #4285F4, dazu `Nebula.void` (Hex aus dem Code). Verlangt: Codex und agy zu jedem anderen der sieben Töne und zueinander ΔE ≥ 30 normal und ≥ 20 in jeder Simulation; jeder der sieben Töne ≥ 43 zu `Nebula.void` in Normalsicht. Verfehlt agy das: Bahn- und Punkt-Ton von agy in Lab nur in L* um 5 erhöhen, bis alles erfüllt ist, höchstens +20; der gefundene Wert wird als `AgentToolColor.agyLane` (Hex im Kommentar) in der Bericht-Ausgabe genannt und in `messung-mu2b.md` eingetragen, **nicht** im App-Code gesetzt (das macht K6-2); reicht +20 nicht oder verfehlt Codex: Test schlägt fehl, Tabelle trotzdem schreiben, als Frage melden. Tabelle als Abschnitt `## K6 Farbprüfung` ans Ende von `docs/architektur/messung-mu2b.md` (Paare × Sichten, Werte mit einer Nachkommastelle, Urteil-Satz „Urteil: …“).
Testbefehl: swift test --filter "RunViewRulesTests|ToneContrastTests|AgentsPolishTests|AgentsLayoutTests|HistoryRowsTests|CodexRunGroupTests|RunNestingTests|LaunchSamplerTests|RunLedgerTests" und danach swift test
Testfälle: neu in Tests/HeadroomTests/RunViewRulesTests.swift: testRunSubagentNames (Codex-Lauf → type „codex“, description „run“; agy → „agy“/„run“); testRunDetailWorkingAndStale (Modell „Sol“/medium, Bahn ab 12:02, 14 min → „Sol · medium · since 12:02 (14 min) · Working“; letztes Stück `.stale` → „… · No activity“; ohne Modell → „since 12:02 (14 min) · Working“); testPastRunDetail („Sol · medium · 11:42–11:50 (8 min)“); testAgentDotTones (Claude Opus → `.model(.opus)`, Claude ohne Modell → `.model(.other)`, Codex mit/ohne Modell → `.tool(.codex)`, agy → `.tool(.agy)`); testLegendEntriesOrderAndOnlyVisible (Chat mit Opus-Phase, Codex-Bahn, agy-Bahn, Claude-Bahn (`tool == .claude`) ohne Modell → [.model(.opus), .tool(.codex), .tool(.agy), .model(.other)]; Codex-Bahn außerhalb des Fensters → ohne Codex; nie `.tool(.claude)`); testLegendEntriesStandalone (eigenständige Codex-Zeile mit `.timeline` und Phasen ohne Modell → genau `[.tool(.codex)]`, kein `.model(.other)`); testLegendEntriesOnlyCodexLane (Claude-Chat ohne Phasen im Fenster, nicht arbeitend, eine sichtbare Codex-Bahn mit `model == nil` → genau `[.tool(.codex)]`); testLegendEntriesRemoteTools (Fernzeilen busy codex, busy agy, busy claude mit „claude-opus-4-1“ → `[.model(.opus), .tool(.codex), .tool(.agy)]`; busy claude ohne Modell → kein Eintrag); testStandaloneRowsGetTimeline (`rows` über `AgentsLayout.rows(_:groups:expanded:frozen:)`, kein Handbau: aufgeklappte Gruppe `codex-run:/Users/test/Projects/Shooter`, `parentID == nil`, `history != nil` → `[.chat, .timeline, .summary, .agent …]`; dieselbe mit `history == nil` → ohne `.timeline`/`.summary`; `codex-run:@parent` mit `parentID` → ohne; Server-Chat `codex:/Users/test/Projects/Shooter` mit `history` → ohne; agy-Gruppe → ohne); testSingleCodexProcessCanExpand (Chat `codex:10:1800000000000000`, rootPID 10, rootStart 1800000000000000, keine Agenten → `canExpand` true, mit `history` aufgeklappt → `.timeline`/`.summary`; agy-Einzelprozess → `canExpand` false; Server-Chat → false); testRunHitOnlyOnSegments (Codex-Bahn 12:00–12:30 mit Stücken 12:00–12:10 und 12:20–12:30: x bei 12:05 → Treffer mit `agentID`, `phase.start == lane.start`; x bei 12:15 → nil; Claude-Bahn ohne Stücke bei 12:15 → Treffer wie heute); testRunHover (laufend → [„codex · Sol · medium · Working · 12:02–now · 14 min“, „“]; beendet agy ohne Modell → [„agy · 12:07–12:16 · 9 min“, „“]); testRunSummaryLines ([Sol 14 min, Astra 3 min] → „Sol 14 min · Astra 3 min“ / „Sol 14 · Astra 3 min“ / „Sol 14 · Astra 3 min“; [Codex 14 min] → „Codex 14 min“ …; leer → dreimal „No activity in the last hour“). Neu in Tests/HeadroomTests/ToneContrastTests.swift: testLabKnownValues (#FFFFFF → L* 100, #000000 → 0, ±0,1); testToolTonesContrast (Grenzen oben). Bestehende Erwartungen „codex exec“/„since HH:MM“ als Lauf-Typ/-Beschreibung in CodexRunGroupTests, RunNestingTests, LaunchSamplerTests, RunLedgerTests, AgyRunTests und `SnapshotTests` (nur die Textvergleiche, keine Bildgrößen) auf „codex“/„agy“ und „run“ ändern; sonst keine.
Umfang: ändern Sources/Headroom/AgentClassifier.swift (nur die genannte Stelle), Sources/Headroom/RunLedger.swift (nur `agents`), Sources/Headroom/AgentsLayout.swift (`agentDetail`, `rows`, `canExpand`, `historyHit`, neu `agentDot`, `legendEntries`, `isStandaloneRun`), Sources/Headroom/HistoryRules.swift (nur `enum HistoryText`: `runHover`, `runSummaryLines`), docs/architektur/messung-mu2b.md (nur neuer Abschnitt am Ende); neu die zwei Testdateien; bestehende Tests nur wie genannt. In Tests/HeadroomTests/SnapshotTests.swift zusätzlich die zwei Codex-Testdaten (Helfer `group(_:pids:footprint:)` mit `codex-run:/Users/test/Projects/<name>` und der Lauf in `codex-run:@parent`, der `agents-codex-under-claude.png` schreibt): dort `SubagentInfo(…)` mit `type: "codex"`, `description: "run"` und `tool: .codex` (sonst gälte nach K1 `.claude` und das Bild zeigte in K6-2 „Other“ statt Grün); keine Bildgröße, kein anderer Test dort.
Verboten: `AgentsView.swift`, `AgentsHistoryView.swift` ändern (auch keine Farbe setzen); `legendTones`, `chatDot`, `remoteDot`, `details`, `summaryLines`, `pastAgentDetail`, `blockParts` ändern; bestehende Erwartungen in `HistoryRowsTests` ändern (die Regeln für `rows`/`canExpand` lassen Claude-Zeilen unverändert; wird dort etwas rot: melden); SwiftUI in `AgentsLayout.swift`; Bildgrößen-Erwartungen in `SnapshotTests` ändern; commit. Widerspricht ein Testfall einer Regel: nicht wählen, als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (Abschnitte „Zweite Welle“, „Entscheidungen dieser Welle“, „Vertrag“, „Vertrag (gilt für K7a-1 …)“), docs/architektur/verlauf-codex-agy-konzept.md (§3 [B11]–[B14], §4 [D1], [D4]), Sources/Headroom/AgentsLayout.swift (Suche `legendTones`, `chatDot`, `remoteDot`, `agentDetail`, `DotTone`, `static func rows`, `canExpand`, `historyHit`), Sources/Headroom/HistoryRules.swift (`enum HistoryText`, `AgentLane`, `LaneSegment`), Tests/HeadroomTests/HistoryRowsTests.swift (Zeilen 1–62, Aufbau), Tests/HeadroomTests/SnapshotTests.swift (Suche `codex exec`), Sources/Headroom/AgentsHistoryView.swift (nur `enum HistoryPalette` und sein Kommentar), Sources/Headroom/AgentsView.swift (nur `enum AgentToolColor`; `Nebula` per Suche `static let void`), Sources/Headroom/RunLedger.swift, Sources/Headroom/AgentClassifier.swift (Bereich `for (key, group) in runGroups`)

---

## K6-1b – Benennung der Lauf-Zeilen: „Codex Sol medium“ statt „codex run“ (Sol low; vor K6-2)

- **Ziel:** Die Zeile eines Laufs nennt in Zeile 1 Werkzeug und Modell, nicht das Füllwort „run“. Warum (Nutzer wörtlich, 2026-11-17):
  „Codex Execution ist einfach dann Codex Sol Medium oder was auch immer […] so, dass die Benennung einfach leichter verständlich ist.“
  Ersetzt E-W7 und die Aufteilung aus [B13] (Modell wandert von Zeile 2 in Zeile 1), bis K10 eine Aufgabe liefert.
- **Ausführer:** Sol low (Codex), `--klasse sol --stufe low`.
- **Abnahme (Chat):** Testbefehl selbst; Bild `agents-codex-under-claude.png` neu rendern und ansehen.
- **Fertig wenn:** `swift test` → `with 14 tests skipped and 0 failures`; neue Tests vor der Umsetzung rot.

**Auftrag (Kurzvorlage):**

Ziel: Neue reine Regel `AgentsLayout.agentTitle(_ agent: SubagentInfo) -> (name: String, rest: String)` und angepasste Unterzeile für Läufe. Erst die Tests schreiben (rot), dann umsetzen. Regeln, fest:
  `agentTitle`: `agent.tool == .codex` → `name = "Codex"`, `rest` = Modellname und Stufe mit Leerzeichen („Sol medium“; nur Modell → „Sol“; nur Stufe oder nichts → „“). `agent.tool == .agy` → `name = "agy"`, `rest = ""`. Sonst (Claude-Subagent) → `(agent.type, agent.description)` unverändert. Die Daten (`SubagentInfo.type` „codex“/„agy“, `description` „run“) bleiben wie in K6-1; das Wort „run“ erscheint nirgends mehr in der Ansicht.
  `agentDetail` und `pastAgentDetail` für Läufe (`tool != .claude`): Modell und Stufe entfallen in der Unterzeile, sie stehen in Zeile 1. Laufend: „since 12:02 (14 min) · Working“ bzw. „… · No activity“; beendet: „11:42–11:50 (8 min)“. Claude-Subagenten unverändert.
  `HistoryText.runHover` bleibt unverändert (dort stehen Modell und Stufe weiter).
  `AgentSubRow`/`AgentPastRow` in `Sources/Headroom/AgentsView.swift`: Zeile 1 aus `agentTitle` (`name` wie bisher `type`, `rest` wie bisher `description`); nur dieser eine Aufruf je Zeile, keine Schrift, Farbe oder Höhe ändern.
Testbefehl: swift test --filter "RunViewRulesTests|AgentsLayoutTests|AgentsPolishTests|HistoryRowsTests" und danach swift test
Testfälle: in Tests/HeadroomTests/RunViewRulesTests.swift neu testRunTitle (Codex Sol/medium → („Codex“, „Sol medium“); Codex ohne Modell → („Codex“, „“); Codex nur Modell → („Codex“, „Sol“); agy → („agy“, „“); Claude-Subagent „Explore“/„find tests“ → unverändert); testRunDetailWorkingAndStale und testPastRunDetail anpassen: Erwartung ohne „Sol · medium · “ (laufend „since 12:02 (14 min) · Working“, beendet „11:42–11:50 (8 min)“). Im Bericht jede geänderte bestehende Erwartung nennen.
Umfang: Sources/Headroom/AgentsLayout.swift (`agentTitle` neu, `agentDetail`, `pastAgentDetail`), Sources/Headroom/AgentsView.swift (nur der Text der Zeile 1 in `AgentSubRow` und `AgentPastRow`), Tests/HeadroomTests/RunViewRulesTests.swift. Sonst keine Datei.
Verboten: `SubagentInfo`, `AgentClassifier.swift`, `RunLedger.swift`, `HistoryRules.swift` ändern; Farben, Punkte, Höhen, Rahmen; Snapshot-Größen-Erwartungen; andere Erwartungen ändern; commit. Wird ein anderer Test rot: als Frage melden.
Material: docs/architektur/verlauf-codex-agy-karten.md (diese Karte, „Vertrag“ K6-1), Sources/Headroom/AgentsLayout.swift (`agentDetail`, `pastAgentDetail`), Sources/Headroom/AgentsView.swift (`AgentSubRow`, `AgentPastRow`), Tests/HeadroomTests/RunViewRulesTests.swift

**Folge für K6-2:** Wo K6-2 „Zeile 1: `type` … dann `description`“, „codex run“ oder „agy run“ nennt, gilt `agentTitle`: „Codex Sol medium“ bzw. „agy“.

---

## K6-2 – Ansicht der Läufe: Bahnen in Werkzeugfarbe, Punkte, Legende, eigenständige Zeile

- **Ziel:** Codex- und agy-Läufe so zeigen wie Claude-Subagenten ([B11]–[B14]), den Agentenpunkt nach [D1] und die Legende mit Grün/Blau ([D4]);
  die eigenständige Codex-Zeile mit eigenem Band ([B12]). Warum: Leseregel „mit welchem Modell“ gilt dann für jeden Lauf.
- **Ausführer:** `oberflaeche` sonnet high (Rollenkopf; Gestaltung steht vollständig in der Karte).
- **Abnahme (Chat):** `history-runs.png`, `history-standalone-codex.png`, `history-agy-b.png`, `history-board.png`, `agents-codex-under-claude.png`
  ansehen (grüne/blaue Bahnen, Stücke mit Lücken, Punkte im Bahnton, Legende in fester Reihenfolge; in `agents-codex-under-claude.png` ist der
  Punkt der Lauf-Zeile grün und die Legende ohne „Other“ – die Testdaten tragen seit K6-1 `tool: .codex`); Höhenvergleich leer. Danach Sol `pruefen`.
- **Dateien:** geändert `Sources/Headroom/AgentsHistoryView.swift` (Anker: `HistoryPalette` Kommentar; `drawLane`; `drawPhase` – nur Farbwahl über
  neuen Parameter `tool`; `AgentsTimelineRow` – Parameter `tool: AgentTool = .claude`, Hover-Text der Bahn; `AgentsSummaryRow` – Zeile 2 für
  eigenständige Zeilen; `AgentPastRow` – Punkt), `Sources/Headroom/AgentsView.swift` (Anker: `AgentsLegend` – Eingabe `[DotTone]`;
  `AgentsDashboard` – Aufruf `legendEntries` statt `legendTones`; `AgentSubRow` – Punkt; `enum AgentToolColor` – nur falls K6-1 `agyLane` verlangt;
  Stelle, die `AgentsTimelineRow` für eine Zeile `.timeline` baut – `tool` übergeben), `Tests/HeadroomTests/SnapshotTests.swift` (drei neue Tests).
  **Nicht anfassen:** `AgentsLayout.swift`, `HistoryRules.swift`, `RunLedger.swift`, `AgentSampler.swift` (Regeln stehen fest), Chatzeilen-Punkt
  (`AgentChatRow`, K7a-2), Rahmen und Überschriften (K7b-2), `HistoryGeometry`-Maße.
- **Vorbild:** `drawLane` für Claude-Subagenten (Dicke über `HistoryPalette.laneThickness`), `drawPhase` für `.waiting`/`.stale` (Farbe, Schraffur);
  Snapshot `testRenderHistory` (Aufbau `history-board`) und der Test, der `agents-codex-under-claude.png` schreibt.
- **Lesepaket:** diese Kartendatei (Abschnitte „Zweite Welle“, „Entscheidungen“, „Vertrag“, K6-1); Konzept §3 [B11]–[B14], §4 [D1], [D4];
  `docs/architektur/messung-mu2b.md` Abschnitt `## K6 Farbprüfung`; `Sources/Headroom/AgentsHistoryView.swift` ganz (≈ 350 Zeilen);
  `Sources/Headroom/AgentsView.swift` Bereiche `AgentsDashboard` bis Ende `body`, `AgentsLegend` bis Ende `AgentToolColor`, `AgentSubRow` (Suche
  nach den Namen, je ≤ 120 Zeilen); `Sources/Headroom/AgentsLayout.swift` Suche `agentDot`, `legendEntries`, `DotTone`;
  `Sources/Headroom/HistoryRules.swift` Suche `LaneSegment`, `runHover`, `runSummaryLines`, `extension AgentLane`;
  `Tests/HeadroomTests/SnapshotTests.swift` Bereiche `render(_:name:into:)`, `testRenderHistory`, der Test mit `agents-codex-under-claude`. Sonst nichts.
- **Fest (Aussehen):**
  - **Bahn** (`drawLane`): Farbe aus `lane.tone`: `.model(m)` → `HistoryPalette.color(m)` (wie heute), `.tool(.codex)` → `AgentToolColor.codex`,
    `.tool(.agy)` → `AgentToolColor.agy` (bzw. `agyLane`, wenn K6-1 es verlangt). Dicke wie heute über die Stufe; ohne Stufe die mittlere. Ist
    `lane.segments` leer: ein Block wie heute. Sonst je Stück ein Block derselben Bahn: `.working` voll im Ton und mit der Dicke der Stufe des Stücks;
    `.stale` in Dicke und Schraffur wie `drawPhase` `.stale`, im Ton der Bahn; `.waiting` in Farbe und Deckkraft wie `drawPhase` `.waiting`, mittlere
    Dicke; zwischen den Stücken nichts. Ausgewählt (Hover) wie heute.
  - **Band der eigenständigen Zeile:** `AgentsTimelineRow(tool:)`; bei `tool != .claude` haben alle `.working`-Phasen die Werkzeugfarbe
    (wie die Bahn), Höhe nach Stufe wie heute; `.stale` wie heute. Claude-Zeilen unverändert (`tool` Vorgabe `.claude`).
  - **Unter der Maus** ([B14]): trifft `AgentsLayout.historyHit` (nach K6-1 nur auf Stücken, Lücken treffen nichts) eine Bahn mit `tool != .claude`, zeigt die Hover-Zeile `HistoryText.runHover`
    (Zeile 1 wie der heutige Bahn-Hover gesetzt, Zeile 2 nur wenn nicht leer); Hervorhebung der Listenzeile wie bei Subagenten.
  - **Summenzeile der eigenständigen Zeile:** `AgentsSummaryRow` nimmt bei `history.runTotals` nicht leer `ViewThatFits(in: .horizontal)` über
    `HistoryText.runSummaryLines(history.runTotals)` statt `summaryLines`; Schrift, Farbe, Höhe 14 wie heute.
  - **Agentenpunkt** (`AgentSubRow`, `AgentPastRow`): `AgentStatusDot` mit Ton aus `AgentsLayout.agentDot(agent, lane:)` (`.model(m)` →
    `HistoryPalette.color(m)`, `.tool(t)` → `AgentToolColor` bzw. `agyLane`); laufend gefüllt (ohne Pulsieren, wie heute bei Agentenzeilen), beendet
    Ring im selben Ton mit der heutigen Dimmung der Zeile. Zeile 1: `type` in 10 pt `Nebula.mute` wie heute, dann `description`.
  - **Legende:** `AgentsLegend(tones: [DotTone])` aus `AgentsLayout.legendEntries`; `.tool(.codex)` heißt „Codex“, `.tool(.agy)` heißt „agy“,
    Kreis im Werkzeugton; alles andere (Abstände, Treppe, Fassungen, Höhe 14) wie nach K7a-2.
  - **Kommentar an `HistoryPalette`:** die Zeile „Nicht `AgentToolColor` …“ ersetzen durch „Codex- und agy-Läufe stehen in ihrer Werkzeugfarbe im
    Streifen (Konzept M-Ü2b [B11]); Claude-Orange bleibt draußen. ΔE-Werte: `messung-mu2b.md`, Abschnitt K6 Farbprüfung.“
- **Testbefehl:** `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b swift test --filter SnapshotTests`,
  danach `swift test`; Höhenvergleich wie in K7a-2, mit Basis `/tmp/headroom-mu2b-base2` (vom Chat vor K6-2 am Stand nach K6-1 erzeugt:
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu2b-base2 swift test --filter SnapshotTests`).
- **Testfälle:** neu `testRenderHistoryRuns` → `history-runs.png` (Board, ein aufgeklappter Claude-Hauptchat „Plan the cards“ Opus/high mit Phasen
  der letzten Stunde, darunter ein laufender Codex-Lauf mit drei Stücken Sol/medium, high, medium und einer Lücke, ein beendeter Codex-Lauf
  Astra/low 11:42–11:50, ein laufender Claude-Subagent Sonnet; Zeilen „codex run“ mit Unterzeile); `testRenderHistoryStandaloneCodex` →
  `history-standalone-codex.png` (eigenständige Codex-Gruppe „Headroom“ aufgeklappt, zwei Läufe, Band in Grün, zwei Bahnen, Summe „Sol 14 min · Codex 3 min“);
  `testRenderHistoryAgyB` → `history-agy-b.png` (Claude-Chat mit einem laufenden agy-Lauf als blauer Block ohne Stufe, Zeile „agy run“ /
  „since 12:07 (9 min) · Working“). Alle Daten erfunden, gebaut wie in `testRenderHistory`.
- **Fertig wenn:** zwei getrennte Zahlen: Snapshot-Lauf (mit den drei Variablen, `--filter SnapshotTests`) → `Executed 15 tests, with 0 tests skipped and 0 failures`
  (12 bestehende + 3 neue Snapshot-Tests; Stand HEAD `448a05e`: 12); danach `swift test` ohne Variablen → `with 17 tests skipped and 0 failures` (14 am Stand
  HEAD `448a05e` + 3 neue, die ohne Variablen übersprungen werden); Höhenvergleich gibt nichts aus
  (neue Dateien zählen nicht); in den drei neuen Bildern sind Codex-Bahnen grün mit sichtbaren Lücken zwischen Stücken, die agy-Bahn blau und mittel
  dick, Punkte der Lauf-Zeilen im Bahnton, Legende „… Codex, agy …“ in fester Reihenfolge, kein „…“ in den Unterzeilen.
- **Grenzen:** keine neue Höhe, keine neue Zeilenart, keine Regeländerung. **Stoppsignal:** Verlangt ein Bild eine andere Höhe, eine neue Farbe außer
  `agyLane` aus K6-1 oder eine Änderung in `AgentsLayout`/`HistoryRules` – nicht raten, melden.
- **Regeln:** Abschnitt „Regeln für alle Karten“ oben und „Regeln für alle Karten dieser Welle“ gelten wörtlich. **Größe:** 3 Dateien, ≈ 45 Aufrufe.

---

## Review S1 eingearbeitet (zweite Welle, an HEAD `448a05e`)

Befunde von Sol und `zweitblick`, je am Code gegengeprüft. Keine neue Karte; E-W1–E-W3 unverändert.

| Nr. | Befund (kurz) | Am Code | Karte / Änderung |
|---|---|---|---|
| 1 | `expectedAgent` in `CodexRunGroupTests` ohne `tool` | stimmt (Helfer baut `SubagentInfo` ohne `tool`) | K1: Helfer bekommt `tool: type == "agy" ? .agy : .codex`; Umfang erweitert, sonst kein Test |
| 2 | eigenständige Codex-Zeile ohne Band/Summe | stimmt (`rows` hängt `.timeline`/`.summary` nur bei `role == .main` an) | Vertrag `isStandaloneRun`; K6-1: Regel `rows` + Test `testStandaloneRowsGetTimeline` über `AgentsLayout.rows` |
| 3 | Einzelprozesse ohne Projekt fehlen im Ledger (prüfen) | stimmt: Konzept [B1](b) nennt „ein einzelner Prozess“; Chat `codex:<pid>:<start>` hat keine `subagents` und `canExpand` ist heute false | K4-2: Einzelprozess-Chats beobachtet (Muster der `id`, Server-Chat ausgeschlossen), Test `testSingleProcessStandalone`; K6-1: `canExpand` für Codex-Einzelprozess, Test `testSingleCodexProcessCanExpand`; agy-Einzelprozess bleibt ohne Streifen (Stufe B) |
| 4 | `testResumeCutsToOwnRuntime`: start > end | stimmt | K2-1: `start = max(start, processStart)`, dann `end = max(end, start)`; Testfall auf Länge 0 bei processStart, `start <= end` für alle |
| 5 | „kein Inhaltsbyte“ vs. Budget mitten in `payload.model` (prüfen) | stimmt: das Vorbild hält den Scanner im Cursor (`HistoryCursor.scanner`) und liest ab `position` weiter; der Vertrag K2-2 verbot das | Vertrag K2-2: `fileprivate var scanner: RolloutScan?`, einziges Inhaltsbyte über den Aufruf = fester ≤ 64-Byte-Modellpuffer; K2-1: Puffer an jedem Zeilenende geleert; K2-2: Fortsetzung ohne Zurückspringen (Zeilenanfang neu lesen verworfen: 17-MB-Zeile), Test `testBudgetEndsInsideModel` |
| 6 | Lesefehler lassen Probe `.found` → Neuaufbau je Lauf | stimmt | K4-2: `build` nil → `giveUp()`; `.rebuild` → ein Neuaufbau im nächsten Lauf, scheitert er → `giveUp()`; `.withoutFile` nie wieder geöffnet; Test `testReadFailureGivesUp` |
| 7 | Rückwärtssuche verliert `task_started` eines offenen, früher begonnenen Turns (prüfen) | stimmt: Vorbild stoppt am ersten Record eines Sprungs älter als die Grenze; ein `codex exec` mit einem Turn > 1 h verlöre seinen Turn (das Stoppsignal „processStart − 2“ deckt den Fall nicht) | Vertrag K2-1: `init(processStart:openAtFirstRecord:)`; K2-1: vorläufiger Turn ab erstem Record, verworfen bei erstem `task_started`, Test `testOpenAtFirstRecord`; K2-2: Builder beim Vorwärtslauf mit `openAtFirstRecord: pos > 0`, Test `testLongOpenTurnBeforeWindow` |
| 8 | `legendEntries` übernimmt `lane.model ?? .other` für Codex/agy | stimmt (`legendTones` Bahnen und Phasen ohne Werkzeugprüfung) | K6-1: `legendEntries` eigene Regeln, (2) nur Claude-Chats, (3) nur Claude-Bahnen; Tests `testLegendEntriesOnlyCodexLane`, `testLegendEntriesStandalone` genau `[.tool(.codex)]` |
| 9 | Fernzeilen Codex/agy ohne Legendeneintrag | stimmt (`remoteDot` → `.working(.tool(…))`, `legendTones` nimmt nur `.model`) | K6-1: Regel (7) um `.remote` ergänzt, Test `testLegendEntriesRemoteTools` |
| 10 | `historyHit` trifft über Lücken | stimmt (prüft `lane.start…lane.end`) | K6-1: Treffer nur auf Stücken, `Phase` bleibt Gesamtzeitraum; Test `testRunHitOnlyOnSegments`; K6-2 Hover-Satz verweist darauf |
| 11 | Snapshot-Codex-Daten ohne `tool` | stimmt (`SnapshotTests` zwei `SubagentInfo(… "codex exec" …)` ohne `tool`) | K6-1: diese zwei Daten mit `type: "codex"`, `description: "run"`, `tool: .codex`; K6-2 Abnahme: grüner Punkt in `agents-codex-under-claude.png` |
| 12 | K6-2 „Fertig wenn“ eine Zahl für zwei Läufe | stimmt (12 Snapshot-Tests werden ohne Variablen übersprungen, 14 gesamt) | K6-2: Snapshot-Lauf `Executed 15 tests, with 0 tests skipped`, `swift test` `with 17 tests skipped` |
| 13 | `errno = 0` vor `proc_pidinfo` | stimmt | K3: `errno = 0` vor jedem `PROC_PIDLISTFDS`-Aufruf, direkt danach lesen |
| Zählbasis | „13/14 skipped“ | an HEAD `448a05e`: 772 Tests, 14 übersprungen; alle Welle-2-Karten nennen 14 (K6-2: 17), keine nennt 13 | Regeln dieser Welle: Ist-Stand und Hinweis, dass „Executed“ wächst und nicht verglichen wird |

Testzahlen danach: K2-1 16 Tests, K2-2 12 Tests, K4-2 14 Tests, K6-1 zusätzlich 5 Tests.

