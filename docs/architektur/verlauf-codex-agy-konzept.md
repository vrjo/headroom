# Codex und agy im Verlauf, Feinschliff der Agenten-Ansicht (M-Ü2b) – Detailkonzept (2026-11-17)

Skizze Heute/Vorschlag: `verlauf-codex-agy-skizze.svg`. Baut auf `uebersicht-konzept.md` (E10–E13b, §2a) und `codex-unter-claude.md` (M-X2) auf
und ersetzt dort nur [O4] („Codex/agy-Zeilen haben keinen Streifen“). Alles andere bleibt gültig, auch das Tor M-Ü0.

Anlass, Nutzer wörtlich: „Codex und AGY fehlt da aber oder?“ und „wie man die Übersichtlichkeit und darstellung noch perfektionieren kann und die
Anordnung etc sodass wir ein ergebnis erzielen wie ein perfekt designtes tool welches absolut funktional und übersichtlich ist“.
Zur ersten Skizze, Nutzer wörtlich: „aktuell steht ja oben in diesem Balken Opus X High, das muss dann natürlich dann nicht mehr im Balken stehen,
sondern unten in der Legende. Und sehr wichtig ist die Übersichtlichkeit, dass man sieht, was auf welchem Rechner gerade läuft und auf welchem Modell
und zu welchem Chat es gehört. Möglichst minimalistisch, aber also so wie in dem Stil aktuell, aber effektiv.“

## 0. Kurzfassung

**Leseregel der ganzen Ansicht (Maßstab jeder Karte):** Drei Fragen sind ohne Suchen und ohne Maus beantwortet – **auf welchem Rechner** (Überschrift
über den Zeilen, [D10]), **mit welchem Modell** (Farbe des Punkts jeder Zeile, gleiche Farbe im Streifen und in der Legende, [D1]) und **zu welchem
Chat** (ein Rahmen um den Chat mit allem, was dazugehört, [D9]). Stil, Maße und Farben bleiben die heutigen; es kommt kein neues Element hinzu, das
nicht eine dieser Fragen beantwortet.

1. **Ein Lauf ist ein Agent.** Jeder Codex- oder agy-Lauf bekommt dieselbe Darstellung wie ein Claude-Subagent: eine Bahn im Streifen und eine
   Zeile „Aufgabe / Modell · Stufe · Zeitraum · Tätigkeit“, auch 60 min nach seinem Ende.
2. **Eine Farbregel:** Im Streifen und am Punkt jeder Zeile ist Farbe = wer rechnet. Bei Claude das Modell (wie heute), bei Codex und agy das
   Werkzeug (Grün, Blau – die Töne der Marken links in der Chatzeile). Modell und Stufe eines Laufs stehen als Text da, die Stufe zusätzlich als Dicke.
3. **Quelle:** Codex schreibt je Lauf eine Datei mit Modell, Stufe und Beginn/Ende jedes Turns; daraus entsteht die Bahn ohne Gesprächstext.
   agy schreibt ein kleines Transkript; ob es sich einem laufenden Prozess sicher zuordnen lässt, klärt die Messkarte K0 (sonst Bahn nur aus der Prozesslaufzeit).
4. **Feinschliff an zehn Stellen** ([D1]–[D10]): Punkt = Modell in jeder Zeile, keine Schrift mehr im Balken (die Legende erklärt Farbe und Höhe),
   ein Rahmen je Chat, Rechner als Überschrift, nichts wird mehr abgeschnitten, die Legende nennt nur vorhandene Töne, leere Zähler entfallen.
5. Budget und Schutz unverändert: 2 MiB Lesen je Abtastlauf, 15-s-Schritt, nur bei aufgeklapptem Chat und sichtbarem Fenster; gelesen wird nur Struktur.

## 1. Geprüfte Ausgangslage (2026-11-17, HEAD e39783d)

### 1.1 Darstellung heute (Snapshots `history-board`, `agents-codex-under-claude`, `agents-codex-run-groups`, `agents-12-memory`)
| Nr. | Befund | Stelle |
|---|---|---|
| A1 | Codex-/agy-Lauf unter einem Claude-Chat: Zeile „codex exec since 23:33 / Working“, keine Bahn, kein Modell, keine Stufe, keine Aufgabe | `RunNesting`, `AgentsLayout.agentDetail` |
| A2 | Beendete Läufe verschwinden sofort; beendete Claude-Agenten bleiben 60 min (`pastAgents`) | `AgentSampler` Z. ~710 |
| A3 | Eigenständige Codex-/agy-Zeile (Projektgruppe M-X1) hat keinen Streifen | `AgentsLayout.rows` |
| A4 | Punkt jeder Agentenzeile ist Claude-Orange, egal welches Modell; die Bahn derselben Zeile hat die Modellfarbe. Zeile und Bahn hängen optisch nicht zusammen | `AgentStatusDot` |
| A5 | Unterzeile der Chatzeile wird abgeschnitten: „Sonnet 5.5 · medium · — · 2 agents w…“; der Platzhalter „—“ und der Zähler verdrängen die Tätigkeit | `AgentsLayout.detail` Z. 246–263 |
| A6 | Summenzeile wird abgeschnitten: „… waited for you 8 mi…“ | `HistoryText.summaryLine`, `AgentsSummaryRow` (`lineLimit(1)`) |
| A7 | Legende nennt immer alle fünf Claude-Töne, auch wenn sie nicht vorkommen; für zwei weitere Töne reicht die Breite nicht | `AgentsLegend` |
| A8 | Kopf zeigt „0 chats · 3 agents working“ bei reinen Codex-Läufen | Kopfzeile `AgentsView` |
| A9 | „Waiting for you“ ist der Zustand, der den Nutzer braucht, und zugleich der blasseste (grauer Punkt, graue Schrift) | `AgentStatusDot` `.waiting`, Unterzeile |
| A10 | Der Punkt der Chatzeile hat die Werkzeugfarbe – dieselbe Aussage wie die Marke daneben. Das Modell steht nur als Text da | `AgentStatusDot`, `AgentToolColor` |
| A11 | Im Balken steht „Opus xhigh“; das gibt es nur bei breiten Abschnitten und doppelt, was Farbe und Höhe sagen sollen | `AgentsHistoryView` Z. ~212 |
| A12 | Aufgeklappt ist jede Agentenzeile eine eigene Fläche wie die Chatzeile; nur 24 pt Einzug zeigen, wozu sie gehört | `AgentsView` Agentenzeile |
| A13 | Reiter `All`: eine flache Liste, der Rechner steht als graues Wort in jeder Zeile („Mac“, „mbp“) und nimmt dem Titel 50 pt; Fernzeilen schreiben das Modell klein („opus · high“) | `AgentsLayout.allRows`, `remoteLabel`, `AgentHostName` |

Bewusst **nicht** angefasst: Reserve-Lücken (Regel „kein Springen“), Last-Block, Zeilenhöhe 40, Reiter, Schriftgrößen, Farben der Marken.

### 1.2 Codex-Sitzungsdateien (zwei `leser`-Läufe + Stichprobe des Hauptchats an den drei jüngsten Dateien)
- Ablage `~/.codex/sessions/<Jahr>/<Monat>/<Tag>/rollout-<Ortszeit>-<id>.jsonl`; 562 Dateien, Median 571 KB, Max 18,4 MB, **längste Zeile 17,2 MB**.
- Jede Zeile: `{ordinal, timestamp (ISO-8601, UTC, „Z“), type, payload{type?, …}}`. Dateiname trägt Ortszeit, die Zeilen UTC.
- Zeile 0 `session_meta` (22,7 KB in der Stichprobe): `payload.id`, `cwd`, `originator` („codex_exec“ 559×, „Codex Desktop“ 6×), `source`.
- `turn_context`: `payload.model` („gpt-6.1-sol“, „gpt-6-astra“), `payload.effort` (medium/high/xhigh). Stichprobe: Zeile 660 Byte.
- `event_msg` mit `payload.type` = `task_started` (711×), `task_complete` (695×, mit `duration_ms`), `turn_aborted` (2×). Der Zeitstempel der Zeile ist Beginn bzw. Ende des Turns.
- Der laufende Prozess hält seine Datei offen und hängt an (`lsof`: fd 39 bzw. 55). Die Sitzungs-ID steht nur bei `exec resume <id>` in den Argumenten.
- „Wartet auf dich“ gibt es bei `codex exec` nicht (`approval_policy` in allen 716 `turn_context` „never“).
- `event_msg/token_count` trägt `rate_limits.primary.used_percent` (Wochenfenster 10080 min, `resets_at`). Nicht Teil dieses Meilensteins ([Q5]).
- Codex-eigene Unteragenten (`thread_source: "subagent"`) kommen in 3 von 562 Dateien vor: nicht Teil dieses Meilensteins.

### 1.3 agy (Antigravity-CLI 1.5.9)
- `~/.gemini/antigravity-cli/brain/<UUID>/.system_generated/logs/transcript.jsonl`: 73 Dateien, Median 37 Zeilen, Max 1,0 MB.
  Zeile: `step_index, source (MODEL|USER_EXPLICIT|SYSTEM), type (GENERIC|PLANNER_RESPONSE|USER_INPUT|…), status, created_at (ISO, UTC), model, tool_calls, …`.
- Modell nur in `PLANNER_RESPONSE`: „gemini-4-hydrogen-high|xhigh|medium|low“ – die Stufe ist das letzte Glied des Namens.
- **Unbelegt:** ob `transcript.jsonl` während des Laufs wächst; welche UUID zu welchem Prozess gehört (der Prozess hält nur die Ordner
  `conversations/` und `presence/` offen, sein Log `log/cli-<Start>.log` trägt nicht immer eine UUID). → K0.
- Solo-Läufe (Hydrogen) tragen in `~/.claude/solo-daten/hydrogen/<Lauf>/stand.json` `agy_pid`, `modell`, `stufe`. Das ist ein Format des Solo-Projekts
  und wird hier **nicht** gelesen ([B7]).

## 2. Entscheidungen – Daten

**[B1] Umfang: beides.** (a) Läufe unter dem Claude-Chat, der sie gestartet hat (Zuordnung M-X2 bleibt), bekommen Bahn und vollständige Zeile.
(b) Eine eigenständige Codex-/agy-Zeile (Projektgruppe aus M-X1 oder ein einzelner Prozess) ist aufklappbar und bekommt denselben Streifen.
Verworfen: nur (a) – der Nutzer startet Codex auch ohne Claude-Chat, dort bliebe die Lücke.

**[B2] Lauf-Verzeichnis `RunLedger` (rein, im Speicher, nur Zahlen und Kennungen).** Der Sampler kennt jeden Lauf schon als Prozess. Neu merkt er je Lauf:
`key` = `"<pid>:<startMikrosekunden>"` (gleich der heutigen `SubagentInfo.id`), `tool`, `ownerID` (Chat-`id` der Zeile, unter der er steht:
Eltern-Chat oder Gruppe `codex-run:<pfad>`), `start` (Prozessstart), `lastSeen`, `end` (nil solange der Prozess lebt), `file` (Pfad + `FileIdentity` der
Sitzungsdatei, sobald bekannt), `timeline` ([B4]).
- Fortgeschrieben bei **jedem** Abtastlauf, auch bei geschlossenem Fenster im Hintergrundtakt (`AgentCadence.background`, 15 s; dort läuft die
  Klassifizierung für die Menüleisten-Zahl ohnehin, es kommt kein Lesezugriff hinzu). Im Takt `.off` (AI-Item ausgeblendet, kein Fernbedarf) gibt es
  keinen Abtastlauf: Das Verzeichnis ruht, Läufe, die in dieser Zeit beginnen und enden, fehlen danach. Fehlt ein Prozess erstmals, gilt `end` = Zeit dieses Laufs; trägt die Datei ein späteres `task_complete`/`turn_aborted`, gilt dessen Zeit.
- Höchstens 64 Einträge; ein Eintrag fällt 60 min nach `end` heraus. Bei 64 fällt der mit dem ältesten `end` zuerst.
- Folgen, bewusst hingenommen (das Verzeichnis kennt nur, was der Sampler als Prozess gesehen hat):
  (1) Nach einem Neustart von Headroom fehlen die **beendeten** Läufe der letzten Stunde; laufende sind sofort wieder da.
  (2) Ein Lauf, der ganz zwischen zwei Abtastläufen liegt (kürzer als 3/10/15 s je Takt), erscheint nie.
  (3) Ein beendeter Lauf ist nur sichtbar, solange die Zeile seines `ownerID` existiert. Unter einem Claude-Chat ist das der Normalfall. Eine
  eigenständige Lauf-Zeile verschwindet wie heute mit ihrem letzten Prozess, ihr Verlauf mit ihr; es gibt keine Zeilen für Vergangenes.
  Verworfen: Ordner `~/.codex/sessions/<heute>` nach beendeten Läufen durchsuchen (bis 60 Dateien öffnen, Eltern-Chat nicht mehr bestimmbar).

**[B3] Prozess → Sitzungsdatei (Codex).** Einmal je Lauf, auf der Sampler-Queue, nur bei aufgeklappter Zeile und sichtbarem Fenster:
Offene Dateien des Prozesses lesen (`proc_pidinfo(PROC_PIDLISTFDS)`, je Vnode-fd `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)`); genommen wird der
erste Pfad, der [B8] besteht. Noch keine Datei offen → nächster Abtastlauf, höchstens 8 Versuche, danach gilt der Lauf als „ohne Datei“.
Das ist derselbe Weg, auf dem `lsof` die Datei zeigt (§1.2), und er gilt auch für `exec resume` und über Mitternacht, weil er nicht am Dateinamen hängt.
**Es gibt keinen Rückfall über Dateinamen oder `cwd`:** Zeigt K0, dass dieser Weg in Swift nicht geht, kommt der Punkt zurück zum Nutzer.
Ohne Datei: Bahn aus `start … end` in Werkzeugfarbe, mittlere Dicke, Zeile ohne Modell und Stufe.

**[B4] Lauf-Zeitleiste aus der Codex-Datei (`RolloutScan`, rein).** Gleiche Byte-Zustandsmaschine wie `TranscriptScan` (Tiefe, Zeichenkette, Escape),
eigenes Feldprofil. Erfasst werden **nur**: Tiefe 1 `timestamp`, `type`; Tiefe 2 `payload.type`, und nur in Zeilen mit `type == "turn_context"`
`payload.model`, `payload.effort`. Je Wert höchstens 64 Byte. Alles andere wird übersprungen, nie kopiert, nie geloggt. Zeile 0 wird nicht gebraucht.
- Turn = `task_started` bis zum nächsten `task_complete` oder `turn_aborted`; ein offener Turn läuft bis jetzt, solange der Prozess lebt, sonst bis `end`.
- Modell und Stufe gehören zum Turn: das letzte `turn_context` vor seinem Ende. Die Zeile nennt Modell und Stufe des jüngsten Turns.
- **Nur die eigene Laufzeit:** Turns, die vor `start − 2 s` des Prozesses enden, werden verworfen; ein Turn, der davor beginnt, wird auf `start` gekürzt.
  So trägt ein `exec resume` nicht die Turns des früheren Prozesses derselben Datei noch einmal.
- Ergebnis `RunTimeline`: höchstens 40 Turns `(start, end?, aborted, model?, effort?)` (Modell als geprüfter Anzeigename nach [B10]), Lese-Stelle.
  Zeitstempel in der Zukunft → jetzt; rückwärts laufend → der größte bisherige; kaputte Zeile → bis zum Zeilenende überspringen.
- Lesen: Erstaufbau rückwärts in 256-KB-Sprüngen bis zu einer Zeile älter als 60 min oder älter als `start` (wie E12), dann nur der Zuwachs.
- Kommt in einem offenen Turn 10 min keine neue Zeile, gilt der Rest als „no activity“ (Schraffur wie E11, `staleAfter`).

**[B5] agy in zwei Stufen, K0 entscheidet.**
- **Stufe A** (K0 belegt: `transcript.jsonl` wächst während des Laufs **und** Prozess → UUID ist eindeutig bestimmbar): `AgyScan` liest auf Tiefe 1
  `created_at`, `source`, `type`, `model`. Turn = `USER_INPUT` bis zur letzten folgenden Zeile vor dem nächsten `USER_INPUT`; der letzte Turn läuft
  bis jetzt, solange der Prozess lebt und seine letzte Zeile jünger als 60 s ist, sonst endet er an seiner letzten Zeile. Modell = letztes `model` des
  Turns, Stufe = letztes Glied des Namens, wenn es `low|medium|high|xhigh|max` ist. Einen Zustand „wartet auf dich“ gibt es für agy nicht; Lücken sind Pause.
  Die Karte K5 entsteht erst nach K0 und übernimmt dessen Messwerte (z. B. wie spät das Transkript nachläuft) in diese Regel.
- **Stufe B** (sonst): keine Datei. Nur Läufe **unter einem Claude-Chat** (das sind die nicht interaktiven Läufe aus dem Starter) bekommen eine Bahn:
  `start … end` des Prozesses, Blau, mittlere Dicke, ohne Schraffur; Zeile „agy · run · since 12:07 (9 min) · Working“. Eine eigenständige
  agy-Zeile bekommt in Stufe B keinen Streifen (ein tagelang offenes agy im Terminal sähe sonst wie eine Stunde Arbeit aus).
Die Ansicht ist für beide Stufen dieselbe; Stufe B zeigt weniger, nicht etwas anderes.

**[B6] Interaktive Codex-Sitzungen.** Interaktiv ist ein Lauf, dessen **Prozess** kein `codex exec` ist (die Unterscheidung trifft der Klassifizierer
schon heute für den Zeilentyp „codex exec“); die Datei entscheidet das nicht, denn ein `exec resume` kann eine Desktop-Datei fortsetzen.
Nur dort gilt zwischen `task_complete` und dem nächsten `task_started` „wartet auf dich“, höchstens 5 min, danach Pause (gleiche Regel wie `waitCap`).
Bei `codex exec` und bei agy gibt es kein „wartet“.

**[B7] Kein Lesen von Solo-Daten.** `~/.claude/solo-daten` gehört dem Solo-Projekt („drei Besitzer“, `uebersicht-konzept.md` §2). Was Headroom von
einem Lauf wissen soll, kommt über die Startumgebung (M-X2, [V1]) – siehe [V3] in §8.

**[B8] Prüfung jeder Sitzungsdatei am geöffneten Objekt (Risiko).** Geprüft wird nicht der Pfad vor dem Öffnen, sondern die geöffnete Datei –
zwischen Prüfung und Öffnen liegt so nichts, das sich austauschen ließe:
1. Vorfilter am Text (spart das Öffnen): Dateiname passt auf `rollout-*.jsonl` bzw. `transcript.jsonl`, Pfad ≤ 1024 Byte.
2. `open` mit `O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC`.
3. Am Deskriptor: `fstat` → reguläre Datei, Besitzer = eigener Nutzer, **`st_nlink == 1`** (kein harter Link); `fcntl(F_GETPATH)` → der tatsächliche
   Pfad des geöffneten Objekts liegt unter dem aufgelösten `~/.codex/sessions/` bzw. `~/.gemini/antigravity-cli/brain/` und trägt denselben Dateinamen.
4. Gelesen wird nur über diesen Deskriptor; `FileIdentity` (Gerät, Inode) wird gemerkt, bei Abweichung im nächsten Lauf wird neu geprüft.
Besteht ein Punkt nicht: schließen, Lauf gilt als „ohne Datei“. Pfade aus dem fremden Prozess sind Eingaben eines Angreifers: nie in Log, Socket, SSH
oder Tooltip. Einordnung: Selbst eine falsche Datei gäbe nur Zeitstempel und geprüfte Aufzählungswerte her ([B4], [B10]), nie Text.

**[B9] Aufgabe eines Laufs.** Aus Codex- und agy-Dateien wird **kein** Text gelesen (anders als E13b beim Claude-Hauptchat). Die Zeile zeigt als
Aufgabe den Wert der Umgebungsvariable `HEADROOM_TASK`, wenn der Starter sie setzt ([V3]); gelesen mit dem strengen Parser `LaunchEnvironment`,
dann `AgentText.clean`, `SecretRedaction`, höchstens 40 Zeichen. Fehlt sie: „run“ („codex run“, „agy run“).
Das ist eine **Abweichung von `codex-unter-claude.md` E9**, das genau zwei Umgebungswerte erlaubt (PID, Sitzungs-ID); sie wird erst mit der eigenen
Risiko-Karte K10 gebaut, und erst, wenn Solo die Variable setzt. Bis dahin bauen alle Karten mit „run“.

**[B10] Modellnamen.** `ModelName.display` baut wie heute den Namen aus geprüften Teilen neu, nie den Rohtext: `gpt-<Ziffern[.Ziffern]>-<familie>` →
„Sol“, „Astra“ (Familie: nur Buchstaben, 2–12, groß geschrieben); `gemini-<Ziffern>-<familie>[-<stufe>]` → „Hydrogen“. Unbekannt → nil, die Zeile
nennt dann nur Stufe und Zeit. Stufen außerhalb `low|medium|high|xhigh|max` → nil.

## 3. Entscheidungen – Darstellung der Läufe

**[B11] Bahnen.** Ein Lauf belegt eine der bis zu drei Agent-Bahnen, gepackt mit den Claude-Subagenten nach Beginn (ein Topf, heutige Packregel,
Überlauf „+n“). `AgentLane` bekommt `tool: AgentTool` (Vorgabe `.claude`) und statt eines Blocks optional die Turns: Ein Codex-Lauf mit mehreren
Turns zeichnet je Turn ein Stück, dazwischen nichts. Maße unverändert (`HistoryGeometry`: Band 12, Bahn 4, Abstand 2).
- **Farbe:** Claude-Subagent = Modellton (`HistoryPalette`, unverändert). Codex = `AgentToolColor.codex` (#10A37F), agy = `AgentToolColor.agy` (#4285F4).
  Die Regel „Werkzeugfarben stehen nicht im Streifen“ fällt damit für Codex und agy; Claude-Orange bleibt draußen.
- **Dicke = Stufe** wie bei Subagenten (drei Dicken; ohne Stufe die mittlere).
- **Prüfpflicht Farbe (Abnahme K6):** Blau (agy) liegt im Farbton zwischen Sonnet und Haiku; der Kommentar an `HistoryPalette` nennt ΔE ≈ 35 zwischen
  Haiku und agy-Blau. K6 rechnet wie dort in CIE-Lab (ΔE 1976, D65) alle Paare der sieben Töne in vier Sichten (normal, Protan-, Deutan-, Tritan-
  Simulation) und legt die Tabelle in `messung-mu2b.md` ab. Verlangt: Grün und Blau haben zu jedem anderen Ton und zueinander ΔE ≥ 30 in Normalsicht
  und ΔE ≥ 20 in jeder Simulation, und ΔE ≥ 43 zu `Nebula.void` (der Wert, den die Palette heute zusagt). Verfehlt Blau das, wird nur der Bahn- und
  Punkt-Ton von agy aufgehellt (die Marke bleibt #4285F4) und der neue Wert hier und im Kommentar nachgetragen; reicht auch das nicht, zurück zum Nutzer.
  Der Kommentar an `HistoryPalette` („Nicht `AgentToolColor`…“, „Beschriftung ‚Opus high‘“) wird in K6 bzw. K7a berichtigt.

**[B12] Eigenständige Zeile (Fall b).** Aufklappbar, solange sie mindestens einen laufenden Lauf hat (wie heute, `canExpand`); mit dem letzten Prozess
verschwindet sie ([B2] Folge 3). Das Band (12 pt) zeigt die Arbeitszeit der
Zeile selbst: die Vereinigung der Turns aller ihrer Läufe in Werkzeugfarbe, Höhe = höchste Stufe im Abschnitt. Hat die Zeile in der Stunde mehr als
einen Lauf, stehen die Läufe zusätzlich als Bahnen darunter; bei genau einem Lauf entfallen die Bahnen (sie wären das Band noch einmal).
Summenzeile: Minuten je Modell („Sol 14 min · Astra 3 min“), ohne Modell „Codex 14 min“ bzw. „agy 9 min“.

**[B13] Agentenzeile eines Laufs** (ersetzt E7 aus `codex-unter-claude.md`):
```
● codex  K4 Tests ergänzen                                  (Zeile 1: Werkzeug klein geschrieben, dann Aufgabe nach [B9])
  Sol · medium · since 12:02 (14 min) · Working             (Zeile 2: Modell · Stufe · Zeitraum · Tätigkeit)
○ codex  K2 Scanner
  Sol · medium · 11:42–11:50 (8 min)                        (beendet: Ring, gedimmt, in `pastAgents`)
```
Fehlende Teile entfallen samt Trennpunkt (kein „—“). Reihenfolge der laufenden Zeilen wie heute (`codex-unter-claude.md` E6, `RunNesting`):
Claude-Agenten, dann Codex-Läufe, dann agy-Läufe. Danach die beendeten, jüngstes Ende zuerst, Agenten und Läufe gemischt.
Grenze `maxAgentRows = 8`, danach „+ n earlier“.

**[B14] Unter der Maus.** Bahn eines Laufs: „codex · Sol · medium · Working · 12:02–now · 14 min“, zweite Zeile die Aufgabe nach [B9] oder leer.
Die zugehörige Listenzeile wird hervorgehoben wie bei Subagenten. `AgentsLayout.historyHit` bleibt, es trifft Turn-Stücke wie Blöcke.

## 4. Feinschliff der Ansicht

**[D1] Punkt = Modell, in jeder Zeile.** Die Marke sagt das Werkzeug, der Punkt sagt, wer rechnet – mit demselben Ton wie im Streifen und in der Legende.
- Chatzeile (lokal und fern): arbeitet der Chat, trägt der Punkt den Modellton (`HistoryPalette`), bei Codex Grün, bei agy Blau. Ist das Modell
  unbekannt, bleibt die Werkzeugfarbe wie heute. Form und Bewegung bleiben: arbeitet = gefüllt und pulsierend, wartet = gefüllt grau ohne Ton
  (es rechnet niemand), idle = Ring grau, „left running“ wie heute.
- Agentenzeile: laufend gefüllt im Ton ihrer Bahn, beendet ein Ring im selben Ton. Claude-Agent ohne bekanntes Modell: `HistoryPalette.other`
  (wie seine Bahn). Ein Lauf ist immer Grün bzw. Blau, ob sein Modell bekannt ist oder nicht (wie seine Bahn).
- Speicherbalken und Marke behalten die Werkzeugfarbe.

**[D2] Unterzeile der Chatzeile ohne Abschneiden.** `AgentsLayout.detail` liefert drei Fassungen, die Ansicht nimmt die erste, die passt (`ViewThatFits`):
1. `Sonnet 5.5 · medium · Editing · for 12 min` 2. `Sonnet · medium · Editing · for 12 min` 3. `Sonnet · medium · Editing`.
Der Platzhalter „—“ entfällt überall. „n agents working“ steht nur bei **zugeklappter** Zeile, dann vor der Zeitangabe.

**[D3] Summenzeile ohne Abschneiden.** `HistoryText.summaryLine` liefert drei Fassungen (`ViewThatFits`):
1. `Fable 9 min · Opus 26 min · Sonnet 12 min · waited for you 8 min · paused 5 min`
2. `Fable 9 · Opus 26 · Sonnet 12 min · waited 8 min` (Einheit einmal je Gruppe, „paused“ entfällt, „delegated“ bleibt als „delegated 4 min“)
3. die zwei Modelle mit den meisten Minuten und `waited 8 min`.
Die Summe nennt Minuten je Modell **ohne Stufe**. Das weicht von `uebersicht-konzept.md` §2a und E13 ab („Modell und Stufe“) und ist der Stand
seit dem Nutzerwunsch vom 2026-11-17 (Commit e39783d); die Stufe steht in den Zeilen und unter der Maus.

**[D4] Legende erklärt Farbe und Höhe und nennt nur, was zu sehen ist.** Links die Töne in fester Reihenfolge Fable, Opus, Sonnet, Haiku, Codex, agy,
Other; gezeigt werden nur Töne, die in einem sichtbaren Streifen oder an einem sichtbaren Punkt vorkommen. Rechts eine kleine Treppe aus vier Balken
(2, 4, 6, 8 pt hoch, je 3 pt breit) mit dem Wort „effort“: Höhe = Stufe. Ist danach noch Platz, folgen die Formen „▬ main chat“ und „═ agents“;
sonst entfallen sie zuerst, dann die Treppe (`ViewThatFits`, drei Fassungen). Höhe bleibt `legendHeight = 14`, die Legende ändert nie die Fensterhöhe.
Die Legende steht, sobald ein Streifen sichtbar ist (wie heute).

**[D8] Keine Schrift im Balken.** Die Beschriftung im Abschnitt („Opus xhigh“) entfällt ersatzlos; `HistoryGeometry.labelWidth` wird frei.
Modell = Farbe, Stufe = Höhe, beides erklärt [D4]; genau steht es in der Unterzeile des Chats (jetzt), in den Agentenzeilen und unter der Maus (E13b).

**[D9] Ein Rahmen je Chat.** Der aufgeklappte Chat und alles, was zu ihm gehört (Streifen, Achse, Summenzeile, Agenten- und Lauf-Zeilen, „+ n earlier“),
liegen auf **einer** Fläche (Weiß 4 %, Radius 6) mit **einem** Rahmen: bei Hauptchats der heutige gestrichelte Rahmen, jetzt um den ganzen Block
statt nur um die Kopfzeile; bei anderen Zeilen nur die Fläche. Agentenzeilen verlieren ihre eigene Fläche; unter dem Zeiger hellt die Zeile wie heute auf.
Zeilenhöhen, Einzug und Reihenfolge bleiben, die Fensterhöhe ändert sich nicht. Bau-Hinweis: Jede Zeile zeichnet ihr Stück des Rahmens selbst
(oben, Mitte, unten), damit die Liste zeilenweise bleibt und kein Überlagern nötig ist. Zugeklappt sieht jede Zeile aus wie heute.

**[D10] Rechner als Überschrift.** Im Reiter `All` stehen die Zeilen **je Rechner gruppiert** unter der Rechnerzeile, die es heute schon in den
Einzelreitern gibt (Name, zwei Punkte, Compute %, RAM, Watt), ergänzt um „n working“ (Zählung wie Kopfzeile, nur dieser Rechner).
- Reihenfolge: This Mac, dann die Rechner in der Reihenfolge der Einstellungen. In einem Rechner die heutige Reihenfolge (arbeitet, wartet, idle, left running).
- Rechner ohne Zeilen: nur die Überschrift. Rechner ohne Daten: Überschrift gedimmt mit dem heutigen Hinweis des Einzelreiters.
- Die Spalte mit dem Rechnernamen in jeder Zeile (`AgentHostName`) entfällt; der Titel bekommt die Breite.
- Grenze `maxAllRows` (8 in der Blase, 40 im Board) gilt für die Chatzeilen insgesamt; was nicht passt, steht je Rechner als „+ n more“.
  Überschriften zählen in die Reserve (`AgentsLayout.needed`), damit nichts springt. Der Last-Block bleibt dem Reiter des Rechners vorbehalten.
- Fernzeilen benutzen dieselbe Schreibweise wie lokale, mit dem, was das Fernprotokoll heute liefert: Modell über `ModelName` (groß geschrieben),
  Stufe, „n agents working“. Die Tätigkeit („Editing“) kommt vom Fernrechner nicht (`QueryState` schließt `activity` vom Export aus) und bleibt weg;
  das Protokoll wird hier nicht erweitert. Aufklappen, Streifen und Agentennamen gibt es für Fernrechner weiterhin nicht (M-N1/E13).
- Folge für M-Ü3: Die dort geplante Geräteleiste (E14) besteht aus diesen Überschriften; neu bleibt für M-Ü3 nur der Verteilungsbalken und die Kapazität.

**[D5] Kopfzeile ohne Nullen.** Teile mit 0 entfallen: „3 agents working“ statt „0 chats · 3 agents working“; ganz ohne Arbeit „No agents working“.

**[D6] „Waiting for you“ heller.** Die Tätigkeit „Waiting for you“ steht in der Unterzeile in `Nebula.ink` (Rest der Unterzeile bleibt `Nebula.mute`).
Der Punkt bleibt grau gefüllt (ein weißer Punkt wäre vom Fable-Ton nicht zu unterscheiden). Keine neue Farbe, kein Pulsieren.

**[D7] Hilfeseite.** Abschnitt „What is the strip under an open chat?“ in `ExplanationView.swift` um zwei Sätze ergänzt: Läufe von Codex und agy
stehen als grüne und blaue Bahnen; der Punkt einer Zeile zeigt das Modell in der Farbe der Legende; die Höhe im Balken ist die Stufe.

## 5. Leichtgewicht (hartes Kriterium, Tor M-Ü0 gilt unverändert)

- Kein neuer Timer. `RunLedger` läuft im vorhandenen Abtastlauf mit (Schleife über schon klassifizierte Wurzeln, keine Datei, kein Systemaufruf).
- Dateien werden nur gelesen, wenn die Zeile aufgeklappt und das Fenster sichtbar ist, in denselben Abtastläufen wie die Claude-Transkripte
  (`readsTranscripts`: `.foreground`, `.pinned`) und aus demselben Topf `historyBytesPerRun = 2 MiB` je Abtastlauf (`AgentSampler.swift` Z. 143).
  Eine weitere Taktung gibt es heute nicht und wird nicht eingeführt (`historyStep` = 15 s rundet nur die Ausgabe).
- **Aufteilung des Topfs (neu, K4):** Haben Lauf-Dateien etwas zu lesen, steht ihnen je Abtastlauf mindestens ein Viertel zu (512 KiB), den Claude-
  Transkripten der Rest; was eine Seite nicht braucht, bekommt die andere. Unter den Lauf-Dateien: laufende vor beendeten, dann die am längsten
  nicht gelesene. Ist der Topf leer, wartet der Rest; die Bahn steht solange aus der Prozesslaufzeit da. So verhungert keine Seite.
- Offene Dateien eines Prozesses ([B3]) werden höchstens einmal je Abtastlauf und nur für **einen** Lauf abgefragt; Kosten misst K0.
- Speicher (Schätzung, K9 misst): 64 Einträge × (≤ 40 Turns × ≤ 32 Byte + Pfad ≤ 1024 Byte + Verwaltung) < 200 KB; der 256-KB-Puffer wird mit dem
  Claude-Leser geteilt.
- Eine 17-MB-Zeile kostet höchstens den Rest des Topfs dieses Laufs und keinen Speicher (Überspringen ohne Kopie); der Leser merkt sich die Stelle.
- Abnahme am Gerät (K9): angeheftet ≤ 1,5 % CPU im 30-s-Mittel und ≤ 40 MB Mittel / 60 MB Spitze über 1 h mit einem aufgeklappten Chat und
  drei Läufen. Wird das verfehlt: zurück zum Nutzer, nicht still anheben.

## 6. Sicherheit und Datenschutz (Skill `risiko`)

- Sitzungsdateien enthalten Eingaben, Antworten, Befehlsausgaben und Geheimnisse. Headroom liest daraus nur die in [B4]/[B5] genannten Felder.
  Tests belegen mit einer Vorlage, die Geheimnis-Muster in jedem nicht erfassten Feld trägt, dass kein solches Byte im Ergebnis steht.
- Der Verlauf der Läufe bleibt im Arbeitsspeicher; er geht nicht über Socket, SSH oder in eine Datei (wie M-Ü2). `headroom-query` bleibt unverändert.
- Kein Schreibzugriff auf `~/.codex` oder `~/.gemini`; kein Sperren der Dateien; Lesefehler jeder Art → „ohne Datei“, nie Absturz, nie Wiederholung im selben Lauf.
- `HEADROOM_TASK` ist fremder Text: Parser, Reinigung, Schwärzung, Längengrenze nach [B9]; nie über Socket/SSH.
- Karten, die Dateien oder fremde Prozesse lesen (K2, K3, K5 in Stufe A), sind Risiko-Karten: Tests zuerst, danach `zweitblick`.

## 7. Datei-Landkarte

| Datei | Änderung |
|---|---|
| `Sources/Headroom/RolloutScan.swift` (neu) | Feldprofil Codex, `RunTimeline`, Turn-Regeln [B4], [B6] |
| `Sources/Headroom/AgyScan.swift` (neu, nur Stufe A) | Feldprofil agy [B5] |
| `Sources/Headroom/RunLedger.swift` (neu) | Verzeichnis [B2], Ablauf, Grenze 64 |
| `Sources/ProcessCore/OpenFiles.swift` (neu) | offene Vnode-Pfade eines Prozesses [B3] |
| `Sources/Headroom/RunFile.swift` (neu) | Öffnen und Prüfen am Deskriptor [B8] |
| `TranscriptScan.swift`, `TranscriptHistory.swift` | Zustandsmaschine und Leser so teilen, dass ein zweites Feldprofil möglich ist; Verhalten für Claude unverändert (bestehende Tests bleiben grün) |
| `HistoryRules.swift` | `AgentLane.tool`, Turn-Stücke, Summen je Modell für [B12], drei Fassungen [D3] |
| `AgentSampler.swift` | Ledger fortschreiben, Lauf-Dateien im Topf lesen, Bahnen und `pastAgents` der Läufe in den Chat legen |
| `RunNesting.swift`, `AgentClassifier.swift` | Lauf-`SubagentInfo` mit Modell und Stufe; Kennzeichen „interaktiv“ je Lauf [B6] |
| `Sources/ProcessCore/LaunchEnvironment.swift` | nur K10: `HEADROOM_TASK` [B9] |
| `AgentWork.swift` | `ModelName.display` für `gpt-…`/`gemini-…` [B10] |
| `AgentsLayout.swift` | `canExpand` für [B12], `detail` in drei Fassungen [D2], Zeilentext [B13], Kopf [D5], `allRows` je Rechner und Reserve [D10], `remoteLabel` |
| `AgentsHistoryView.swift`, `AgentsView.swift` | Töne [B11], Punkt [D1], Legende [D4], Wartezustand [D6], Balken ohne Schrift [D8], Rahmen [D9], Rechner-Überschrift [D10], `ViewThatFits` |
| `ExplanationView.swift` | [D7] |
| `Tests/HeadroomTests/` | je Baustein eigene Tests; `SnapshotTests`: `history-runs`, `history-standalone-codex`, `history-agy-b`, `agents-waiting`, Engstellen für [D2]/[D3] |

## 8. Schnitt in Karten (Hinweise für `kartenplaner`; Karten entstehen am dann aktuellen Code)

| Karte | Inhalt | Ausführer | Fertig wenn |
|---|---|---|---|
| K0 | Messung, nur lesend, Ergebnis `messung-mu2b.md`: (a) liefert `proc_pidfdinfo` den rollout-Pfad eines laufenden `codex exec` und eines Codex-Desktop-Prozesses, Kosten je Aufruf; (b) wächst agy-`transcript.jsonl` während eines Laufs, lässt sich Prozess → UUID eindeutig bestimmen (Kandidaten: Startzeit, `presence/<UUID>.lock`, `log/cli-<Start>.log`); (c) Lesezeit `RolloutScan`-Profil (Prototyp außerhalb des Repos) an den 10 größten Dateien bei 2 MiB je Schritt; (d) Namen (nur Namen) der Umgebungsvariablen eines Solo-Laufs mit Präfix `SOLO`/`HEADROOM`/`CLAUDE` | Sol medium | Datei nennt je Punkt Messwert und Urteil; Tor: agy Stufe A oder B; [B3] geht in Swift oder der Punkt kommt zurück zum Nutzer |
| K1 | [B10] Modellnamen, `AgentLane.tool`, Ton-Auswahl als reine Funktion | Sol low | Tests für beide Namensformen, Unbekanntes → nil |
| K2 ⚠ | `RolloutScan` + `RunTimeline` ([B4], [B6]); Zustandsmaschine teilen | Sol medium `--risiko` | Tests zuerst: Turns, Abbruch, offener Turn, Modellwechsel zwischen zwei Turns, Kürzen auf die eigene Laufzeit (`resume`), Datei ohne `turn_context`, UTC-Zeitstempel gegen Ortszeit, 17-MB-Zeile ohne Speicherwachstum, Geheimnis-Vorlage, kaputte Zeile; danach `zweitblick` |
| K3 ⚠ | `OpenFiles`, `RunFile` ([B3], [B8]) | Sol medium `--risiko` | Tests zuerst, je einer: Symlink als Datei, Symlink im Elternpfad, harter Link (`st_nlink == 2`), Pfad außerhalb, fremder Besitzer, FIFO, Datei nach dem Öffnen ersetzt (Inode wechselt), kein Treffer, 8 Versuche erschöpft; danach `zweitblick` |
| K4 | `RunLedger` + Sampler ([B2], §5): Bahnen, `pastAgents`, Topf-Aufteilung | Sol medium | Tests: Ende erkannt (Prozess fehlt), Ablauf nach 60 min, Grenze 64, Lauf nie gesehen → kein Eintrag, Zeile des `ownerID` fehlt → nichts gezeichnet und kein Absturz, `resume` kürzt auf die eigene Laufzeit, Topf nie überschritten, Viertel-Regel (beide Seiten kommen in jedem Lauf voran), Claude-Verlauf unverändert (bestehende Tests grün) |
| K5 (⚠ in Stufe A) | agy nach K0-Tor ([B5]); die Karte entsteht erst nach K0 | Sol medium | Stufe A: Tests wie K2 plus offener Turn (60-s-Regel) und „kein wartet“; Stufe B: Bahn nur unter einem Claude-Chat, eigenständige agy-Zeile ohne Streifen |
| K6 | Ansicht Läufe: [B11]–[B14], [D1], [D4], Farbprüfung | `oberflaeche` (Logik in `AgentsLayout` vorher Sol low) | Snapshots `history-runs`, `history-standalone-codex`, `history-agy-b` entsprechen der Skizze; Farbprüfung dokumentiert |
| K7a | Feinschliff [D2], [D3], [D5], [D6], [D8] und [D1] für Chatzeilen | `oberflaeche` (Texte in `AgentsLayout`/`HistoryText` vorher Sol low) | Snapshots der Engstellen ohne „…“; Texttests für alle drei Fassungen; kein Text mehr im Balken |
| K7b | [D9] Rahmen je Chat, [D10] Rechner als Überschrift (`allRows`, Reserve, Fernzeilen-Text) | Sol medium (Layout-Regeln, Tests), dann `oberflaeche` | Tests: Gruppierung, Reihenfolge, „+ n more“ je Rechner, Reserve zählt Überschriften, leerer und fehlender Rechner; Snapshots `agents-tabs-all`, `history-board` entsprechen der Skizze; Fensterhöhe in allen bestehenden Snapshots unverändert außer `All` |
| K8 | [D7], `ueberblick.md`, `ARCHITECTURE.md` | Hauptchat | Hilfeseite nennt Bahnen der Läufe, Punkt = Modell, Höhe = Stufe (Snapshot `explanation-strip`); `ARCHITECTURE.md` beschreibt Feld-Positivliste [B4]/[B5], Dateiprüfung [B8], Lebensdauer [B2] und Topf-Aufteilung; `codex-unter-claude.md` E6/E7 und `uebersicht-konzept.md` O4 verweisen auf dieses Konzept |
| K9 | Gerätemessung angeheftet (§5), Meilenstein-Review (Astra `pruefen` high, `zweitblick` für den Codex-Bau) | Nutzer + Hauptchat | Tor M-Ü0 eingehalten oder zurück zum Nutzer |
| K10 ⚠ (später) | Aufgabe aus `HEADROOM_TASK` ([B9]): `LaunchEnvironment`/`ClaudeLaunch` um ein Feld erweitern. Erst wenn Solo [V3] umgesetzt hat | Sol medium `--risiko` | Tests zuerst: fehlt, leer, 41 Zeichen, Steuerzeichen, NUL, Geheimnis-Muster, doppelt gesetzt, Wert nie in Socket/SSH/Log; danach `zweitblick` |

Reihenfolge: **K7a → K7b** zuerst (sie hängen nicht an K0–K5, der Nutzer sieht früh ein Ergebnis und kann die Richtung drehen; [D1] und [D4] zunächst
mit den Claude-Tönen, K6 ergänzt Grün und Blau), parallel dazu K0; danach K1 → K2, K3 (parallel, getrennte Dateien) → K4 → K5 → K6 → K8 → K9.
K7a/K7b und K6 ändern dieselben Ansichtsdateien: nie gleichzeitig.
Testbefehl überall `swift test` (Stand 742 Tests, 13 übersprungen, 0 Fehler); Bilder mit `HEADROOM_SNAPSHOTS` nach `ueberblick.md`.

**[V3] Vorschlag an das Solo-Projekt (dort entscheiden, hier wird nichts geändert):** `starter.py` und `hydrogen.py` setzen für jeden Lauf
`HEADROOM_TASK=<Kurzname der Aufgabe, höchstens 40 Zeichen, z. B. Kartenkennung und Titel>`. Ohne das steht in der Zeile „codex run“.

## 9. Annahmen und offene Fragen

| Nr. | Punkt | Vorgabe, wenn keine Antwort kommt | Stand |
|---|---|---|---|
| Q1 | Farbe der Läufe: Werkzeugfarbe (Grün/Blau) statt eigener Töne je Codex-/Gemini-Modell | Werkzeugfarbe | angenommen |
| Q2 | Aufgabe eines Laufs nur über `HEADROOM_TASK` ([V3]); kein Text aus Codex-/agy-Dateien | so; bis Solo es setzt „codex run“ | angenommen |
| Q3 | Feinschliff [D1]–[D10] im selben Meilenstein, und zwar zuerst (K7a, K7b vor dem Codex-Teil) | ja | angenommen |
| Q8 | Punkt der Chatzeile wechselt von der Werkzeugfarbe zum Modellton ([D1]) | ja | angenommen |
| Q9 | Reiter `All` je Rechner gruppiert statt einer flachen Liste nach Zustand ([D10]) | ja | angenommen |
| Q10 | Beschriftung im Balken entfällt, Legende mit Treppe „effort“ ([D8], [D4]) | so (Nutzer 2026-11-17) | beantwortet |
| Q4 | Zeiger auf einer Listenzeile hebt umgekehrt ihre Bahn hervor | später | offen |
| Q5 | Codex-Wochenlimit (`used_percent`, steht in derselben Datei) im Fuß anzeigen | später, mit M-R1 (Routing) | offen |
| Q6 | Budget 2 MiB je Abtastlauf (aus M-Ü2 K3b) | gilt weiter, bis der Nutzer es ändert | offen (alt) |
| Q7 | Codex-eigene Unteragenten als eigene Bahnen | nein (3 von 562 Dateien) | angenommen |

## 10. Risiken

- **Format ändert sich** (Codex 0.162 → 0.169 zeigt schon Abweichungen in `session_meta`): Der Leser hängt nur an vier Feldnamen; fehlen sie, entsteht
  eine Bahn ohne Modell (Rückfall wie „ohne Datei“), kein Fehler. Test mit einer Vorlage ohne `turn_context`.
- **Falsche Zuordnung Prozess → Datei** zeigte Modell und Zeiten eines anderen Laufs: Der Weg über die offene Datei ist exakt; einen zweiten,
  ungenaueren Weg gibt es nicht. Im Zweifel keine Datei.
- **Blau neben Sonnet und Haiku** schwer zu trennen: Prüfpflicht in [B11], Ausweg festgelegt.
- **Mehr Zeilen** im aufgeklappten Chat: Grenze 8 bleibt; die Fensterhöhe wächst nicht über das heutige Maximum.

## 11. Prüfung

**Review S5, Sol `pruefen` high (2026-11-17, Lauf `20261117-123201-pruefen-s5`): 23 Befunde, 3 hoch; alle 23 stimmen, alle eingearbeitet.**
Vom Hauptchat am Code gegengeprüft: 3, 14, 16, 17 (`AgentSampler`, `RunNesting`, `QueryState`); die übrigen folgen aus dem Konzepttext selbst.
| Befund | Schwere | Erledigt durch |
|---|---|---|
| 1 Wettlauf Prüfung/Öffnen, 2 harter Link | hoch | [B8] neu: Prüfung am geöffneten Deskriptor (`F_GETPATH`, `st_nlink == 1`), Tests in K3 |
| 3 eigenständige Zeile verschwindet mit dem letzten Prozess | hoch | [B2] Folge 3, [B12]: keine Zeilen für Vergangenes |
| 4 Lauf zwischen zwei Abtastläufen | mittel | [B2] Folge 2, Test in K4 |
| 5, 6, 10 Rückfall-Suche (resume, Mitternacht, `cwd` außerhalb der Positivliste) | mittel | Rückfall gestrichen ([B3]); K0 ist das Tor |
| 7 resume zählt alte Turns | mittel | [B4] „nur die eigene Laufzeit“ |
| 8 interaktiv aus Zeile 0 | mittel | [B6]: der Prozess entscheidet, `originator` wird nicht mehr gelesen |
| 9 Modell/Stufe je Turn fehlten im Datenmodell | mittel | [B4] `RunTimeline` |
| 11 `HEADROOM_TASK` ohne Karte, Abweichung von E9 | mittel | [B9], neue Karte K10 |
| 12 CPU-Ruhe-Erkennung gibt es nicht | mittel | [B5] Stufe B ohne Schraffur, nur unter einem Claude-Chat |
| 13 agy-Wartezustand undefiniert | mittel | [B5] Stufe A, [B6] |
| 14 Reihenfolge änderte E6 still | mittel | [B13] behält E6 |
| 15 Summe ohne Stufe gegen E13 | mittel | [D3] nennt die Abweichung (Nutzerwunsch, e39783d) |
| 16 Fern-Tätigkeit nicht im Protokoll | mittel | [D10] ohne Tätigkeit, Skizze berichtigt |
| 17, 18 Lesegrenzen, Verhungern | mittel | §5 berichtigt, Viertel-Regel, Test in K4 |
| 19 Farb-Abnahme ohne Grenzwert | mittel | [B11] mit ΔE-Werten |
| 20–23 Speicherrechnung, Punkt ≠ Bahn, Zählung in der Skizze, K8 ohne Abnahme | niedrig | §5, [D1], Skizze, K8 |
