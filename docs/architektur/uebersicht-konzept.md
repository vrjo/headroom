# Konzept „Agenten-Übersicht über alle Rechner“ (2026-11-16, Fassung 2)

Nur Planung: kein Code, keine Installation. Entscheidungen **[E]**, Offenes **[O]** mit Default, Vorschläge an andere Projekte **[V]**.
Gilt nach `CONCEPT-AI-DASHBOARD.md`, `CONCEPT-HEADROOM-NETZ.md` und `ai-dashboard-mn1.md`; wo es ihnen widerspricht, steht es in §9.
Skizze: `uebersicht-verlauf-skizze.svg` (gleicher Ordner). Prüfstand: §12.
Nachtrag 2026-11-16: Antworten des Nutzers eingearbeitet (iPhone über `vrjo.eu`, Windows später) – §0, §6 O5, §7, §8 V-S1, §9, §10, §11.
Nummern: `E…` ohne Vorsatz gehört zu diesem Dokument; `DASH-E…` meint `ai-dashboard.md`, `N1-E…` das M-N1-Detailkonzept, `Solo-E…` den Plan der Solo-Übersicht.

## 0. Kurzfassung

- **Drei Besitzer, zwei Oberflächen, ein Vertrag.** Headroom misst (Rechner, Prozesse, Agenten, Modell). Der Verteiler entscheidet
  (Kapazität, Sperren, Fernläufe). Solo weiß, wo das Projekt steht (Abschnitte, Karten, Verbrauch). Jede Tatsache hat genau einen
  Besitzer; die anderen lesen sie über eine versionierte, nur lesende Schnittstelle.
- **Zwei Oberflächen, nicht drei:** das **Board** in Headroom (Mac, immer sichtbar, leicht) und die **Solo-Übersicht** als einzige
  Web-Seite (iPhone, Browser). Headroom baut keine eigene Web-Seite und öffnet keinen Netzwerk-Port.
- **iPhone über `vrjo.eu` mit Passwort**, wie im Solo-Plan M6 (Nutzer 2026-11-16): Der Mac schiebt das Bild ausgehend auf den
  Server, kein Weg von außen auf den Mac; der letzte Stand bleibt auch bei zugeklapptem MacBook sichtbar. Aus Headroom gehen nur
  Zahlen hinaus (Positivliste in §7), nie Aufgabentexte, Pfade oder Prozessnamen.
- **Verlauf je Chat** entsteht bei Bedarf aus den Zeitstempeln des Transkripts (nur Strukturfelder, nichts wird gespeichert).
- **Fünf Pflichtangaben stehen immer an fester Stelle** (§2a): wer, mit welchem Modell und welcher Stufe, an welcher Aufgabe, wann,
  mit welcher Last – und wie es auf die Rechner verteilt ist. Stufe und Aufgabe stehen lesbar da, die Maus zeigt nur das Genauere.
- **Vor dem Dauerfenster steht das Budget:** Das offene Dashboard kostet heute 3,4 % eines Kerns (Ziel ≤ 1 %) und 34–35 MB (Ziel ≤ 30 MB).
  Ein dauerhaft sichtbares Fenster macht „offen“ zum Dauerzustand. Darum zuerst M-Ü0 (CPU **und** Speicher) mit Entscheidungstor;
  die Zählung im Kopf geht sofort.

## 1. Geprüfte Ausgangslage

| Thema | Tatsache | Fundstelle |
|---|---|---|
| Angeheftetes Fenster | Gibt es: `FloatingWindow.shared`, Ebene `.floating`, alle Spaces, über Vollbild, mit der Maus verschiebbar, bleibt beim Fokusverlust. | `FloatingWindow.swift:74–86` |
| … seine Grenzen | Zeigt `PopoverView`, also immer die **gerade gewählte** Ansicht (`model.metric`). Klick auf ein anderes Menüleisten-Item schaltet das Fenster um, Klick auf dasselbe schließt es. Lage nur im Speicher, nach Schließen weg. Pin-Knopf nur in der RAM/CPU-Ansicht. | `PopoverView.swift:13–23`, `MenuBarController.swift:652–653`, `FloatingWindow.swift:30, 143`, `NebulaView.swift:1560` |
| Zählung | Menüleiste „n agents“ = arbeitende Hauptchats (`status == busy`) + laufende Subagenten. Hauptchats zählen also schon mit. Codex/agy mit Prozess-Tätigkeit stehen in der Gruppe „arbeitet“, zählen aber nicht. Im Dashboard-Kopf steht keine Zahl. | `MenuBarImages.swift:277–297`, `MonitorModel.swift:1186`, `AgentsLayout.swift:72–79` |
| Aufklappen | `expandedAgentChats` wird beim Schließen geleert und für Chats ohne laufende Agenten gestrichen; nichts gespeichert. | `MonitorModel.swift:1039–1046`, `AgentsLayout.swift:142–145` |
| Takt | offen 3 s, zu 15 s. Offen heißt: Blase **oder** angeheftetes Fenster zeigt Agenten. | `AgentSampler.swift:21–51`, `MonitorModel.swift:1158–1166` |
| CPU, Speicher | CPU geschlossen 0,44 %, offen **3,42 %** eines Kerns (Ziel ≤ 1 %, nach M-L2 verschoben). Footprint geschlossen 24,2 MB, offen **34,1–35,4 MB**, nach dem Schließen blieb er bei 36,0 MB. M-L1: nach 1 h 54 MB, Spitze 170 MB, Ursache offen. | `messung-ma1e.md:21–24, 37`, `ueberblick.md` |
| Transkript | Gelesen werden die letzten 64 KB, nur bei geändertem Dateistempel, nur bei offenem Dashboard (DASH-E15). `timestamp` wird heute nicht gelesen. | `AgentTranscript.swift:263, 349–369`, `AgentSampler.swift:425–448` |
| … Rohdaten | Jede Zeile `user`/`assistant` trägt `timestamp`; `assistant` trägt `effort` und `message.model`, `message.stop_reason`; `isSidechain`. Auch `attachment`-, `system`- und `queue-operation`-Zeilen tragen Zeitstempel; Zeitstempel laufen vereinzelt rückwärts. Subagenten: `<sid>/subagents/agent-<id>.jsonl` + `.meta.json`; `meta.json` hat `agentType`, `description`, `finished`, aber **kein** `model` und nur selten `effort`. Größe: bis 82 MB je Chat, Einzelzeilen bis 1,35 MB, bis 14,3 MB je Stunde. | Stichproben 2026-11-16 (nur Schlüssel gezählt; 60 `meta.json`); `zweitblick` |
| Codex/agy | Kein Transkript, nur Prozessname; keine Zuordnung zu einem Claude-Hauptchat. | `AgentClassifier.swift:82–87, 341` |
| Abfrage | Format V1 über Unix-Socket 0600: `host, at, system, agents, apps`; je Agent `tool, project, chat, status, ram, cpuPct, procs`. `history` immer `null`. | `QueryProtocol.swift:86–140, 218–243` |
| Verteiler | Laufbuch `~/.cache/mac-windows-llm/fernlauf/laeufe/<kennung>.json` (`ziel, rolle, start, zeitlimit_s, phase` …), `phase`: `angelegt → gesendet → agent_laeuft → abgeschlossen`. `fernlauf.py --offen` gibt JSON (`kennung, ziel, rolle, phase, alter_s`), liest nur lokal. `verteiler.py --trocken` schreibt bei jedem Aufruf `verteiler.json` und misst per ssh auf dem mbp. `max_parallel` in `mac/knoten.json` (mbp: 3). Sperren unter `gesundheit` in `verteiler.json`. Windows dort zurückgestellt. | Bericht Hydrogen 2026-11-16; Stichproben `fernlauf.py:1152, 1375–1382`, `verteiler.py:700–714`, `knoten.json:8` |
| Solo-Übersicht | Repo `/Users/gab/Documents/LLM/claude-singlechat-agent-setup`, `uebersicht/` (Python-Standardbibliothek, Browser-JS). Dienst nur auf 127.0.0.1, nur GET, Zustandsbild über `/api/bild`. Zielansicht (Prototyp P3, mobil zuerst) hat schon: „Braucht dich“, „Letzte 60 min“ als Zeitstrahl mit Bahnen je Akteur, Baum Hauptchat → Agent mit Modell/Stufe, Fortschritt je Projekt. Gebaut ist das Backend; die Seite ist Platzhalter. **Kein** Feld für Rechner. Handy geplant als M6 über `vrjo.eu/dashboard` mit Basic Auth (Nutzerantwort 14.11.). | Bericht `recherche` 2026-11-16; Stichprobe `uebersicht-und-aufwand.md:48, 357, 415` |
| Tailscale | Auf diesem Mac installiert (1.104.7, App-Variante). Im Tailnet: dieser Mac, `macbook-pro-von-admin` (mbp), `desktop-a2nd2ve` (Windows), `iphone175`, `mac-server`. `tailscale serve` und Funnel unbenutzt. | `tailscale status`, `serve status`, `funnel status` 2026-11-16 |

## 2. Leitbild: wer besitzt was

| Tatsache | Besitzer (misst/schreibt) | Schnittstelle (nur lesend) | Leser |
|---|---|---|---|
| Rechnerwerte (RAM, CPU/GPU, Watt), Prozesse | Headroom je Rechner | `headroom-query` (V1), fern per SSH (M-N1) | Board, Solo-Übersicht, später Verteiler |
| Agent lebt, Zustand, RAM/CPU je Chat, auf welchem Rechner | Headroom | `headroom-query --agents` | Board, Solo-Übersicht |
| Modell und Stufe je Chat/Agent | Rohdaten von Claude Code (Transkript, Sitzungsdatei) – kein eigener Besitzer | jeder liest selbst (E19a) | Board, Solo-Übersicht |
| Verlauf je Chat nach Modell (60 min) | Headroom (bei Bedarf aus dem Transkript) | nur Board; fern erst M-Ü6 | Board |
| Kapazität, Sperren, Routing-Entscheid, Fernläufe | Verteiler | `verteiler.py --trocken --json`, `fernlauf.py --offen` | Board (M-R1, M-Ü3), Solo-Übersicht |
| Projektstand (Abschnitte, Karten, Phasen), Rollen, Verbrauch/Limit, Wartegrund | Solo | Zustandsbild (`/api/bild`), später Kurzstand-Datei | Solo-Übersicht, Board (eine Zeile, M-Ü7) |
| Web-Seite und ihr Sicherheitsmodell | Solo | – | iPhone, Browser |

**[E1] Kein Projekt liest die Innereien eines anderen.** Gelesen wird nur über die genannten Befehle/Formate mit Versionsfeld.
Jede Antwort eines anderen Projekts gilt als Fremdeingabe: Frist, Größengrenze, strenges Dekodieren, Texte nie roh (Regeln wie `QueryDecode`, M-N1 §4).

**[E2] Headroom bleibt ohne Web.** Kein HTTP, kein Listener, keine Abhängigkeit. Grund: NETZ §2 („eigener HTTP-Port wäre neue
Angriffsfläche“), der Root-Helfer im selben Bundle, und die Solo-Übersicht hat Seite, Projektion und Schwärzung schon.
Alternative verworfen: eigene Mini-Seite aus Headroom (zweite Seite, zweites Sicherheitsmodell, doppelte Arbeit zu P3).

**[E3] Grenze Board ↔ Solo-Übersicht.** Board: „was läuft gerade wo, womit, wie schwer“ – Sekundentakt, wenige Zeilen, am Mac.
Solo-Übersicht: „wo stehe ich im Projekt, was braucht mich, was kostet es“ – und alles fürs iPhone. Überschneidung nur an zwei Stellen,
beide bewusst: der 60-Minuten-Streifen (Board farbig nach **Modell**, Übersicht nach **Phase**) und die Geräteleiste (gleiche Zahlen, gleiche Quelle).

### 2a. Was immer zu sehen ist (Pflichtangaben, Nutzer 2026-11-16)

Das Board beantwortet fünf Fragen, jede an einer festen Stelle, ohne Suchen. Jede Karte der Umsetzung wird daran gemessen.

| Frage | Jetzt (ohne Aufklappen) | Letzte 60 min (aufgeklappt) | Unter der Maus |
|---|---|---|---|
| **Wer** arbeitet, in welchem Chat? | Chatzeile: Projekt · Chat-Titel, Werkzeug, Rechner | Streifen: Bahn Hauptchat + Bahnen der Agenten; Liste „wer war dran“ | Rolle bzw. „Main chat“ |
| **Welches Modell, welche Stufe?** | Chatzeile „Opus · high“; Agentenzeile „Sonnet · high“ | Farbe = Modell, **Höhe = Stufe**, Beschriftung im Abschnitt; Summenzeile und Liste nennen Modell **und** Stufe | „Opus · high“ |
| **Welche Aufgabe?** | Chat: Titel + Tätigkeit („Editing…“, „Planning…“); Agent: Rolle + Kurzbeschreibung | Liste: je Agent die Kurzbeschreibung, auch für beendete | die konkrete Aufgabe (E13b) |
| **Wann?** | „seit 6 min“ | Zeitachse, in der Liste „14:02–14:05 (3 min)“ | Beginn–Ende, Dauer |
| **Wie hoch ist die Last?** | wie heute: Memory-/Compute-Balken je Chat, Last-Block, je Rechner Punkte, Compute %, RAM, Watt | – | – |
| **Wie ist es verteilt?** | Geräteleiste mit Verteilungsbalken (§6), immer oben | – | Anteil je Rechner |

Die heutige Lastanzeige (Balken je Chat, Last-Block Claude/Chats/Other, Kopf je Rechner) bleibt unverändert; das Board fügt nur hinzu.

## 3. Wunsch 1 – abgesetztes Fenster („Board“)

**[E4] Eigenes Fenster für Agenten, gleiche Klasse.** `FloatingWindow` wird um einen festen Inhalt erweitert; es gibt eine zweite Instanz
`agentsBoard`, die direkt `AgentsView` zeigt und **nicht** an `model.metric`/`model.page` hängt. Das heutige Anheften der RAM/CPU-Ansicht bleibt.
Grund: Heute schaltet jeder Klick auf ein anderes Item das angeheftete Fenster um oder schließt es – „immer sichtbar“ geht so nicht.
Wiederverwendet wird der bewährte Größenmechanismus (`intrinsicContentSize`, `beginContentResize`), der sieben Abstürze gekostet hat; kein neuer.

- Verhalten: Ebene `.floating`, alle Spaces, über Vollbild (wie heute). Frei verschiebbar am Hintergrund. Breite fest 384 pt
  (gleiches Layout wie die Blase, dieselben Snapshots), Höhe folgt dem Inhalt bis zur Bildschirmhöhe.
- **[E5] Lage merken.** UserDefaults `agentsBoardFrame` (Ursprung + Bildschirmkennung) und `agentsBoardPinned`. Beim Start wird ein
  angeheftetes Board wieder geöffnet; liegt die gemerkte Lage außerhalb der sichtbaren Fläche (Monitor weg), wird sie hineingeschoben.
  Einrasten an Bildschirmrändern (12 pt), damit „rechts am Rand“ mit einem Griff sitzt.
- **[E6] Kein Durchklicken.** Das Board hat Knöpfe (Aufklappen, Quit bei „left running“); `ignoresMouseEvents` bleibt aus.
- Pin-Knopf im Kopf von `AgentsView` (Blase → Board; im Board ein Schließen-Knopf). Klick auf das AI-Item bei angeheftetem Board holt
  das Board nach vorn statt eine zweite Kopie zu öffnen; andere Items öffnen ihre Blase, das Board bleibt.
- Höhe: wächst sofort, schrumpft erst nach 60 s geringerem Bedarf oder nach einer Nutzeraktion; die Kante, an der es hängt, bewegt sich nie
  (Regel „kein Springen“ aus `PROJECT-STATE.md` §3 sinngemäß).
- Settings/Erklärseite gibt es im Board nicht; die Knöpfe dafür öffnen die Blase.

**[E7] „Immer aufgeklappt“.** Schalter im Kopf (UserDefaults `agentsKeepExpanded`), gilt für Blase und Board. Bedeutung: Jeder Chat der
Gruppe „arbeitet“ klappt von selbst auf (Agentenzeilen + Verlaufsstreifen); „wartet“, „idle“ und „left running“ öffnen nicht von selbst
(Stand 2026-11-17, vorher auch „wartet“). Ein Chat, der nicht mehr „arbeitet“ (wartet, idle, left running), klappt 60 s nach dem Wechsel von selbst zu (Stand 2026-11-18), außer der Nutzer hat ihn von Hand geöffnet; wird er vorher wieder „arbeitet“, bleibt er offen.
Ein von Hand zugeklappter Chat bleibt zu, bis er die Gruppe wechselt. Dazu ändert sich: Aufklappen ist für jeden Claude-Chat erlaubt
(auch ohne laufende Agenten, wegen des Verlaufs) und wird beim Schließen der Blase nicht mehr geleert, solange das Board offen ist.

**[E8] Eigener Takt „angeheftet“.** Drei Stufen: Blase offen (heute 3 s; M-Ü0 prüft 5 s) · **angeheftet 10 s** (Toleranz 2 s),
Fernabfrage 15 s mit `--agents` (§9) · zu 15 s. Nach Zeiger oder Klick im Board gilt 30 s lang der Takt der offenen Blase.
Ist das Board vollständig verdeckt (`occlusionState`), der Bildschirm aus oder gesperrt, fällt es auf „zu“ (kein Transkript-Lesen).
Budget angeheftet: **≤ 1,5 % eines Kerns (30-s-Mittel, gemessen wie in `messung-ma1e.md`) und ≤ 40 MB über 1 h**, WindowServer-Delta mitmessen.
**Entscheidung des Nutzers 2026-11-16 (Entscheidungstor M-Ü0, „Grenzen anheben“):** Die Grenzen gelten nur für „angeheftet“. Die kurzlebige Blase
(offen 2,5 % / 37 MB, `messung-mu0.md`) ist **nicht** Teil dieser Entscheidung und bleibt ein bekannter, unveränderter Stand (M-A1e). Geschlossen: 0,7 % CPU;
Speicher 26 MB nach frischem Start, aber 35 MB nach einmaligem Öffnen (Zerstückelung, Ursache offen) – das ist ein bestehender Mangel, den M-Ü1 weder
behebt noch verschlechtern darf. **„≤ 40 MB“ meint das Mittel des Footprints über 1 h; die Spitze darf bis 60 MB reichen** (Kriterium aus M-L1).
Wird die höhere Grenze im Prototyp verfehlt, kommt es zurück zum Nutzer (nicht still anheben). Ursprünglich: ≤ 1 % und ≤ 30 MB.

Kosten: Das ist der kritische Punkt des ganzen Konzepts. Offen liegt Headroom heute bei 3,4 % und 34–35 MB – beides über dem harten
Kriterium, und „angeheftet“ macht daraus den Dauerzustand. Ein zweiter `NSHostingController` kommt hinzu (Annahme < 2 MB, zu messen).
Darum M-Ü0 mit Entscheidungstor vor M-Ü1 (§10).
Alternative verworfen: das heutige Fenster so lassen und nur die Lage speichern (löst das Umschalten nicht).

## 4. Wunsch 2 – Zählung

**[E9] Hauptchats zählen mit – und der Kopf sagt, woraus die Zahl besteht.** Ein arbeitender Hauptchat ist selbst ein rechnendes Modell;
ohne ihn zeigte ein Chat, der allein arbeitet, „AI“ statt „1 agent“. Darum bleibt die Menüleisten-Zahl „alles, was gerade arbeitet“.
Neu ist eine Kopfzeile im Dashboard:

```
AI agents                    4 chats · 4 agents working · 1 waiting for you
```
(Durchgehendes Beispiel dieses Dokuments und der Skizze: auf This Mac 2 arbeitende Chats mit zusammen 4 Agenten, auf dem mbp
2 Fernläufe, dazu 1 wartender Chat. Ein Fernlauf des Verteilers ist auf dem Fernrechner ein eigener Chat und zählt dort als `chat`.)

- `chats` = Hauptchats, die selbst arbeiten (Claude `busy`, Codex/agy mit Prozess-Tätigkeit). `agents` = laufende Subagenten.
  Menüleiste = `chats + agents`. Damit zählen Codex/agy-Läufe erstmals mit (heute stehen sie in „arbeitet“, fehlen aber in der Zahl).
- `waiting for you` = Chats der Gruppe „wartet“; fehlt bei 0.
- Mit mehreren Rechnern (Reiter `All`) ist die Kopfzeile die Summe; je Rechner steht die eigene Zahl in der Geräteleiste (§6).
- Die Menüleiste zählt weiter **nur diesen Mac** (Fern-Items haben ihre eigene Gruppe).

Kosten: keine. **[O1]** Text der Menüleiste („8 agents“) bleibt; Default: unverändert, Aufschlüsselung im Tooltip.

## 5. Wunsch 3 – Verlauf je Chat (letzte 60 Minuten)

**[E10] Quelle ist allein das Transkript, gelesen bei Bedarf, gespeichert wird nichts.** Jede Zeile trägt einen Zeitstempel; daraus
entsteht der Verlauf vollständig und unabhängig davon, wie lange Headroom läuft. Alternative verworfen: laufend mitschreiben (Ring je
Chat): Modell/Stufe sind bei geschlossenem Dashboard unbekannt (DASH-E15), nach Neustart leer, braucht eine Datei.
Ergänzt nur für die rechte Kante: der Live-Zustand des Samplers („jetzt“).

**[E11] Was eine Phase ist.** Eine Phase ist ein zusammenhängender Abschnitt einer Bahn mit gleichem **(Modell, Stufe, Zustand)**.
- Bahn 0 = Hauptchat (Zeilen ohne `isSidechain`). Bahnen 1–3 = Subagenten, je Datei `agent-<id>.jsonl`.
- Ereignisse sind nur `user`- und `assistant`-Zeilen; `attachment`, `system`, `queue-operation`, Titel- und Moduszeilen zählen nicht.
  Läuft ein Zeitstempel rückwärts, gilt der größte bisherige.
- **Nutzereingabe** ist nur eine `user`-Zeile ohne `isMeta`, ohne `toolUseResult`, ohne `isCompactSummary` und mit `origin.kind == human` **oder ganz ohne `origin`**
  (Messung M0 2026-11-17: in 24 h hatten 44 echte Eingaben kein `origin`; jedes andere `origin`, z. B. `task-notification`, `peer`, gilt als Systemzeile; `messung-mu2.md`). Alles andere, was als
  `user`-Zeile kommt (Meldung eines Hintergrund-Agenten, Meta-Zeilen, Fortsetzung nach Kompression, Befehlszeilen), ist eine
  **Systemzeile**: Sie beendet einen Abstand, ist aber nie „deine Eingabe“ (weder für „wartet auf dich“ noch für E13b).
- Zustand eines Abstands zwischen zwei Ereignissen – entscheidend ist die Zeile, die ihn **beendet**:
  **arbeitet**, wenn er mit einer `assistant`-Zeile oder einem Werkzeugergebnis endet (es wurde gerechnet oder ein Werkzeug lief);
  **wartet auf dich**, wenn er mit `assistant` + `end_turn` beginnt und mit einer Nutzereingabe endet;
  **delegiert** (gezeichnet wie „arbeitet“, in der Summe eigene Zahl), wenn er mit `end_turn` beginnt, mit einer Systemzeile endet
  und währenddessen mindestens eine Agenten-Bahn läuft – der Hauptchat wartet dann auf seine Agenten, nicht auf dich;
  sonst **Pause** (leer). Damit wird ein Abbruch, ein API-Fehler oder ein beendeter Prozess nicht zu einer Stunde „arbeitet“:
  Folgt auf eine unbeantwortete Zeile nur eine neue Eingabe, war dazwischen Pause.
  Dauert „wartet“ länger als 5 min, gilt der Rest als Pause.
- Der offene Abstand nach der letzten Zeile bis jetzt nimmt den Live-Zustand des Samplers. Kommt in einem offenen „arbeitet“-Abstand
  länger als 10 min keine neue Zeile, wird der Rest schraffiert („no activity for n min“) und nicht mehr in die Summe gezählt.
- Modell und Stufe eines Abschnitts = die der `assistant`-Zeile, die ihn beendet; ein Wechsel ist die erste Zeile mit anderem
  `message.model`/`effort`. `<synthetic>` zählt nicht. Modell nur als Alias (`fable|opus|sonnet|haiku|other`).
- Abschnitte unter 5 s gehen im Nachbarn auf. Subagent-Bahn: ein Block von erster bis letzter Zeile (läuft er noch: bis jetzt),
  Modell/Stufe aus den `assistant`-Zeilen der Subagent-Datei (Tail, wie heute für laufende; `meta.json` trägt sie nicht),
  Rolle aus `agentType`, Aufgabe aus `description` der `meta.json` (beides wie heute über
  `AgentActivityRules.agentName`/`agentDescription`, ≤ 20 bzw. ≤ 40 Zeichen, nur lokal – DASH-E21).
- **Art der Arbeit im Hauptchat:** „Planning“, wenn die Nutzerzeile, die den Abschnitt beginnt, `permissionMode == plan` trägt
  (das Feld liest `AgentTranscript` heute schon), sonst „Working“. So entsteht „Fable-Planung → Opus-Planung → Sonnet-Umsetzung“.
- **[O2]** Eine hängende Rechteabfrage ist im Transkript ein offener Werkzeugaufruf und erscheint als „arbeitet“ – auch live, denn
  Headroom kennt heute nur `busy`/`idle` und die Rückfrage `AskUserQuestion` (`AgentSessions.swift:3–5`, `AgentTranscript.swift:235–237`).
  Default: hinnehmen, begrenzt durch die 10-Minuten-Schraffur. M-Ü2 misst zuerst, welchen `status` die Sitzungsdatei während einer
  Rechteabfrage trägt; lässt sie sich erkennen, wird daraus „wartet auf dich“.

**[E12] Sparsam lesen (nur Struktur).** Neuer reiner Baustein `TranscriptScan` (ohne AppKit, voll testbar mit Dateivorlagen):
- Ein Durchlauf über Bytes mit Zustandsmaschine (Tiefe, in Zeichenkette, Escape). Erfasst werden **nur** auf Tiefe 1 `type`,
  `timestamp`, `isSidechain`, `isMeta`, `effort`, `permissionMode`, das Vorhandensein von `toolUseResult`, und auf Tiefe 2
  `message.model`, `message.stop_reason`, `origin.kind`; je Wert höchstens 64 Byte. Zu jeder Nutzereingabe wird nur ihre
  **Stelle in der Datei** (Zahl) gemerkt, nicht ihr Text (E13b).
  Alles andere wird übersprungen, nie kopiert, nie geloggt. Kein `JSONSerialization` über ganze Zeilen
  (Einzelzeilen bis 1,35 MB; der Baustein darf keine neue Speicherspitze erzeugen – die Ursache der Spitze aus M-L1 ist noch offen).
- Tiefenprüfung statt Textsuche, weil `"model"` auch in Werkzeug-Eingaben vorkommt (z. B. beim Start eines Subagenten).
- Erster Aufbau: vom Dateiende in 256-KB-Sprüngen zurück, bis eine Zeile älter als 60 min ist (höchstens 24 MB zurück; reicht das nicht,
  beginnt der Streifen später und der linke Rand ist als „nicht geladen“ schraffiert). Dann **ein** Vorwärtslauf in 256-KB-Stücken.
- Danach nur der Zuwachs: gemerkt werden Datei-Kennung, Größe, Lese-Stelle; bei geändertem Stempel werden nur neue Bytes gelesen.
- Auslöser: nur für **aufgeklappte** Claude-Chats bei sichtbarer Blase/Board. Geschlossen: nichts gelesen (DASH-E15 bleibt).
  Höchstens 2 Erstaufbauten je Abtastlauf, auf der Sampler-Queue. Subagenten: höchstens die 40 jüngsten Dateien der letzten Stunde,
  je Datei Kopf (erster Zeitstempel) und vorhandener Tail (64 KB), nur bei geändertem Stempel.
- **Kein Neuaufbau bei jedem Öffnen:** Das abgeleitete Ergebnis – nur Zahlen und Aufzählungswerte: Abschnitte, Lese-Stelle,
  Datei-Stellen der Eingaben – bleibt nach dem Schließen 10 min im Speicher; beim Wiederöffnen wird nur der Zuwachs gelesen.
  Danach wird es verworfen. Kein Transkript-Inhalt und kein Eingabetext bleibt nach dem Schließen im Speicher. Das präzisiert
  DASH-E15 („Cache beim Schließen freigeben“), siehe §9. Sonst kostete mit „immer aufgeklappt“ jedes Öffnen der Blase einen
  Erstaufbau je aktivem Chat (bis 14,3 MB Lesen je Chat).
- Grenzen: ≤ 400 Abschnitte je Chat, ≤ 4 Bahnen, kaputte Zeile → bis zum nächsten Zeilenende überspringen, Zeit in der Zukunft → jetzt.

Kosten: **Schätzung, noch nicht gemessen** – M-Ü2 beginnt mit einer Messkarte an echten Transkripten. Zielwerte: Erstaufbau ≤ 50 ms
Rechenzeit je 10 MB, Zuwachs unter 1 ms; Speicher ≤ 24 Byte × 400 je Chat plus ein 256-KB-Puffer, also < 0,5 MB bei
12 aufgeklappten Chats. Keine Datei, kein Ring.

**[E13] Darstellung: Streifen (wann) + Liste (wer, Stufe, Aufgabe).** Im aufgeklappten Chat, rechte Kante = jetzt:

```
▾ Headroom · Konzept Übersicht                  Sonnet · medium · Editing…   1,1 GB   12 %
  ├────────────┼────────────┼────────────┼────────────┤
  ▆▆▆▆▆▆░░██████████████████░░░░     ▄▄▄▄▄▄▄▄▄▄▄▄▄▄   Hauptchat: Farbe = Modell, Höhe = Stufe, blass = wartet auf dich
           ━━━━━━━   ━━━━━━━━          ━━━━━━━━━━━━━   Agenten 1   (Farbe = Modell, Dicke = Stufe)
                                            ━━━━━━━   Agenten 2   (bei mehr als 3 gleichzeitig: „+n“)
  -60          -45          -30          -15          now (14:52)
  Fable high 9 min · Opus xhigh 26 min · Sonnet medium 12 min · waited for you 8 min · paused 5 min
  ● umsetzer      K3 SSHRunner bauen
                  Sonnet · high · since 14:41 (11 min) · Editing…
  ● zweitblick    Review K3
                  Opus · medium · since 14:46 (6 min) · Reading…
  ○ kartenplaner  Karten M-N1
                  Opus · high · 14:18–14:28 (10 min)
  ○ leser         Fundstellen Query
                  Haiku · high · 14:05–14:15 (10 min)
```

- **Farbe = Modell** (vier feste Töne plus Grau für „other“), **Höhe = Stufe** (fünf Höhen `low … max`, je 2 pt Unterschied),
  **Deckkraft = Zustand** (voll = arbeitet, 30 % = wartet auf dich, leer = Pause). Ist ein Abschnitt breit genug, steht „Opus high“
  darin. Die Töne legt `oberflaeche` fest; Vorgabe: unterscheidbar bei Farbfehlsichtigkeit, nicht die Ampelfarben der Punkte,
  nicht die Werkzeugfarben; die Stufe muss auch ohne Farbe lesbar sein (Höhe + Text).
- Subagenten als bis zu drei dünne Bahnen (gepackt wie ein Balkenplan), Farbe = ihr Modell, Dicke = ihre Stufe (drei Dicken).
- **Summenzeile**: Minuten je **Modell und Stufe** und die Wartezeit – „wer hat auf welcher Stufe wie lange gearbeitet“ ohne Ablesen.
- **[E13a] Liste „wer war dran“** unter dem Streifen: alle Agenten der letzten 60 min, laufende zuerst (●), beendete gedimmt (○),
  in der vorhandenen zweizeiligen Agentenzeile: Rolle + Aufgabe, darunter Modell · Stufe · Zeitraum (Dauer) · bei laufenden die Tätigkeit.
  Höchstens 8 Zeilen (`maxAgentRows`), danach „+ n earlier“. Damit steht Stufe und Aufgabe jedes Agenten **lesbar da**, nicht nur unter der Maus.
  Heute zeigt die Liste nur laufende Agenten; neu kommen die beendeten der letzten Stunde aus ihren `meta.json` hinzu
  (bestehende Grenze: höchstens 32 Meta-Lesevorgänge je Lauf, nur bei geändertem Stempel).
- **[E13b] Unter der Maus: die konkrete Aufgabe.** Zeiger auf einem Abschnitt hebt die zugehörige Listenzeile hervor und zeigt:
  - Agent: „umsetzer · Sonnet · high · 14:41–now · 6 min“ und die Kurzbeschreibung (`description`, ≤ 40 Zeichen).
  - Hauptchat: „Opus · xhigh · Planning · 14:04–14:30 · 26 min“ und den **Anfang deiner Eingabe**, die den Abschnitt ausgelöst hat
    (≤ 80 Zeichen). Das ist die einzige Stelle, an der Headroom Gesprächstext zeigt, und eine bewusste, enge Ausnahme von DASH-E12:
    - **Gelesen erst unter der Maus:** Gemerkt ist nur die Datei-Stelle der Eingabe. Beim Zeigen liest Headroom dort höchstens
      4 KB, zeigt den Anfang und verwirft ihn, wenn der Tooltip schließt. Es gibt keinen Vorrat an Eingabetexten im Speicher.
    - **Geschwärzt vor der Anzeige:** `AgentText.clean` (entfernt nur Steuerzeichen) plus Muster für Geheimnisse wie in der
      Solo-Übersicht (`sk-…`, `gh…_`, `xox…`, `AKIA…`, `token|key|secret|passwort=…`, lange Hex-/Base64-Folgen). Das Board liegt
      über allen Fenstern, auch bei Bildschirmfreigabe.
    - Nur lokal; nie in Datei, Log, Socket, SSH oder Web.
    - Schalter in Settings „Show your prompt on hover“ (Default an). Aus heißt: Es wird gar nicht gelesen – nur Modell, Stufe, Zeit.
  - Auf dem Verteilungsbalken und den Rechnerzeilen: Anteil und Zahl je Rechner.
- Gezeichnet mit `Canvas`, neu nur bei geänderten Abschnitten oder alle 15 s (Verschieben der Achse). Keine Animation.
- Zeitraum fest 60 min. **[O3]** Umschalter 15 min / 3 h; Default: später.
- **[O4]** Codex/agy-Zeilen haben keinen Streifen (kein Transkript, keine Zuordnung zum Hauptchat). Default: später, über Solo-Daten (§8).

Datenschutz: gelesen werden nur die genannten Felder; kein Befehlstext und – außer dem Eingabe-Anfang nach E13b – kein Gesprächstext
verlässt den Lesepuffer. Der Verlauf liegt nur im Arbeitsspeicher und geht in M-Ü2 **nicht** über Socket oder SSH; der Eingabe-Anfang
und `description` gehen auch später (M-Ü4, M-Ü6) nie hinaus.

## 6. Wunsch 4 – Geräte und Verteilung

Baut auf M-N1 (Reiter `All · This Mac · mbp`, Fern-Abschnitte) und M-R1 (Routing-Fuß) auf. Neu ist die **Geräteleiste** oben im Board
und im Reiter `All`:

```
● ●  This Mac   6 working (2 chats · 4 agents)   62 %   21 / 32 GB   35 W
● ●  mbp        2 working (2 remote runs)  2/3   18 %   11 / 16 GB   18 W
○ ○  pc         —  (no data)               0/2
████████████████████████▓▓▓▓▓▓▓▓            This Mac 75 % · mbp 25 %
```
(Die Kopfzeile aus §4 ist die Summe darüber: 4 chats · 4 agents working = 8, davon 6 auf This Mac und 2 auf dem mbp.)

- **[E14] Je Rechner eine Zeile:** Punkte und Watt wie in der Menüleiste, arbeitende Einheiten (gleiche Zählung wie §4),
  Compute % (`max(cpu, gpu)`, wie die Punkte), RAM, und aus dem Verteiler: belegte/erlaubte Fernläufe (`max_parallel`) sowie eine
  Sperre („paused 12 min“). Darunter **ein** Balken, geteilt nach arbeitenden Einheiten je Rechner – die Antwort auf „welcher Mac
  macht gerade wie viel“. Die Geräteleiste steht immer oben im Board, auch wenn alle Chats zugeklappt sind.
- **[E15] Quellen – und was nie im Dauerbetrieb läuft.**
  - Rechnerwerte und Agenten: lokal bzw. `RemoteSnapshot` (M-N1).
  - **Fernläufe:** `fernlauf.py --offen`. Der Befehl liest nur das lokale Laufbuch, schreibt nichts und macht kein ssh
    (`fernlauf.py:1375–1382`). Aufruf nur, wenn sich der Stempel des Ordners `fernlauf/laeufe/` geändert hat (ein `stat` je Takt);
    das Alter eines Laufs rechnet das Board selbst weiter.
  - **Kapazität und Sperren:** nur aus der M-R1-Probe `verteiler.py --trocken --json`. Diese Probe schreibt bei **jedem** Aufruf
    `verteiler.json`, holt die Dateisperre und misst per ssh auf dem mbp (≈ 2,8 s; `verteiler.py:700–714`, `ai-dashboard.md` M-R1).
    Ein Tor über den Stempel von `verteiler.json` würde sich darum durch den eigenen Aufruf immer wieder öffnen. Also: Die Probe
    läuft wie in M-R1 geplant nur bei **offener Blase** (30 s) und im Board nur auf **Klick** auf einen Aktualisieren-Knopf
    (höchstens einmal je 60 s) – nie durch den Zeiger allein, denn die Probe startet ssh, schreibt und kann dabei eine
    Kontosperre aufheben (`_token_pruefen`, `verteiler.py:646–664`). Das Board zeigt den letzten Stand mit Alter
    („2/3 · 4 min ago“), älter als 10 min gedimmt.
  - Frist 5 s, ≤ 64 KB, strenges Dekodieren (E1). Angezeigt werden nur `ziel`, `rolle`, `phase`, Alter – nie `kennung`, Konto, Repo-Pfad.
- **[E16] Zuordnung Fernlauf ↔ Zeile auf dem Fernrechner: in v1 keine.** Die Geräteleiste nennt Anzahl und Rollen; welcher Chat den
  Lauf ausgelöst hat, kommt erst mit [V-V2].
- **[O5] Windows.** Entschieden (Nutzer 2026-11-16): später. Die Leiste zeigt `pc`, sobald der Verteiler den Knoten kennt, mit
  Läufen/Kapazität und ohne Messwerte; Messwerte folgen mit M-W1 (Sammler für WSL, NETZ §5).

Kosten im Dauerbetrieb (Board): ein `stat` je Takt; ein Python-Start nur, wenn sich das Laufbuch ändert. Kein ssh, kein Schreiben, kein Dauerprozess.

## 7. Wunsch 5 – iPhone

**[E17] Die Seite ist die Solo-Übersicht unter `vrjo.eu/dashboard` mit Passwort – der Solo-Plan M6 (Solo-E17), unverändert.**
Nutzer, 2026-11-16: „iPhone gerne vrjo.eu.“ Die Tailnet-Varianten aus Fassung 2 entfallen (unten als verworfen notiert).

- **Weg:** Der Mac schiebt ausgehend per SSH das projizierte, geschwärzte Bild als Datei zu `hermes-server`; Caddy liefert es über
  HTTPS mit Basic Auth aus. Kein Weg auf den Mac, auf dem Server kein Programm und kein Schreibweg. Alle Solo-Invarianten bleiben wörtlich.
- **Mac schläft / MacBook zu:** Der letzte Stand bleibt sichtbar, mit Alter.
- **Headroom dabei:** öffnet weiter keinen Port und sendet nichts selbst (E2). Es liefert lokal über `headroom-query --hosts` (E18)
  Zahlen an den Solo-Dienst; was davon hinausgeht, bestimmt allein die Projektion der Solo-Übersicht.
- **Wer filtert (Review 2026-11-17):** Headroom liefert lokal über `--agents --hosts` mehr, als hinausgehen darf (`host` = Hostname, `project`,
  Chat-Titel, `tool`, Modell/Stufe, Prozessnamen in `apps[]`, dieselben Texte aus `remotes`). **Gefiltert wird allein im Solo-Dienst** (Riegel 4);
  „nur Zahlen gehen hinaus“ gilt für das, was die Seite ausliefert, nicht für die lokale Ausgabe von Headroom.
- **Was aus Headroom hinausgehen darf (Positivliste – die Seite liegt im Internet hinter einem Passwort):** je Rechner der Kurzname
  (nie Hostname, Tailnet-Name oder Adresse), Anzahl arbeitender Agenten (= Zählung aus §4: `workingAgents`, also Claude-Subagenten **plus**
  Codex-/agy-Läufe), CPU % und Compute % (= max(CPU, GPU), gleiche Zahl wie das Board, E14), RAM, Watt, Alter des Werts;
  je Chat Rechner-Kurzname, RAM, CPU, Zustand, Anzahl arbeitender Agenten (`workingAgents`). Sonst nichts.
- **Kurzname-Regel (V-S2):** Der lokale Rechner heißt fest „This Mac“. Ein Fernrechner geht nur mit seinem SSH-Alias hinaus, wenn dieser weder dem
  Hostnamen noch dem Tailnet-Namen gleicht (Alias = Name aus der SSH-Konfiguration, kann gleich dem Tailnet-Namen sein); sonst „Mac 2“, „Mac 3“ …
- **Fern-Chats (Vorschlag, vom Nutzer zu bestätigen):** Fern-Chats haben kein `sid` und können keinem lokalen Chat zugeordnet werden; Titel und Projekt
  gehen nicht hinaus. Die Seite zeigt je Fernrechner nur die Summe (Chats, arbeitende Agenten, RAM, CPU) und optional namenlose Zeilen
  „Chat auf <Kurzname>“ mit Zustand/RAM/CPU.
- **Hingenommenes Restrisiko:** Zustand je Chat und das Alter des Werts verraten jedem mit dem Passwort, wann gearbeitet wird und wann ein Mac schläft
  (Arbeitszeiten, Anwesenheit). Chat-Inhalt lässt sich daraus nicht ableiten, solange `sid` und Titel draußen bleiben.
- **Nie hinaus:** `description`, Subagent-Namen, Eingabe-Anfang (E13b), Pfade, Prozessnamen, `sid`, Kennungen aus dem Laufbuch des
  Verteilers (DASH-E21). `sid` dient nur lokal im Solo-Dienst als Schlüssel zum Zuordnen (E19). Modell und Stufe liest die
  Solo-Übersicht weiter selbst (§8). Chat-Titel und Projektnamen regelt die Solo-Projektion (dort entschieden).
- **Riegel:** (1) Passwort über HTTPS (Solo M6); (2) nur lesend: kein Schreibweg, kein Weg vom iPhone in einen Chat, kein Beenden;
  (3) Inhalt ist nur das projizierte, geschwärzte Bild ohne Token und lokale Pfade; (4) der Solo-Dienst übernimmt aus `--hosts` nur die
  Felder der Positivliste und verwirft alles andere (V-S2).
- **Abnahme (Pflicht, am Gerät, im Solo-Chat):** ohne Passwort 401; `POST`/`PUT` werden abgelehnt; die ausgelieferte Datei enthält
  keines der Felder aus „Nie hinaus“ (Proben, die wirklich in der Headroom-Ausgabe stehen: der Hostname des Rechners, ein Prozessname aus `apps[]`,
  Projekt- und Chat-Titel aus `remotes`, Modell/Stufe, ein Test-Pfad und eine `sid` kommen in der Datei nicht vor; `description` gibt Headroom nie aus);
  Kurzname statt Hostname (auch ein SSH-Alias, der dem Tailnet-Namen gleicht, wird ersetzt); Dateirechte wie in Solo M6; bei schlafendem Mac steht das Alter des Stands da.
- **Mindestumfang:** Kopf (Limit/Verbrauch), „Braucht dich“, **Geräte** (neu, aus Headroom), Projekte mit „Wer arbeitet“, „Letzte 60 min“.
- **Aufwand:** Headroom klein (M-Ü4). Solo: Baustein „Geräte“, M6 wie geplant. Nutzer: nichts Zusätzliches.
- **Verworfen (Fassung 2):** Tailnet-Variante A (der Mac liefert selbst über `tailscale serve`) und B (Träger-Gerät im Tailnet);
  O7 (HTTP oder HTTPS im Tailnet) entfällt. Rückweg, falls die Seite später doch nicht öffentlich erreichbar sein soll: Es ändert sich
  nur das Ziel des Schiebers (B).

## 8. Wunsch 6 – Zusammenführung

**[E18] Ein Verbindungsstück: `headroom-query --hosts`.** Neue, nur lokale Anfrage-Option. Antwort wie V1 plus optionales Feld
`remotes`: je aktiviertem Fernrechner `alias`, `status` (`ok|stale|offline|unknown`), `age` (Sekunden seit Empfang) und der bereits
**geprüfte** `RemoteSnapshot` (System, Agenten). So gibt es für Flotten-Daten genau eine Stelle; die Solo-Übersicht muss kein eigenes SSH bauen.
- `--hosts` liefert nur, was Headroom ohnehin hat. Es löst **keine** SSH-Abfrage aus und hebt den Fern-Takt nicht an.
- Über SSH wird `--hosts` nie gesendet (der Fernbefehl bleibt die feste Zeichenkette aus N1-E5) – keine Ketten Mac → mbp → Mac.
- Ohne Fernrechner oder vor M-N1: `remotes` fehlt.
- Abfragen der Solo-Übersicht halten Headroom nur im Hintergrundtakt (15 s, ohne Transkript-Lesen) – gewollt, das kostet fast nichts.

**[E19] Ein Verbindungsschlüssel: `sid`.** Je **Claude-Chat** ein optionales Feld `sid` (Sitzungskennung aus der Sitzungsdatei, Muster `[A-Za-z0-9-]{1,64}`,
einheitlich mit `LaunchEnvironment`; Claude-IDs sind UUIDs). Damit hängt die Solo-Übersicht Rechner/RAM/CPU an denselben Chat, den sie aus ihren Quellen kennt. `v` bleibt 1 (Feld wird ergänzt).
**Bindung (Review 2026-11-17, hoch):** `sid` wird **nur ausgegeben, wenn die Anfrage `--hosts` enthält** (lokale Anfrage des Solo-Dienstes). Der feste Fernbefehl
`<pfad> --agents` (N1-E5) und jeder `RemoteSnapshot` tragen nie ein `sid`; nie für Codex-/agy-Zeilen (auch nicht für ungefaltete) und nie für Chats auf Fernrechnern.
Das erhält die Zusage aus `codex-unter-claude.md` §6 („Fernbericht ohne Sitzungs-ID“). **M-Ü4 „Fertig wenn“ (Test):** `--agents` ohne `--hosts` und jede `RemoteSnapshot`-Kodierung enthalten kein `sid`.
Die Anzeige-ID im Board bleibt indexbasiert (M-N1: nie aus Fern-Text).

**[E19a] Was Headroom der Solo-Übersicht gibt – und was nicht.** Headroom gibt, was nur Headroom misst: Rechnerwerte, RAM/CPU je Chat,
Zustand, Zuordnung zum Rechner, Chats auf Fernrechnern. **Modell und Stufe** stehen heute nicht im Format (`QueryAgent` hat die Felder
nicht; N1-E7 ergänzt sie für die Fernanzeige) und sind bei geschlossenem Dashboard unbekannt; die Solo-Übersicht liest sie weiter selbst
aus denselben Rohdateien. Das ist doppeltes **Lesen** derselben Quelle, kein doppeltes Messen – billiger als eine Abhängigkeit, bei
der die Web-Seite nur stimmt, solange in Headroom ein Fenster offen ist. Gleiches gilt für den 60-Minuten-Streifen.

**Vorschläge an den Solo-Chat (dort entscheiden, hier wird nichts geändert):**
- **[V-S1]** entfällt: M6 bleibt, wie am 14.11. und erneut am 16.11. entschieden, unter `vrjo.eu` mit Passwort. Einziger Zusatz:
  Der Solo-Dienst übernimmt aus Headroom nur die Positivliste aus §7 (siehe V-S2).
- **[V-S2]** Zustandsbild: optionaler Block `rechner` und je Chat optionale Felder `rechner`, `ram`, `cpu`; Quelle
  `/Applications/Headroom.app/Contents/MacOS/headroom-query --agents --hosts` (Positivliste, Frist 2 s, ≤ 2 MiB, alle 15 s, fehlt Headroom → Block fehlt).
- **[V-S3]** Baustein „Geräte“ auf der Seite mit denselben Zahlen und Begriffen wie die Geräteleiste (§6).
- **[V-S4]** „Letzte 60 min“: Umschalter Farbe „Phase | Modell“ und Höhe = Stufe (beides steht schon im Bild), damit Board und Seite dasselbe Bild zeigen können.
- **[V-S5]** Kurzstand für Headroom (später, M-Ü7): eine kleine, versionierte Datei oder ein Befehl mit je Projekt
  `abschnitt`, `phase`, `fortschritt`, `wartet` – damit Headroom die Stand-Dateien nicht selbst deuten muss.

**Vorschläge an den Verteiler-Chat:**
- **[V-V1]** `fernlauf.py --offen` und `verteiler.py --trocken --json` als Vertrag führen: Versionsfeld, Felder nur ergänzen.
- **[V-V2]** Laufbuch-Eintrag um die auslösende Sitzung (`sid`) ergänzen – dann kann das Board einen Fernlauf seinem Hauptchat zuordnen.
- **[V-V3]** Später: Rechnerwerte des mbp über `headroom-query` holen statt eigener Messung (NETZ §2 sah das vor); spart die doppelte Messung.
- **[V-V4]** Ein rein lesender Statusbefehl (z. B. `verteiler.py --status --json`: Kapazität, Sperren, offene Läufe; **ohne** Messen,
  Sperre und Schreiben). Erst damit kann das Board Kapazität und Sperren laufend zeigen (E15).

**[E20] Projektstand im Board: eine Zeile, kein zweites Dashboard.** Mit [V-S5] zeigt die Projektzeile gedimmt
„M-N1 · Umsetzung · 82 %“; ein Klick öffnet die Solo-Übersicht. Mehr gehört nicht ins Board.

## 9. Wirkung auf M-N1 und ältere Festlegungen

**M-N1 wird unverändert gebaut.** Keine Karte muss neu geschnitten werden. Folgeänderungen liegen in den Meilensteinen dieses Konzepts:

| Punkt in M-N1 | Folgeänderung | Wo |
|---|---|---|
| §5 Takt „Dashboard offen: 5 s mit `--agents`“ | Angeheftetes Board zählt nicht als „offen“, sondern als eigene Stufe: 15 s mit `--agents`; verdeckt/gesperrt wie „zu“. Sonst liefe je Host dauerhaft ein ssh-Aufruf alle 5 s. | M-Ü1 |
| §7 `All` höchstens 8 Zeilen | Grenze wird Parameter: Blase 8, Board nach Höhe. | M-Ü1 |
| §6 Klick auf Fern-Item öffnet die Blase | Bei angeheftetem Board: Board nach vorn, Reiter des Hosts. | M-Ü3 |
| §3 N1-E7 Format | `sid` (M-Ü4) und später `timeline` (M-Ü6) kommen als optionale Felder; `QueryDecode` ignoriert Unbekanntes schon (Regel 9). | M-Ü4, M-Ü6 |
| §3 N1-E7 `model`/`effort` je Fern-Agent | Hinweis für den Gerätetest von M-N1 (keine Kartenänderung): Füllt der Fernrechner die Felder auch, wenn dort kein Dashboard offen ist? Nach DASH-E15 liest er dann kein Transkript. Ergebnis in `messung-mn1.md`. | M-N1 Gerätetest |
| §3 N1-E8 kein Fern-Verlauf, Fernuhr nie für Anzeige | Bleibt. Ein Fern-Verlauf (M-Ü6) käme als „Sekunden vor der Fern-Antwort“, verankert an der Empfangszeit. | M-Ü6 |
| §7 Fern-Chats nicht aufklappbar | Bleibt bis M-Ü6. | – |

Ältere Festlegungen, die dieses Konzept ändert (alle auf Nutzerwunsch vom 16.11.):
- „Nicht-Ziel: Verlauf je Chat“ (`ai-dashboard.md` §1) und „je Chat kein Verlauf (zu kurzlebig)“ (NETZ §2) entfallen – der damalige
  Grund (ein Ring je Chat) entfällt, weil nichts gespeichert wird.
- DASH-E12 („kein Gesprächstext wird angezeigt“) bekommt **eine** enge Ausnahme: der Eingabe-Anfang unter der Maus (E13b), nur lokal.
- NETZ §2 („Pfade, Prozessnamen und Chat-Titel … bleibt im eigenen Tailnet und nur über SSH“): Für Headroom gilt das weiter.
  Über die Solo-Übersicht gehen Zahlen aus Headroom nach `vrjo.eu` (hinter Passwort), aber nur die Positivliste aus §7 – keine Pfade,
  keine Prozessnamen, keine Aufgabentexte. Chat-Titel und Projektnamen dort sind Sache der Solo-Projektion (Solo-E17).
- „Kein Netzwerk-Port“ gilt für Headroom weiter ohne Ausnahme (E2). Ehrlich dazu: Headroom-Zahlen werden über die Solo-Übersicht
  im Internet hinter einem Passwort sichtbar – Weg und Port gehören dem Solo-Schieber und Caddy (§7), nicht Headroom.
- DASH-E15 („kein Transkript-Lesen bei geschlossenem Dashboard“, Cache beim Schließen freigeben) bleibt für das Lesen und für
  jeden Inhalt. Geändert wird nur: Die aus dem Transkript **abgeleiteten Zahlen** des Verlaufs (Abschnitte, Datei-Stellen) dürfen
  nach dem Schließen 10 min im Speicher bleiben (E12).
- DASH-E16 (`meta.json` nur für arbeitende Chats lesen): Für die Liste „wer war dran“ (E13a) wird `meta.json` auch für wartende
  und ruhende Chats gelesen – aber nur, wenn der Chat aufgeklappt ist, und innerhalb der bestehenden Grenze von 32 Lesevorgängen je Lauf.

## 10. Meilensteine

Reihenfolge: **M-N1 (geplant) → M-Ü0 → M-Ü1 → M-Ü2 → M-R1 → M-Ü3 → M-Ü4 → M-Ü5**, danach nach Bedarf M-Ü6, M-Ü7, M-W1.
M-N1 zuerst, weil seine Karten gegen den heutigen Code geschnitten sind; M-Ü1 fasst dieselben Dateien an (Frage F2).

| Meilenstein | Inhalt | Fertig wenn | Risiko | Kosten gegen „lightweight“ |
|---|---|---|---|---|
| **M-Ü0** Dauerbetrieb-Budget (vorgezogen aus M-L2) | **CPU:** Kandidaten aus `messung-ma1e.md` (Takt offen 3 → 5 s, Prozess-Scan/Klassifizierung nur bei Änderung). **Speicher:** offen heute 34–35 MB, nach dem Schließen 36 MB; Ursache suchen (dazu die offene Spitze aus M-L1). Vorher/Nachher-Zahlen. | 1 h dauerhaft offen: ≤ 1 % eines Kerns (30-s-Mittel wie bisher gemessen, 3 arbeitende Zeilen) **und** ≤ 30 MB. **Entscheidungstor:** Wird eines verfehlt, entscheidet der Nutzer vor M-Ü1 (höhere Grenze nur für „angeheftet“, schlankeres Board, oder kein Dauerfenster). | mittel: Ausgang offen, Ursache der Speicherwerte unbekannt | senkt Kosten |
| **M-Ü1** Board, Zählung, „immer aufgeklappt“ | E4–E9: Board-Instanz, Lage merken, Wiederöffnen, Stufe „angeheftet“, Kopfzeile, Codex/agy in der Zahl | Board bleibt bei Klick auf andere Items; Lage übersteht Neustart; 1 h angeheftet im Budget aus E8 (≤ 1,5 % / ≤ 40 MB, Tor M-Ü0 entschieden); Snapshots; Pflichtangaben §2a „jetzt“; Neuzeichnen nur bei geänderten Daten (belegt in `messung-mu0.md`) | mittel (Fensterverhalten, Größenmechanik) | zweiter Hosting-Controller: messen (Annahme < 2 MB) |
| **M-Ü2** Verlauf lokal | E10–E13b: `TranscriptScan`, Phasenregeln, Streifen (Höhe = Stufe), Summenzeile, Liste „wer war dran“, Aufgabe unter der Maus | Pflichtangaben §2a erfüllt; Vorlagen-Tests (Modell-/Stufenwechsel, Planmodus, Abbruch, Riesenzeile, kaputte Zeile, `"model"` in Werkzeug-Eingabe, rückwärts laufende und künftige Zeit); Hintergrund-Agent-Meldung ist keine Eingabe; Eingabetext nie im Speicher gehalten, nie in Datei/Log/Socket, Schwärzung (Tests); **zuerst** Messkarte an echten Transkripten (Erstaufbau-Zeit, Spitze, `status` während einer Rechteabfrage), dann Bau | mittel (Parser, Spitzen); **Datenschutz** (Eingabe-Anfang, E13b) – `zweitblick` | Zielwerte, zu messen: Erstaufbau ≤ 50 ms/10 MB, Spitze + < 1 MB |
| **M-R1** Routing-Fuß | wie geplant | wie geplant | wie geplant | wie geplant |
| **M-Ü3** Geräteleiste | E14–E16: Zeilen je Rechner, Verteilungsbalken, Fernläufe laufend, Kapazität/Sperren mit Alter | Fake-Ausgaben: kaputt, zu groß, Frist, unbekannter Knoten; ohne Verteiler keine Zeile dazu; im Board 1 h: **kein** Aufruf von `--trocken` ohne Klick – Zeiger-Ereignisse lösen nie aus –, kein ssh (Zähler im Test) | mittel–hoch: startet einen Prozess, liest Fremdausgabe – Skill `risiko`, `zweitblick` | 1 `stat`/Takt |
| **M-Ü4** Export `--hosts`, `sid` | E18–E19a | Golden-Tests; `--hosts` löst nie SSH aus; über SSH nie gesendet; `sid` nur nach Muster; alte Clients unverändert | **Sicherheit** (Format, Datenschutz): Kartenplan Opus hoch, `zweitblick` | keine |
| **M-Ü5** iPhone | E17: im Solo-Projekt (M6 unverändert unter `vrjo.eu`, Baustein „Geräte“) | Abnahmeliste aus §7 vollständig am Gerät | **Sicherheit hoch** (öffentliche Adresse hinter Passwort): Positivliste, `zweitblick`; überwiegend im Solo-Chat | Headroom: keine |
| **M-Ü6** Fern-Verlauf | optionales `timeline` je Agent, feste Option `--timeline` | Dekodiergrenzen (≤ 400 Abschnitte, nur Zahlen/Aufzählungen), Fernuhr nie für Anzeige | **Sicherheit** (Fremdeingabe, Größe) | misst mbp-Headroom |
| **M-Ü7** Projektstand-Zeile | E20, braucht [V-S5] | Zeile erscheint/fehlt sauber | niedrig | 1 `stat`/Takt |
| **M-W1** Windows | NETZ §5 | – | eigener Plan | – |

Kleinster sinnvoller erster Schritt: die Zählung (Kopfzeile, Codex/agy in der Zahl) als eine Karte – sie braucht M-Ü0 nicht.
Das Dauerfenster selbst kommt erst nach dem Entscheidungstor von M-Ü0.

## 11. Offene Punkte

Fragen an den Nutzer – beantwortet am 2026-11-16:
- **F1** iPhone: **`vrjo.eu` wie im Solo-Plan M6** („iPhone gerne vrjo.eu.“). Die Tailnet-Varianten entfallen (§7).
- **F2** Reihenfolge: nicht ausdrücklich beantwortet, es gilt der Default **M-N1 zuerst** („Danach setzen wir um“).
- **F3** Windows: **später** („Windows später.“), siehe O5 und M-W1.

Mit Default, ohne Rückfrage: O1 (Menüleisten-Text bleibt), O2 (Rechteabfrage als „arbeitet“), O3 (nur 60 min), O4 (Codex/agy ohne Streifen),
Eingabe-Anfang unter der Maus an (E13b, abschaltbar). O7 entfällt (§7).
- **[O8]** Board über Vollbild-Apps: Default sichtbar wie heute; Schalter „Hide over full-screen apps“ nur auf Wunsch.
- **[O9]** Warte-Hinweis in der Menüleiste (Punkt am AI-Item, wenn ein Chat auf dich wartet): Default nein.
- **[O10]** Autostart von Headroom auf `mbp` (M-N1 O4) ist Voraussetzung dafür, dass die Geräteleiste nach einem Neustart des mbp nicht grau bleibt.

## 12. Prüfung

`zweitblick` 2026-11-16 auf Fassung 1: **Befunde: 12 (hoch: 3)** – alle in Fassung 2 eingearbeitet:
Speicherziel bei offenem Dashboard schon heute verfehlt (→ M-Ü0 mit Speicher und Entscheidungstor); `verteiler.py --trocken` schreibt
und misst bei jedem Aufruf (→ E15 neu, V-V4); Tailnet-Auslieferung vom Mac bricht Solo-Invarianten (→ §7 Variante B, V-S1 ehrlich);
dazu Modell/Stufe nicht im Abfrageformat (E19a), Zustandsregel bei Abbruch (E11), Modell der Subagenten nicht in `meta.json` (E11),
schlafender Mac (§7), NETZ „nur über SSH“ (§9), Verzeichnis-Auslieferung der App-Variante (§7), Abnahmeliste (§7), wiederholter
Erstaufbau (E12), Takt-/Zahlen-/Nummern-Widersprüche (E8, §6, Kopfhinweis).

Nachprüfung `zweitblick` 2026-11-16 auf Fassung 2 (samt §2a, E13a, E13b): **Befunde: 8 (hoch: 0)** – eingearbeitet:
„Nutzereingabe“ festgelegt über `origin.kind == human`, Meldungen von Hintergrund-Agenten sind keine Eingabe, neuer Zustand
„delegiert“ (E11); Eingabetext wird nicht mehr im Speicher gehalten, sondern erst unter der Maus gelesen, und geschwärzt (E12, E13b);
Verteiler-Probe nur auf Klick, nie durch den Zeiger (E15); hängende Rechteabfrage ehrlich als ungelöst, mit 10-Minuten-Schraffur und
Messkarte (O2); Beispielzahlen in §4, §6 und Skizze vereinheitlicht; Träger = Produktionsrechner und Wortlaut der Solo-Invariante (§7, V-S1);
DASH-E15 und DASH-E16 als geänderte Festlegungen genannt (§9).
Nicht am Gerät geprüft (bewusst offen): alle Kostenwerte des Verlaufs.
Geprüft von `zweitblick` am 2026-11-17: der Nachtrag vom 2026-11-16 (§7 neu mit Positivliste): 8 Befunde (hoch 1), eingearbeitet: `sid` nur mit `--hosts` und nur für Claude-Chats (E19), „Wer filtert“, Kurzname-Regel, Fern-Chats (Vorschlag, Nutzer bestätigt), Compute %/`workingAgents`, Restrisiko Arbeitszeiten, Abnahme-Proben, Sitzungs-ID-Muster. Offen für die Solo-Seite (Solo-Chat): Absicherung von Schieber/Caddy (nur Verweis auf Solo M6).
