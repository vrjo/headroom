# Konzept: AI-Dashboard – Chats und Auslastung beider Rechner in einer Ansicht

Stand 2026-11-15. Baut auf `docs/CONCEPT-HEADROOM-NETZ.md` (Transport, Menüleiste, Sicherheit) und
`docs/CONCEPT-AGENT-LITE.md` §1 und §3 (Messung, Zuordnungsregeln) auf. **Wo dieses Dokument etwas
anderes sagt, gilt dieses.** App-UI Englisch, Kommentare Deutsch.

## 0. Ziel und Entscheidungen des Nutzers (2026-11-15, dritte Runde)

Ein Klick auf **„AI“ in der Menüleiste** zeigt sofort: welcher Rechner ist wie ausgelastet, welche
Chats laufen wo, und wohin der Verteiler die nächste Aufgabe schickt.

- **Eine App.** `HeadroomAgents` geht in Headroom auf. Dieselbe Headroom.app läuft auf beiden Rechnern.
- **Zwei Abschnitte untereinander**, je Rechner einer (dieser Mac oben, `mbp` darunter), Breite 384 pt.
- **Je Chat: RAM und Compute in Prozent**, sortierbar nach Memory oder Compute.
- **Prozent = Anteil am Rechner (0–100 %)** – auch in den bestehenden Ansichten (§3).
- **Routing: Stand + wohin als Nächstes.** Headroom liest nur; im Setup-Projekt ändert sich nichts.
- **Leichter werden**, kein eigener Lite-Modus nötig (§6).

## 1. Ist-Stand (geprüft am Code, 2026-11-15)

| | |
|---|---|
| M-F1 (zwei Punkte, fließende Farben) | umgesetzt (`MenuBarDots.swift`, `Bands.swift:91`) |
| Zeitreise (`Timeline.swift`) | noch drin (`MonitorModel.swift:428`, `NebulaView.swift:1178`) |
| Socket, `headroom-query`, SSH, Remote-Einstellungen | nicht vorhanden |
| `HeadroomAgents` | M1-Testapp: „AI 3.4 GB“, je Sitzung Titel/RAM/CPU (`AgentsApp.swift`, 129 Z.) |
| `ProcessCore` | fertig, von Headroom noch nicht benutzt |
| GPU je Prozess | nirgends gelesen; macOS gibt es öffentlich nicht her |
| Setup-Projekt | Rechner `mac` + `mbp` (MacBook Pro M1 Pro, 16 GB, 10 Kerne); Entscheidung je Start durch `mac/verteiler.py` (Hook), kein Dienst; **keine** Datei „welcher Chat läuft wo und warum“ |

## 2. Die Ansicht

### 2.1 Der AI-Knopf

- Eigenes `NSStatusItem` in Headroom, Text **`AI 3`** = Zahl der Chats mit Status `busy` auf allen
  Rechnern zusammen. Feste Breite für zwei Ziffern (kein Wandern der Nachbar-Items); `AI` ohne Zahl,
  wenn 0. Schrift wie die Watt-Zahlen. Farbe: immer neutral (die Punkte tragen den Zustand).
- Linksklick: Dashboard auf/zu (`select(metric: .agents)`, neuer Fall in `enum Metric`,
  `MonitorModel.swift:11`). Rechtsklick: bestehendes Menü.
- Klick auf die **Punkte des Fernrechners** öffnet dasselbe Dashboard. Die eigene Fern-Blase mit
  Diagramm aus NETZ §3 entfällt.
- **Jedes Teil bleibt ein eigenes, verschiebbares Item** (ersetzt NETZ „eine Gruppe = ein Item“):
  Punkte, Watt, Temperatur, Akku und AI je Rechner einzeln, mit ⌘-Ziehen frei anzuordnen wie heute
  (`NSStatusItem Preferred Position …`). Neue Items bekommen dieselbe stabile Kennung
  (`makeItem(named:)`), z. B. `Headroom.ai`, `Headroom.remote.dots`, `Headroom.remote.watts`.
- **Punkte: RAM links, Compute rechts** (umgesetzt 2026-11-15, `DotLayout.cells`), auch beim Fernrechner.
- Settings → Menu bar → „Show AI item“ (Default an). Aus = keine Agentenmessung im Hintergrund.

### 2.2 Aufbau (gleiche Blase wie heute: `TransientPanel`, 384 pt)

```
 AI agents                              Sort  [Memory] Compute
──────────────────────────────────────────────────────────────
 This Mac    ● ●    62 %     11.2 / 16 GB              33 W
  ● Shooter · Physics tuning               1.0 GB     25 %
  ● Sprachapp · vitest                     530 MB     46 %
  ○ Shooter · Level editor                  91 MB      0 %
  ◦ Shooter · left running: vite :5262      58 MB      0 %
    + 9 more                               310 MB      2 %
    Apps: Claude 1.1 GB · ChatGPT 0.4 GB
──────────────────────────────────────────────────────────────
 mbp         ● ●    18 %      6.1 / 16 GB              12 W
  ● Immocalculationstool · Karten 3        410 MB     31 %
  ● Hermes · remote run                     80 MB      2 %
──────────────────────────────────────────────────────────────
 Next heavy task → mbp
 This Mac 82 % of 75 % target · mbp 31 % of 100 %
```

| Teil | Höhe | Inhalt |
|---|---|---|
| Kopf | 34 pt | Titel, rechts Spaltenköpfe „Memory“ / „Compute“ über den Zahlenspalten; Klick sortiert absteigend (gilt für alle Abschnitte, gespeichert) – seit M-A1c, ersetzt den Umschalter |
| Rechner-Kopf | 34 pt | Name („This Mac“ / SSH-Hostname), zwei Punkte wie Menüleiste (`LoadColor`), Compute % = `max(cpuLoad, gpuLoad)`, RAM belegt/gesamt, Watt System |
| Chat-Zeile | 28 pt | `●` busy / `○` idle / `◦` left running · „Projekt · Chat-Titel“ (hinten gekürzt) · RAM (Spalte 64 pt, rechtsbündig) · Compute (Spalte 44 pt) |
| „+ n more“ | 28 pt | Summe aller nicht gezeigten Chats; nicht aufklappbar |
| Apps | 22 pt | Grundlast der Programme (Claude, ChatGPT, Gemini), eine Zeile, nur wenn > 0 |
| Fuß (Routing) | 40 pt fest | zwei Zeilen, §4 |

- **Seit M-A1c (Nutzerwunsch 2026-11-16) gilt `docs/architektur/ai-dashboard-ma1c-karte.md`:**
  Memory und Compute je mit eigenem schmalen Balken unter der Zahl (beide immer sichtbar), Werkzeug
  („Claude“, „Codex“, „agy“) als eigene gedimmte Spalte. Die zwei folgenden Punkte zu Balken und
  Werkzeug-Kürzel sind damit überholt. Mit M-N1: Reiter „All · This Mac · ‹Rechner›“ im Kopf; „All“
  zeigt alle Chats aller Rechner in einer Liste mit Rechnername je Zeile.
- *(überholt)* **Balken** hinter jeder Chat-Zeile wie in der Programmliste (neutral weiß, abgestufte Deckkraft):
  Breite = sortierter Wert als Anteil am Rechner (RAM: Anteil am Gesamt-RAM; Compute: 0–100 %).
  Damit sind Balken beider Rechner direkt vergleichbar. Kein Hover-Wachsen (Regel PROJECT-STATE §3).
- **Seit M-A1d (Nutzerwunsch 2026-11-16) gilt Plan `docs/architektur/ai-dashboard.md` „M-A1d“:**
  alle Chats als Zeilen (kein „+ n more“, Liste scrollt ab dem Deckel), Chat-Zeile 40 pt mit zweiter
  Zeile „Rolle · Tätigkeit · laufende Agenten“ (z. B. `Main chat · Testing · 2 agents: umsetzer, zweitblick`).
  Der folgende Punkt „höchstens 8“ und die Tabellenzeile „+ n more“ sind damit überholt.
- *(überholt)* **Höchstens 8 Chat-Zeilen je Rechner**, Rest in „+ n more“. Sortierung absteigend nach gewählter
  Größe, Gleichstand nach Name. Werkzeug nur als gedimmtes Kürzel hinter dem Titel, wenn nicht
  Claude Code (`· Codex`, `· agy`).
- **Keine Icons, kein Diagramm.** Chats (Agenten) werden aus dieser Ansicht **nie** beendet.
  **Programme beenden bleibt, wie es ist:** die Programmliste in den Ansichten RAM/CPU behält ihre
  Quit-Knöpfe unverändert. Im Dashboard selbst gibt es einen Quit-Knopf nur an „left running“-Zeilen
  (vergessene Dev-Server), nur lokal, mit derselben Sicherung wie heute (Bestätigung, `SIGTERM`,
  Identität aus PID + Startzeit geprüft).
- GPU je Chat wird nicht gezeigt; ein Satz in `ExplanationView` sagt, warum (wie heute bei GPU).

### 2.3 Kein Springen

- Höhe wird beim Öffnen einmal bestimmt. Solange offen: **nur wachsen, nie schrumpfen** (frei
  gewordene Zeilen bleiben leer), über die bestehende Mechanik (`watchContentSize`, Zustand im Modell,
  keine Animation). Deckel `MonitorModel.screenListCeiling`.
- Reihenfolge eingefroren, solange der Zeiger in der Liste ist (`frozenOrder`, wie heute).
- Zahlen in festen Spalten mit Tabellenziffern (`monospacedDigit`).

### 2.4 Zustände

| Zustand | Anzeige |
|---|---|
| Kein Fernrechner eingetragen | nur Abschnitt „This Mac“, Fuß: „Routing: not set up“ |
| Fernrechner nicht erreichbar (2 Abfragen in Folge) | Rechner-Kopf grau: „mbp — not reachable“, keine Zeilen |
| Headroom läuft dort nicht (`headroom-query` Exit 3) | „mbp — Headroom is not running there“ |
| Keine Chats | eine Zeile „No agents running“ |
| Erste Antwort steht noch aus | Rechner-Kopf mit `—`, eine leere Zeile (keine Sprünge beim Eintreffen) |

## 3. Prozent angleichen (überall)

Heute zeigen Listen CPU wie die Aktivitätsanzeige (100 % = ein Kern, also auch „700 %“).
Neu gilt überall in Headroom: **100 % = der ganze Rechner.**

```
share = cpuPercent / Kerne            // cpuPercent wie top, Kerne = hw.ncpu des jeweiligen Rechners
```
- Eine Funktion `Share.percent(cpuPercent:cores:) -> Double` in `Bands.swift`, mit Tests; jede
  Prozent-Anzeige geht durch sie (Programmliste CPU, Diagramm-Beschriftung, Tooltips, Dashboard).
  Der Umsetzer sucht **alle** Stellen, die „%“ formatieren, und listet sie im Bericht – wo genau die
  700 % heute erscheinen, ist nicht geprüft.
- Anzeige ganzzahlig; `0 < share < 0,5` → „<1 %“. Filter der CPU-Liste: `share ≥ 0,1` statt `cpu ≥ 0,5`.
- GPU ist schon 0–100. Je Rechner: Compute = `max(cpuLoad, gpuLoad)` (Formel NETZ §3a).
- Im JSON bleibt `cpuPct` roh (Felder werden nie umgedeutet); umgerechnet wird bei der Anzeige mit `cores`.
- `ExplanationView`: ein Satz „100 % means the whole machine, all cores“.

## 4. Routing-Fuß

- Quelle: `python3 <Setup>/mac/verteiler.py --trocken --json --art schwer` (entscheidet, ohne zu
  reservieren). Pfad in Settings → Remote → „Load balancer script“, Default
  `~/Documents/LLM/Mac-Windows-LLM-Setup/mac/verteiler.py`; fehlt die Datei → „Routing: not set up“.
- Aufruf nur bei offenem Dashboard: einmal beim Öffnen, danach alle 30 s. `Process` mit festen
  Argumenten (keine Shell), Zeitlimit 5 s, Ausgabe höchstens 64 KB, sonst verwerfen.
- Zeile 1: „Next heavy task → <Ort>“; ist ein Rechner gesperrt oder alles voll: „mbp blocked (memory
  pressure)“ / „Both full — stays on This Mac“. Zeile 2: je Rechner Stand gegen Ziel.
  Feldnamen (`weg`, `grund`, `staende`, `voll`) laut `verteiler.py:304-312` – **der Kartenplaner prüft
  das Format und ob `--trocken` mit `--art` zusammen geht**, bevor die Karte geschrieben wird.
- Wo ein Chat läuft, zeigt die Ansicht selbst (Abschnitt). Ein Verlauf „warum ging X nach mbp“ ist
  nicht Teil dieses Konzepts (bräuchte ein Protokoll im Setup-Projekt).

## 5. Daten und Takt

Transport wie NETZ §2: Headroom misst auf jedem Rechner selbst, öffnet den Unix-Socket (0600),
`headroom-query` im Bundle, Fernabfrage per `ssh mbp …/headroom-query`. Nur lesend.

- **Agentenmessung** (`AgentSampler`, neu in Headroom, auf `ProcessCore`): Regeln AGENT-LITE §3
  (Wurzel `claude` + `~/.claude/sessions/<pid>.json`, Codex nach cwd, `agy`, „Left running“, App-Grundlast).
- **Fernläufe auf mbp** (`claude -p` unter `fernlauf-mbp.sh`): Projekt aus dem cwd (Worktree unter
  `~/arbeit/<repo>.git`), Titel „remote run“. App-Sitzungen mit `target ssh`: Titel aus der
  Sitzungsdatei, falls es sie dort gibt, sonst cwd-Ordner (in M-N1 am Gerät prüfen).

| Zustand | Lokal | Fern |
|---|---|---|
| AI-Item aus, Dashboard zu | keine Agentenmessung | Abfrage nur `system` (15 s, für die Menüleisten-Gruppe) |
| AI-Item an, Dashboard zu | Agenten alle 15 s (Toleranz 5 s), nur Zählung busy + Summen | `system` + Zahl busy, 15 s |
| Dashboard offen | Agenten alle 3 s | Abfrage mit `--agents`, alle 3 s |

- Der Fernrechner misst Agenten **nur auf Anfrage**: kam in den letzten 30 s eine Abfrage mit
  `--agents` (oder ist sein eigenes AI-Item an), läuft dort der 15-s-Takt, sonst nichts.
- Beim Schließen: Hosting-View und Agentenliste freigeben; behalten wird nur die Zahl für das AI-Item.
- Chat-Titel auf 60 Zeichen gekürzt, Steuerzeichen entfernt (lokal und aus der Ferne).

## 6. Leichter werden

Gemessen: 57,8 MB Footprint, Spitze 165,6 MB (NETZ §1) – gegenüber 25–29 MB in PROJECT-STATE §4.

- **Kein eigener Lite-Modus** (ersetzt NETZ §4): eine Variante für beide Rechner, die insgesamt
  leichter wird. Ziel: **≤ 30 MB nach 1 h bei geschlossener Blase, Spitze ≤ 60 MB**; endgültig nach M-L1.
- Sicher (schon entschieden): Zeitreise und `timeline.json` raus (M-T1); Dashboard ohne Icons und
  ohne Diagramm; Oberfläche beim Schließen freigeben.
- Erst messen (M-L1, `vmmap --summary`, `heap -s`), dann nur das Belegte ändern – Kandidaten NETZ §4:
  JSON-Kodierung in einem Stück, `top`-Ausgabe als ein String, Icons (auf 40 Stück, verkleinert),
  `malloc_zone_pressure_relief` nach großen Läufen. Jede Änderung mit Vorher/Nachher-Zahl.
- `HeadroomAgents`-Ziel und zweites Bundle entfallen (`Package.swift`, `build.sh`).

## 7. Meilensteine

| | Inhalt | Fertig wenn |
|---|---|---|
| **M-P1** | Prozent angleichen (§3) | Tests für `Share` grün; Bericht listet alle geänderten Stellen; SnapshotTests zeigen keine Zahl > 100 % |
| **M-T1** | Zeitreise entfernen (wie NETZ §5; `timeline.json` nicht löschen) | Build und Tests grün, kein Verweis auf `Timeline` mehr |
| **M-A1** | `AgentSampler` + Klassifizierer auf `ProcessCore`, AI-Item, Dashboard mit Abschnitt „This Mac“, Sortierung, Zustände §2.4; `HeadroomAgents` entfernen | Fixture-Tests grün; Summe je Chat weicht < 5 % von `footprint` derselben PIDs ab; Snapshot der Ansicht; 30 s offen ohne Höhen- oder Reihenfolgesprung |
| **M-L1** | Messung Heap/Spitze am neuen Stand, Ursachen belegt | Messprotokoll in `docs/architektur/` |
| **M-C1** | Socket + `headroom-query` (Risiko-Muster, Pflichttests NETZ §5) | Tests grün, `zweitblick` ohne hohen Befund |
| **M-N1** | SSH-Fernabfrage, zweiter Abschnitt, Fern-Gruppe in der Menüleiste, Settings → Remote (Risiko-Muster) | mit laufendem Headroom auf `mbp`: Abschnitt zeigt dessen Chats; Kabel ziehen → grau nach 2 Abfragen, kein Zombie-`ssh` |
| **M-R1** | Routing-Fuß (§4) | Fuß zeigt dasselbe Ziel wie `verteiler.py --trocken` von Hand; fehlendes Skript → „not set up“ |
| **M-L2** | Belegte Verbesserungen aus M-L1 | Zielwerte §6 gemessen |

Reihenfolge: M-P1 → M-T1 → M-A1 → M-L1 → M-C1 → M-N1 → M-R1 → M-L2. Nach M-A1 ist der AI-Knopf
für diesen Mac schon nutzbar.

## 8. Datei-Landkarte (neu / geändert)

| Datei | Inhalt |
|---|---|
| `Package.swift`, `build.sh` | Headroom hängt an `ProcessCore`; Ziel `HeadroomAgents` raus; später `headroom-query` |
| `Sources/Headroom/AgentSampler.swift` (neu) | Messlauf, Takt nach §5, Freigabe beim Schließen |
| `Sources/Headroom/AgentClassifier.swift` (neu) | Regeln AGENT-LITE §3, reine Funktion, testbar |
| `Sources/Headroom/AgentsView.swift` (neu) | die Ansicht §2.2 – eigene Datei, nicht in `NebulaView.swift` |
| `Sources/Headroom/MenuBarController.swift` | AI-Item, Klick → `.agents` |
| `Sources/Headroom/MonitorModel.swift` | `Metric.agents`, Sortierwahl, Höhen-Zustand in den Watch-Listen |
| `Sources/Headroom/Bands.swift` | `Share` |
| `Sources/Headroom/RemoteHost.swift`, `RoutingProbe.swift` (neu, M-N1 / M-R1) | SSH-Abfrage; Aufruf des Verteilers |

## 9. Offene Punkte mit Default

| Punkt | Default |
|---|---|
| Zahl am AI-Knopf | Anzahl busy-Chats beider Rechner; nicht RAM-Summe |
| Fern-Blase mit Diagramm (NETZ §3) | entfällt; Verlauf im Sammler bleibt wie NETZ §2, wird in v1 nicht gezeichnet |
| Lite-Modus (NETZ §4) | entfällt zugunsten einer leichteren Einheitsvariante |
| GPU je Chat | nicht gezeigt; ob IORegistry es je Prozess billig hergibt, ist ungeprüft und nicht Teil dieses Konzepts |
| „+ n more“ aufklappen | nein (weniger Höhenzustände) |
| Beenden aus dem Dashboard | Chats nie; „left running“ lokal ja; Programmliste RAM/CPU unverändert |
| Windows-PC | nicht Teil; Aufbau trägt einen dritten Abschnitt, sobald M-W1 (NETZ) kommt |
| Sitzungsdatei bei `target ssh` auf mbp | unbekannt; Rückfall cwd-Ordner, in M-N1 prüfen |
