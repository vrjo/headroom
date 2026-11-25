# Konsolidierung nach der AGY-Runde – Prüfbericht und Detailkonzept (M-K1)

Stand 2026-11-25. Nur Prüfung und Konzept, am Code nichts geändert. Für Kartenplaner und Umsetzer.
Geprüft wurde der Arbeitsbaum über HEAD `02babe7` (77 geänderte, 15 neue Quelldateien, nichts davon committet) und die
daraus gebaute, laufende App `/Applications/Headroom.app` (Build 2026-11-25 02:18, PID 38927).

Quellenkürzel in diesem Dokument: **[M]** = an der laufenden App gemessen, **[C]** = von mir am Code nachgelesen,
**[B]** = aus einem der drei Prüfberichte (Aufbau, Kosten, Zwei Maschinen), nicht einzeln nachgelesen.

## 0. Auftrag und Kurzfassung

Nutzer wörtlich: „Kannst du einmal checken, wir haben einige Änderungen mit AGY an Headroom vorgenommen. Ob das jetzt vom
User Interface optisch absolut optimiert ist und auch was die den RAM-Verbrauch und CPU-Verbrauch angeht, haben wir es sehr
optimiert, aber ob das jetzt am Limit ist, check's auch bitte mal vom Aufbau, ob es logisch ist und ob das jetzt mit den
zwei Maschinen funktioniert. Und mach ein Konzept, wie wir es optimieren können.“

**Kurzfassung, ehrlich:**
1. **Am Limit ist es nicht.** Mit angeheftetem Board liegt die App über beiden Budgets aus M-Ü0: 74–78 MB statt ≤ 40 MB
   (Spitze 187 MB statt ≤ 60 MB) und 1,61 % CPU im Mittel über 9,6 h statt ≤ 1,5 %. Dazu kommen rund 0,9 % eines Kerns in
   Kindprozessen, die keine bisherige Messung erfasst.
2. **Es gibt einen stetigen Speicherzuwachs.** Im Prozess liegen rund 21.800 verwaiste Beobachtungs-Einträge (≈ 15 MB), die
   Zahl steigt laufend (§1.3). Der Zuwachs hängt am selben Ort wie der größte CPU-Posten: dem Segment-Schalter
   „5 · 15 · 30 · 60“ im Kopf des Boards, der bei jedem Layout-Durchlauf neu vermessen wird.
3. **Die Tests sind rot.** 1167 Tests, 10 davon schlagen fehl (30 Prüfungen), darunter ein unveränderter Alt-Test und der
   Bildtest, der gleiche Blasenhöhe in allen Reitern verlangt (502 / 551 / 565 pt). Der Stand ist nicht committet.
4. **Zwei Maschinen:** Der Transport ist solide. Die Logik trägt aber nur für genau dieses Paar (Air ↔ Pro, Alias `mbp`),
   und sobald der Bildschirm des Fern-Macs aus ist, liefert er eingefrorene Werte mit frischem Zeitstempel.
5. **Aufbau:** Die Messschicht ist besser geworden (Agentenmessung läuft jetzt neben dem Hauptfaden). Die neuen Bausteine
   (Abo-Nutzung, Solo, Orchestrator, Codex-Desktop) hängen aber an Ansichten statt am Modell, sind nirgends dokumentiert
   und haben die Regel „App-Texte Englisch“ gebrochen.
6. **Oberfläche:** funktional reich, optisch noch unruhig – gemischte Sprache, drei verschiedene Zählungen im selben
   Fenster, versetzte Titelspalte, schwerer Systemschalter im Kopf, große Leerfläche (§2.4).

Reihenfolge des Konzepts: erst sichern und grün machen, dann Ursachen messen, dann Leistung, Zwei Maschinen, Oberfläche,
Aufbau, Abschlussmessung (§4).

---

## 1. Messung des Ist-Stands

Zustand während der Messung [M]: Board angeheftet (`agentsBoardPinned = 1`), Lightweight an, Reiter „Alle“, Verlauf 5 min,
ein Fern-Mac `mbp` (nur Zähler), Bildschirm entsperrt.

### 1.1 Zahlen gegen das Budget

| Größe | Ist | Budget (M-Ü0, angeheftet) | Quelle |
|---|---|---|---|
| CPU, Mittel über die Laufzeit | 557,8 s in 9 h 38 min = **1,61 %** | ≤ 1,5 % | [M] `ps -o etime,time` |
| CPU, 2-min-Fenster unter Last | 9,48 s in 120 s = 7,9 % | – | [M], **kein Ruhewert**: währenddessen liefen Build, Tests und drei Agenten |
| Footprint | **74–78 MB** | ≤ 40 MB | [M] `footprint`, `heap` |
| Footprint-Spitze seit Start | **187 MB** | ≤ 60 MB | [M] `phys_footprint_peak`, Auslöser unbekannt |
| davon MALLOC_SMALL | 55 MB | – | [M] |
| Kindprozesse (Abo-Abfrage) | ≈ 1,1 s CPU je 120 s ≈ **0,9 %**, je Lauf bis 209 MB | nie budgetiert | [M] §1.4 |
| Wachsende Beobachtungs-Einträge | 21.757 → 21.861 in 58 s | 0 | [M] §1.3 |

Der 9,6-h-Mittelwert enthält die Nacht ohne Arbeit; der Tageswert mit arbeitenden Agenten liegt höher. Eine saubere
30-min-Messung „Board angeheftet, niemand arbeitet“ fehlt und gehört in Karte K1.

### 1.2 Wohin die CPU-Zeit geht (15-s-Profil) [M]

`sample 38927 15`, 12.289 Stichproben im Hauptfaden:

| Posten | Stichproben | Anteil |
|---|---|---|
| Hauptfaden im Leerlauf | 10.816 | 88 % |
| Hauptfaden aktiv | 1.356 | 11 % |
| davon `NSHostingView.layout` | 870 | 64 % der aktiven Zeit |
| davon `AgentsPanelLayout.sizes` → Kopf vermessen (`AgentsView.swift:630`) | 590 | 43 % |
| darin `SystemSegmentedControl._overrideSizeThatFits` → innerer Ansichtsbaum | 588 | 43 % |
| darin Beobachtung abmelden / anmelden (`ObservationRegistrar.cancel` / `registerTracking`) | 295 / 178 | 35 % |
| 1-s-Takt `tickPressure` (`MonitorModel.swift:851`) | 36 | 2,7 % |
| Agentenmessung (eigene Queue `com.headroom.agent-sampling`) | 177 | 1,4 % der Wandzeit |

Befund: Die Messung selbst ist billig. Teuer ist das Layout des Boards, und darin fast allein der Segment-Schalter
`AgentHistoryRangePicker` (`AgentsHistoryView.swift:138-141`, eingebaut in `AgentsView.swift:502`). `AgentsPanelLayout`
vermisst Kopf und Fuß in `sizeThatFits` **und** in `placeSubviews` (`AgentsView.swift:612, 620, 630-631`) ohne Cache
(`cache: inout ()`). Unter macOS 26 ist das Segment-Steuerelement selbst ein eingebetteter SwiftUI-Baum
(`_NSCoreHostingView<AppKitSegmentedControl>`, [M] aus `heap`); jede Vermessung rechnet dessen Körper neu.

### 1.3 Speicherzuwachs [M]

`heap 38927 -s`:

| Typ | Stück | Bytes |
|---|---|---|
| `_DictionaryStorage<Int, ObservationRegistrar…Observation>` | 21.853 | 3,50 MB |
| `_SetStorage<Int>` | 43.705 | 3,50 MB |
| `_DictionaryStorage<AnyKeyPath, Set<Int>>` | 21.853 | 3,50 MB |
| `_SetStorage<AnyKeyPath>` | 21.859 | 2,10 MB |
| `_ManagedCriticalState<ObservationRegistrar.State>` | 21.861 | 1,05 MB |
| zwei Sammel-Dictionaries (`ObservationTracking.Id`, `ObservationEntry`) | 18 | 1,87 MB |
| **Summe** | | **≈ 15,5 MB** |

- Zuwachs: 21.757 (12:01:41) → 21.861 (12:02:39), also ≈ 1,8 je s unter Last; im Mittel der Laufzeit 0,63 je s ≈ 1,6 MB je h.
- Die Besitzer der Einträge leben nicht mehr (kein Typ mit ≈ 21.800 Stück außer den Speichern selbst, keine
  `ObservationRegistrar.Extent` in dieser Zahl). Festgehalten werden die Reste von **einem** 802-KB-Dictionary
  `[ObjectIdentifier: SwiftUI.ObservationEntry]` (`leaks 38927 --trace=<Adresse>`, beide Stichproben enden dort).
- Im Quelltext gibt es genau eine `@Observable`-Klasse: `SubscriptionUsageContent` (`SubscriptionUsageView.swift:241`).
  Sie wird bei jedem Neuaufbau des Kopfes neu erzeugt (`AgentsView.swift:560` → `SubscriptionUsageView.init`, Zeile 154).
- **Ursache nicht bewiesen.** Zwei Kandidaten: (a) der Segment-Schalter (Profil §1.2 zeigt die Beobachtungs-Arbeit genau
  unter seiner Vermessung), (b) die je Durchlauf neu erzeugte `SubscriptionUsageContent`. Karte K1 entscheidet per A/B.

### 1.4 Kindprozesse der Abo-Abfrage [M]

In 250 s zwei Läufe. Je Lauf: `python3` (0,14 s) startet `codex` (0,10–0,17 s, 72–82 MB), `claude` (0,34–0,44 s,
195–209 MB) und `agy` zweimal (0,04 + 0,37 s, bis 191 MB). Summe ≈ 1,1 s CPU je 120 s.
- Takt 120 s, solange die Ansicht lebt (`SubscriptionUsageView.swift:124-139, 279-290`) [C]. Bei angeheftetem Board heißt
  das: die ganze Nacht, rund 290 Läufe in 9,6 h.
- Der Lauf hängt nicht an `samplingActive`; Bildschirm aus oder Ruhezustand pausieren ihn nicht [B].
- `python3` läuft ohne Zeitlimit; hängt es, bleibt `refreshing` gesetzt und die Zeile aktualisiert nie wieder [C].
- `/usr/bin/python3` ist ohne Command Line Tools nur ein Platzhalter, der einen Installationsdialog öffnen kann [B].
- README und `PROJECT-STATE.md` §3 sagen „sends nothing to any server“. Die drei CLIs fragen ihre Anbieter ab. Der Satz
  stimmt so nicht mehr [B].

### 1.5 Tests und Bildtest [M]

`swift test`: **1167 Tests, 23 übersprungen, 30 fehlgeschlagene Prüfungen in 10 Tests** (zuletzt dokumentiert: 964 Tests,
0 Fehler). Zweimal gelaufen, einmal 29, einmal 30 Prüfungen.

| Test | Datei neu oder alt | Meldung | Einordnung |
|---|---|---|---|
| `CodexUnderClaudeTests.testLaunchCandidatesOnlyCodexAndAgyRoots` | alt, **unverändert** | `[100, 210, 200, 110]` statt `[210, 200]` | Regel aus M-X2 geändert: jetzt auch Claude- und ChatGPT-Codex-Wurzeln, andere Reihenfolge. Absicht klären (§5 E3) |
| `AgentsFeedTests.testViewFollowsTabAndExpandChange` | alt, geändert | 25 statt 24 Veröffentlichungen | ein Reiterwechsel veröffentlicht doppelt → ein Neuzeichnen zu viel |
| `AgentsViewTests.testBoardWidthTracksFilteredRowsAnd…` | alt, geändert | Breite 616 statt 424 | Breitenregel des Boards |
| `HistoryPulseTests` (5 Tests) | neu | Deckkraft 1,0 statt 0,06–0,2 | Puls-Animation; kann am Testumfeld liegen, prüfen |
| `AgentHistoryDetailTests.testSoloWorkerDetailPulsesOnly…` | neu | 1,0 statt 0,2 | wie oben |
| `TimelineActivityHoverTests.testNonActivatingPanelTrackingArea…` | neu | Hover-Hinweis fehlt | braucht Fensterserver; prüfen |
| `SnapshotTests.testRenderLightweightCharts` (opt-in) | alt, Prüfung schon in HEAD | Höhen 502 (RAM, POWER, TEMP, BATTERY), 551 (GPU), 565 (CPU) | **Blase springt beim Reiterwechsel** – Regel „kein Springen“ (§3). Mit echten Verlaufsdaten gerendert; an HEAD gegenprüfen |

---

## 2. Befunde

Schwere: **hoch** = verletzt Budget, Regel oder zeigt Falsches; **mittel** = kostet spürbar oder verwirrt; **niedrig** = Ordnung.

### 2.1 Leistung

| Nr. | Befund | Schwere | Quelle |
|---|---|---|---|
| L1 | Segment-Schalter im Kopf wird je Layout-Durchlauf zweimal vermessen, 43 % der aktiven Hauptfaden-Zeit | hoch | §1.2 |
| L2 | Beobachtungs-Einträge wachsen ohne Grenze, ≈ 1,6 MB je h | hoch | §1.3 |
| L3 | Abo-Abfrage alle 120 s mit drei fremden Programmen, auch nachts und bei dunklem Bildschirm | hoch | §1.4 |
| L4 | Reiterwechsel veröffentlicht den Feed doppelt | mittel | §1.5 |
| L5 | Hintergrund-Takt (15 s, Lightweight 30 s, Blase zu) liest jetzt zusätzlich: zwei Orchestrator-Ordner mit allen `*.json` ohne Änderungsprüfung (`OrchestratorWorkerActivity.swift:191-216`), Solo-Ordner ohne Größenlimit (`SoloActivity.swift:211-223`), Codex-SQLite neu geöffnet je Lauf (`CodexThreads.swift:26-84`), Antigravity-Ordner (`AntigravitySessions.swift:176-251`) | mittel | [B], im Profil je 10–20 Stichproben sichtbar [M] |
| L6 | `OrchestratorWorkersHistory` (59 Dateien) und `SoloHistory` werden von niemandem geräumt; die Lesekosten wachsen mit | mittel | [M] Dateizahl, [B] |
| L7 | Footprint-Spitze 187 MB, Auslöser unbekannt | mittel | [M] |
| L8 | `AgentsFeed.publish` vergleicht den ganzen Zustand samt Bericht tief, bei jedem Ergebnis | niedrig | [B] |

Was die Runde verbessert hat [B]: Agentenmessung auf eigener Queue statt auf dem Hauptfaden, der pauschale
`objectWillChange`-Beobachter ist weg, Timer pausieren bei Ruhezustand und dunklem Bildschirm, `ProcessPathCache`, veraltete
Messergebnisse werden per Laufnummer verworfen. Diese Punkte bleiben.

### 2.2 Aufbau

| Nr. | Befund | Schwere | Quelle |
|---|---|---|---|
| A1 | Geräte-Identität an sieben Stellen fest verdrahtet (`"mac"` = Air, `"mbp"` = Pro): `AgentsLayout.swift:182-188, 699-710`, `SoloActivity.swift:173-176`, `HistoryRules.swift:78`, `AgentsHistoryView.swift:625, 957`, `MonitorModel.swift:1752`; `QueryState.localHostName()` ist eine zweite Quelle | hoch | [C] teils, [B] |
| A2 | Ansichten lesen selbst Dateien: `CodexThreads` ist Ansicht und SQLite-Leser zugleich und wird vom Sampler benutzt (`DesktopSessions.swift:55`); `OrchestratorWorkerActivity.swift` mischt Leser und Ansicht; `SubscriptionUsageView.swift` (668 Zeilen) enthält Dateizugriff, SQLite, Prozessstart, Einstellungen und Ansicht, Zustand im `@State` statt im Feed | hoch | [B], [C] für Abo |
| A3 | Feste Pfade ins Nachbarprojekt: `~/Documents/LLM/Solo Codex/.solo/routing.sqlite` (`SubscriptionUsageView.swift:17-18`), `~/.claude/solo-daten` (`ClaudeStarterRoles.swift:26`). Solo schreibt in Headrooms Ablage (`Solo`, `SoloHistory`, `OrchestratorWorkers…`); die Schnittstelle steht in keinem Dokument | hoch | [B], Ordner [M] |
| A4 | Regel „App-Texte Englisch“ gebrochen: „KI-Agenten“, „Woche übrig“, „Speicher“, „Alle“, „aktiv“, „Leerlauf“, „Kompakt“, „Prozesse“, „Codex-Hauptchats“, „Immer oben“, „seit … Min.“, „jetzt“, Hover- und Bedienhilfe-Texte | hoch | [M] Bild, [C] `AgentsView.swift:487, 513, 524, 549, 571-578` |
| A5 | Alte Routing-Generation ohne Aufrufer in der App (`SubscriptionRouting.swift:191-355`, `UsageFiles.readRates/saveRate/readGroup`), nur noch von Tests benutzt | mittel | [B] |
| A6 | Dauer- und Zeittexte fünffach, zwei Sprachen (`HistoryRules.swift:483`, `AgentsLayout.swift:327`, `SharedViews.swift:180-186`, `SubscriptionUsageView.swift:439`, `OrchestratorWorkerActivity.swift:289`) | mittel | [B] |
| A7 | Textbereinigung dreifach (`SecretRedaction`, `HistoryTaskLabel`, `AntigravitySessions.cleanTitle`) – sicherheitsnah, eine Stelle wäre richtig | mittel | [B] |
| A8 | Doku veraltet: `PROJECT-STATE.md` nennt 26 Dateien / 12.000 Zeilen (Ist 73 / 28.040), keine der 15 neuen Dateien steht in der Quellkarte, kein Meilenstein für die Runde | mittel | [B] |
| A9 | Nicht ins Repo: `scripts/__pycache__/`, `Tests/SubscriptionUsageTests/__pycache__/`, `.solo/` (Laufzeitzustand samt `runs.sqlite`), ein PNG im Wurzelordner – nichts davon in `.gitignore` | niedrig | [M] |
| A10 | Sehr große Dateien mit mehreren Aufgaben: `MonitorModel` 2377, `NebulaView` 2376, `AgentsView` 1810, `AgentSampler` 1389 (`measure` 190 Zeilen), `AgentsHistoryView` 1376 | niedrig | [B] |

### 2.3 Zwei Maschinen

Tragfähig [B]: Der SSH-Aufruf ist sauber (Alias geprüft, `--` vor dem Alias, BatchMode, `StrictHostKeyChecking=yes`, keine
Weiterleitungen), die Antwort wird per Positivliste, Größen- und Tiefengrenze geprüft, das Format bleibt V1, hängende
Abfragen enden nach 5 s Zeitlimit plus Wächter bei 8 s. In den zwei Minuten Beobachtung lief `ssh` wie vorgesehen [M].

| Nr. | Befund | Bruch | Schwere |
|---|---|---|---|
| Z1 | Bildschirm aus pausiert die ganze Messung (`MonitorModel.swift:819-847`), `remoteAgentsDemanded` steigt dann sofort aus (`:1597`), der Socket antwortet weiter mit altem Inhalt und frischem `at` (`QueryState.swift:82`) [C] | Der Pro arbeitet mit dunklem Bildschirm – genau der Fall, für den der zweite Rechner da ist – und der Air zeigt eingefrorene Chats und Lastwerte als aktuell | **hoch** |
| Z2 | Fern-Zählung anders als lokal: `status == nil` zählt als arbeitend (`MonitorModel.swift:1739-1741`), Laufzeilen `codex-run:` / `agy-run:` gehen als „busy“ hinaus (`QueryState.swift:110-120`) [C] | Ein ruhendes Codex-Fenster auf dem Pro zählt als 1 arbeitend; Läufe zählen doppelt (eigene Zeile plus `subagents`) | mittel |
| Z3 | `remoteCount = native + summary.peerWork` (`MonitorModel.swift:1742`) [C] | Ein Solo-Worker, der als Prozess auf dem Pro läuft, zählt zweimal und steht zweimal im Pro-Abschnitt. Ob der Pro ihn als Chat meldet, ist **nicht nachgestellt** | mittel |
| Z4 | Geräte fest verdrahtet (A1) | Alias heißt nicht `mbp` → keine Fern-Zahl, kein Pro-Verlauf. Zwei MacBook Pro → beide heißen „Pro“. Mac mini → `isLocal` und `soloHost` widersprechen sich | mittel |
| Z5 | `history` und `projectHistory` gehen immer als `null` hinaus [B] | Im Pro-Reiter fehlen Verlauf, Codex-/Antigravity-Bahnen, Desktop-Sitzungen und Abo-Nutzung des Pro – ohne Hinweis | mittel |
| Z6 | `.unknown` und `.stale` gelten schon als „nicht erreichbar“ (`MonitorModel.swift:1747-1749`) [C] | Beim Start und nach einem einzelnen Fehler steht „nicht erreichbar“ in der Menüleiste | niedrig |
| Z7 | Fern-Zeilen tragen ihre Position als Kennung (`AgentsLayout.swift:680-683`) [B] | Ändert der Pro die Reihenfolge, springt das Aufklappen auf einen anderen Chat | niedrig |

Antwort auf die Frage des Nutzers: Mit Air und Pro, Alias `mbp` und hellem Bildschirm auf dem Pro funktioniert es. Robust
ist es nicht, und Z1 trifft den Normalfall.

### 2.4 Oberfläche

Grundlage: Bild des echten Boards (384 × 876 pt, [M]) und 101 gerenderte Bilder aus `SnapshotTests`.

| Nr. | Beobachtung | Vorschlag |
|---|---|---|
| O1 | Deutsch und Englisch gemischt (A4): „KI-Agenten“ neben „Main Fable H“, „Apps:“, „high“ | durchgehend Englisch, Liste in §3.4 |
| O2 | Kopfzeile überladen: Titel, Griff, großer Systemschalter (≈ 150 × 24 pt), zwei Symbole ohne erkennbare Bedeutung, Text „Kompakt“ | eigener flacher Schalter 123 × 20 pt (§3.1), Symbole mit Tooltip, „Kompakt“ nur als Symbol |
| O3 | Abo-Zeile: Pfeil rechts sitzt 6 px höher als der Text (`alignment: .top`, `SubscriptionUsageView.swift:177`) | `.firstTextBaseline` bzw. Mitte |
| O4 | Drei Zählungen im selben Fenster: Kopf „3 Chats · 1 Agent aktiv“, Gerätezeile „4 aktiv“, sichtbar fünf Zeilen | eine Regel aus `AgentsCounting`, dieselben Wörter an beiden Stellen (§3.4) |
| O5 | Gerätezeile bricht um: „GPU 33 %“ steht allein in einer zweiten Zeile | eine Zeile bei ≥ 360 pt, Umbruch nur darunter |
| O6 | Titelspalte versetzt: Zeile ohne Aufklapp-Symbol beginnt bei x = 94 pt, die anderen bei 116 pt | feste Spalten, Platzhalter statt Lücke |
| O7 | Gestrichelter Rahmen um fast jede Zeile (`AgentsView.swift:1541-1544`), daneben eine gefüllte ohne Rahmen – die Bedeutung erschließt sich nicht, das Bild flimmert | ein ruhiger Rahmen für alle; Zustand über Punkt und Puls (§5 E5) |
| O8 | Werkzeugname unterstrichen („Claude“, „agy“) wirkt wie ein Link; „agy“ in zwei Schreibweisen | Unterstrich nur während der Arbeit (Lauflicht), sonst Farbe allein |
| O9 | Unterzeile uneinheitlich: „Fable 5.2 · high · Aktiv · seit <1 Min.“, „Fable · high · Bearbeitet · …“, „Baut · seit 14 Min.“ | feste Reihenfolge Modell · Stufe · Zustand · Dauer, ein Modellname je Modell |
| O10 | Speicherbalken bei 277 MB von 16 GB praktisch unsichtbar | Balken relativ zur größten Zeile des Abschnitts, mindestens 2 pt |
| O11 | Rund 230 pt Leerfläche unter „Pro“; das Fenster bleibt 876 pt hoch | Höhe folgt dem Inhalt (Reserve-Regel aus M-Ü1 prüfen, warum sie hier nicht greift) |
| O12 | Fußzeile: „Prozesse“, „Codex-Hauptchats“ als Textlinks, „Immer oben“ als Systemkästchen | drei gleichartige Symbole mit Tooltip; „Always on top“ in die Einstellungen (§5 E6) |
| O13 | Gruppe „agy“ mit einem einzigen Kind „agy · Aktiv“ und viel Luft | bei genau einem Lauf ohne eigenen Titel einzeilig |
| O14 | Blase 502 / 551 / 565 pt je Reiter (§1.5) | eine Höhe für alle Reiter, Test wieder grün |
| O15 | Abschnitt „This Mac“ zeigt Zeilen „Claude —“, „Chats —“, „Sonstige —“ ohne Werte (`matrix-devices-dashboard.png`) | Zeilen ohne Wert ausblenden |

Gut gelöst und unverändert zu lassen: Zeitleiste mit Achse und Summe, Farbe je Modell, Reiter mit Gerätefarbe,
Puls über Core Animation statt SwiftUI-Dauerschleife.

---

## 3. Lösung im Detail

### 3.1 Kopf des Boards (L1, L2, O2)

1. **Eigener Bereichsschalter** statt `Picker(.segmented)`: neue Ansicht `RangeSwitch` in `AgentsHistoryView.swift` an der
   Stelle von `AgentHistoryRangePicker` (Zeile 133-145). `HStack(spacing: 1)` aus vier `Button` mit `.buttonStyle(.plain)`,
   je 30 × 20 pt, Schrift 11 pt `monospacedDigit`, Text `Nebula.body`, gewählt: `Nebula.ink` auf
   `RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.10))`; Gesamtrahmen 123 × 20 pt,
   Hintergrund `Color.white.opacity(0.04)`, Radius 6. Kein `GeometryReader`, keine Animation.
   Bedienhilfe: Container-Label „History range“, je Knopf „5 minutes“ … „60 minutes“, gewählter Knopf `.isSelected`.
   Dieselbe Ansicht in `AgentHistoryDetail.swift:84`.
2. **`AgentsPanelLayout` mit Cache** (`AgentsView.swift:605-649`): `struct Cache { var width: CGFloat?; var heading: CGSize?;
   var footer: CGSize? }`, `makeCache` leer, `updateCache` setzt alle drei auf `nil` (SwiftUI ruft es bei geänderten
   Unteransichten). `sizes` vermisst Kopf und Fuß nur, wenn `cache.width != width` oder ein Wert fehlt. Damit entfällt die
   zweite Vermessung in `placeSubviews`.
3. **Ein Besitzer für die Abo-Daten** (auch A2): `SubscriptionUsageContent` wird nicht mehr in `SubscriptionUsageView.init`
   erzeugt. Ein `UsageStore` (`@MainActor final class`, `ObservableObject`, Datei `UsageStore.swift`) gehört `MonitorModel`
   und wird als Parameter durchgereicht. `AgentsView.swift:559-565` erzeugt dann keine Objekte mehr.
4. Die Schalter in `NebulaView.swift:139-144` (Blase) und `SubscriptionUsageView.swift:517-522` bleiben vorerst: sie leben
   nur bei offener Blase bzw. aufgeklappter Abo-Ansicht. Zeigt K1, dass auch sie Einträge hinterlassen, bekommen sie
   denselben Ersatz.

Erwartung (Schätzung, in K8 zu messen): Hauptfaden-Arbeit bei angeheftetem Board −40 %, Beobachtungs-Einträge konstant.

### 3.2 Abo-Abfrage (L3)

| Punkt | Heute | Neu |
|---|---|---|
| Besitzer | `.task` der Ansicht | `UsageStore` am Modell, gestartet/gestoppt über `agentsFeed.isVisible && samplingActive` |
| Takt | 120 s | **600 s**, Lightweight **900 s**; zusätzlich sofort beim Aufklappen der Abo-Zeile, wenn der Stand älter als 120 s ist |
| Bildschirm aus / Ruhezustand | läuft weiter | ruht; beim Aufwachen ein Lauf, wenn älter als der Takt |
| Zeitlimit | keines | 30 s, dann `terminate()`, nach 2 s `kill`; `refreshing` wird in jedem Fall zurückgesetzt |
| `python3` fehlt | möglicher Systemdialog | vor dem Start `xcode-select -p` (Rückgabe ≠ 0 → kein Lauf, Zeile zeigt „—“) |
| Skript-Sperre (`THROTTLE` in `subscription_usage.py:17`) | 120 s | an den Takt angleichen: 590 s |
| Abschalten | nicht möglich | Schalter „Show subscription usage“ unter Settings → AI, Voreinstellung an; aus = kein Lauf, Zeile verschwindet |

Ersparnis (aus §1.4 gerechnet): 1,1 s je 120 s → 1,1 s je 600 s, also 0,9 % → 0,18 % eines Kerns; 200-MB-Spitzen fünfmal
seltener. Das Skript bleibt Python (der Start kostet nur 0,14 s; teuer sind die drei CLIs).
README und `PROJECT-STATE.md` §3 („Honesty“) bekommen den Satz: Headroom selbst öffnet keine Netzverbindung; die Abo-Zeile
startet die installierten Programme `codex`, `claude` und `agy`, die ihren Anbieter nach dem Kontingent fragen;
abschaltbar.

### 3.3 Hintergrund-Dateiarbeit (L5, L6)

- `OrchestratorWorkerSnapshot.read/readHistory`: je Datei `(mtime, Größe)` merken, nur geänderte Dateien neu lesen und
  dekodieren; Einträge für verschwundene Dateien entfernen. Dateien mit `mtime` älter als 24 h im Verlaufsordner gar nicht
  öffnen (nur `stat`).
- `SoloActivity.jobs` und `SoloHistory`: dasselbe Muster, dazu Lesegrenze 64 KB je Datei.
- `CodexThreads.load`: eine Verbindung offen halten (nur lesend, `SQLITE_OPEN_READONLY`) und nach 5 min ohne Abfrage
  schließen, statt je Lauf zu öffnen.
- Bei geschlossener Blase und nicht angeheftetem Board liest der Hintergrund-Takt nur, was die Menüleisten-Zahl braucht:
  Orchestrator-`live` und Solo-`live`; alle Verlaufsordner erst bei sichtbarem Dashboard (`keepReport`).
- Räumen: Headroom löscht in diesen Ordnern nichts (fremde Dateien). Das Räumen gehört dem Schreiber (Solo); Hinweis an
  den Solo-Chat mit der Grenze „älter als 7 Tage“ (§5 E4).

### 3.4 Zwei Maschinen (Z1–Z7, A1)

**Z1 – Messung auf Abruf statt Einfrieren.** Der Fern-Mac misst bei dunklem Bildschirm weiter nichts von selbst, aber er
antwortet ehrlich:
1. `remoteAgentsDemanded()` (`MonitorModel.swift:1596-1600`) verliert `guard samplingActive`. Ist die Messung pausiert,
   stößt der Abruf **einen** Systemwert (`sampler`, `cpuSampler`, ohne GPU-/Power-Verlauf) und **einen** Agentenlauf an,
   höchstens alle 15 s; es wird kein Timer neu gestartet.
2. `pauseSampling()` setzt `queryState.update(system: nil)` und `update(agents: nil, apps: nil)`. Ein alter Client sieht dann
   Leere statt Altem.
3. Die Antwort bekommt das zusätzliche Feld `measuredAt` (Sekunden, optional). Der Client wertet `at − measuredAt > 45 s`
   als `.stale`. Alte Clients verwerfen das unbekannte Feld (Positivliste), das Format bleibt V1.
4. Anzeige bei `.stale`: Gerätezeile gedimmt mit „asleep“ statt Lastwerten, keine Zählung in der Menüleiste.

Kosten auf dem Fern-Mac: ein Agentenlauf je Abruf, nur solange ein anderer Rechner fragt (vor der Runde ≈ 22 ms je Lauf
laut `messung-mu0.md`; mit den neuen Quellen in K9 neu zu messen).

**Z2:** `QueryState.remoteStatus` meldet für `status == nil` ohne Aktivität `"idle"` und lässt Zeilen mit Kennung
`codex-run:` / `agy-run:` weg (sie stecken schon in `subagents`). Der Client zählt nur `"busy"`; `nil` zählt nicht.
Beides zusammen bleibt mit einem alten Stand auf der Gegenseite verträglich (schlimmstenfalls zu wenig statt zu viel).

**Z3:** erst nachstellen (Gerätetest G-Z3: ein Solo-Worker auf dem Pro, Zahl und Zeilen auf dem Air ablesen). Wenn doppelt:
antwortet der Fern-Mac mit `.ok`, ist seine eigene Zählung maßgeblich und `peerWork` wird nicht addiert; die hier bekannten
Solo-Jobs liefern dann nur noch Rolle und Aufgabe zur passenden Fern-Zeile.

**Z4 / A1 – eine Geräte-Tabelle.** Neue Datei `DeviceDirectory.swift`:
- `localName`: Einstellung `localDeviceName`, Voreinstellung aus dem Produktnamen wie heute („Air“, „Pro“, sonst Rechnername).
- `names: [Alias: Anzeigename]`: Einstellung `remoteHostNames`, je Eintrag in Settings → Remote ein Textfeld „Name“.
  Voreinstellung = Alias. Einmalige Übernahme: `mbp` → „Pro“, `mac` → „Air“, damit sich für den Nutzer nichts ändert.
- Funktionen `displayName(for:)`, `isLocal(_:)`, `peers`. Alle sieben Stellen aus A1 rufen nur noch diese drei.
- `LocalDeviceIdentity` bleibt als Quelle der Voreinstellung; `localIsPro` in `AIWorking` wird zu „lokaler Name“.

**Z5:** kein Übertragen des Verlaufs in diesem Meilenstein (eigenes Thema, M-Ü4). Stattdessen eine ehrliche Zeile im
Reiter des Fern-Macs: „History and usage are shown on that Mac only.“

**Z6:** „nicht erreichbar“ nur bei `.offline`. **Z7:** Kennung der Fern-Zeile aus Alias, Werkzeug, Titel und Startminute.

### 3.5 Oberfläche (O1–O15)

Sprache (O1, A4): „AI agents“, „Left this week“, „Memory“, „All“, „n chats · n working“, „idle“, „working“, „editing“,
„building“, „since 14 min“, „now“, „waited for you 1 min · paused 5 min“, „Processes“, „Codex chats“, „Always on top“,
„Compact view“. Alle Dauertexte über eine Stelle `DurationText` (A6): `<1 min`, `14 min`, `1 h 05 min`.

Zeilenraster (O6, O9, O10), Board 384 pt, Innenrand 18 pt:

| Spalte | Breite | Inhalt |
|---|---|---|
| Aufklappen | 16 pt | Pfeil oder leerer Platz |
| Vergrößern | 16 pt | Symbol oder leerer Platz |
| Werkzeug | 56 pt | Name in Werkzeugfarbe, Lauflicht nur bei Arbeit |
| Titel / Unterzeile | Rest | Titel 13 pt; Unterzeile 11 pt: Modell · Stufe · Zustand · Dauer |
| Speicher | 64 pt | Zahl rechtsbündig, darunter Balken relativ zur größten Zeile des Abschnitts |

Gerätezeile (O5): `Name ●● CPU 34 % · GPU 33 % · 14.0 / 16 GB` links, `1 working · 19 W` rechts, eine Zeile; per
`ViewThatFits` unter 360 pt zweizeilig.
Zählung (O4): Kopf und Gerätezeile lesen dieselbe Funktion in `AgentsCounting`; „chats“ = sichtbare Hauptzeilen des
Reiters, „working“ = Zeilen mit Zustand arbeitet plus arbeitende Unteragenten.
Übrige Punkte wie in der Tabelle §2.4. Jede Änderung wird mit `SnapshotTests` gerendert (Board, Blase, Reiter, Fern-Mac
offline) und gegen die Regeln „kein Springen“, „kein Hover-Wachsen“ geprüft.

### 3.6 Aufbau und Ordnung (A2–A10)

- A2: Leser aus den Ansichten lösen: `CodexThreadStore` (aus `CodexThreads.swift`), `OrchestratorWorkerStore`,
  `UsageStore` (§3.1). Ansichten bekommen nur Werte.
- A3: neue Datei `docs/architektur/solo-schnittstelle.md`: Ordner, Dateiformat, wer schreibt, wer liest, wer räumt, feste
  Pfade. Die zwei festen Pfade werden Einstellungen mit diesen Werten als Voreinstellung.
- A5: alte Routing-Generation samt ihrer Tests entfernen.
- A7: eine Bereinigungsfunktion (`SecretRedaction`), die anderen rufen sie.
- A8: `ueberblick.md`, `PROJECT-STATE.md` (Quellkarte, Zahlen), README nachziehen.
- A9: `.gitignore` um `__pycache__/` und `.solo/` ergänzen.
- A10: kein Umbau der großen Dateien in diesem Meilenstein (kein Nutzen für CPU oder RAM, hohes Risiko bei rotem Stand).

---

## 4. Reihenfolge (Kartenhinweise)

| Karte | Inhalt | Rolle | Fertig wenn |
|---|---|---|---|
| K0 | Stand sichern: `.gitignore` (A9), dann Sicherungscommit des Arbeitsbaums (§5 E1) | Hauptchat | `git status` leer bis auf das PNG |
| K0b | Rote Tests klären, je Test: Regel geändert (Test anpassen, mit Begründung) oder Rückschritt (Code richten). `testLaunchCandidates…` erst nach E3 | diagnose, dann umsetzer | `swift test` 0 Fehler; Bildtest `testRenderLightweightCharts` an HEAD und am Stand verglichen |
| K1 | Ursache L2 per A/B: Entwicklungsbau mit `MallocStackLogging=1`, `heap` / `malloc_history` auf die Einträge; je 10 min mit (a) Bereichsschalter ersetzt, (b) Abo-Ansicht ausgebaut. Dazu Zähler (nur DEBUG): Feed-Veröffentlichungen und Layout-Durchläufe je Minute. Ruhemessung 30 min „angeheftet, niemand arbeitet“ | diagnose | Ursache mit Aufrufkette benannt; Ruhewert CPU und Footprint in `messung-mk1.md` |
| K2 | §3.1 Kopf: `RangeSwitch`, Layout-Cache, `UsageStore` | umsetzer | Einträge über 30 min konstant (± 50), Profil: `AgentsPanelLayout.sizes` < 5 % der aktiven Hauptfaden-Zeit |
| K3 | §3.2 Abo-Abfrage samt Schalter, Zeitlimit, README-Satz | umsetzer (Risiko: startet fremde Programme → Skill `risiko`) | in 30 min höchstens 3 Läufe; bei dunklem Bildschirm 0 |
| K4 | L4 doppelte Veröffentlichung, §3.3 Dateiarbeit | umsetzer | Feed-Test grün; Hintergrundlauf öffnet keine unveränderte Datei (Test mit Zähler) |
| K5 | §3.4 Z1, Z2, Z6, Z7 | umsetzer, vorher kartenplaner Opus hoch (Sicherheit: Abfrageformat) | Tests für pausierten Server (leer, `measuredAt`), Zählung nil / Laufzeile; zweitblick ohne hohen Befund |
| K6 | §3.4 Geräte-Tabelle (Z4, A1) | umsetzer | kein `"mbp"` / `"mac"` mehr außerhalb `DeviceDirectory` und der Übernahme |
| K7 | §3.5 Oberfläche | oberflaeche | Bilder gerendert und abgenommen, Blasenhöhe in allen Reitern gleich |
| K8 | §3.6 Aufbau, Doku | umsetzer | Solo-Schnittstelle beschrieben, tote Routing-Teile weg, Doku-Zahlen stimmen |
| K9 | Abschlussmessung: 1 h angeheftet in Ruhe, 1 h mit Arbeit, eine Nacht; Kindprozesse mitgezählt (`scripts/` bekommt das Messskript für Nachfahren) | Hauptchat | Zahlen in `messung-mk1.md`, Urteil gegen §4.1 |
| G | Gerätetest durch den Nutzer: G-Z1 Pro-Bildschirm sperren, Air zeigt „asleep“ bzw. frische Werte; G-Z3 Solo-Worker auf dem Pro; Update auf `mbp` nur nach ausdrücklichem Ja | Nutzer | – |

K2–K4 und K5–K6 berühren getrennte Dateien bis auf `MonitorModel.swift`; deshalb nacheinander, nicht parallel.

### 4.1 Zielwerte (in K9 zu bestätigen, nicht versprochen)

| Größe | Ziel | Begründung |
|---|---|---|
| CPU angeheftet, Ruhe, **einschließlich Kindprozesse** | ≤ 1,5 % | Budget M-Ü0, jetzt ehrlich mit Kindprozessen |
| Footprint-Zuwachs zwischen Stunde 1 und Stunde 10 | ≤ 2 MB | kein stetiges Wachstum mehr |
| Beobachtungs-Einträge | < 500, konstant | L2 behoben |
| Footprint angeheftet | wird nach K2 neu gemessen; das alte Budget ≤ 40 MB stammt aus der Zeit vor Verlauf, Solo und Abo-Zeile (§5 E2) | „measure, don't assume“ |
| Tests | 0 Fehler | – |

---

## 5. Offene Entscheidungen mit gewähltem Default

| Nr. | Frage | Default |
|---|---|---|
| E1 | Den ungesicherten Stand (77 + 40 Dateien) vor den Korrekturen committen? | Ja, als ein Sicherungscommit auf `main`, im Text „Tests: 10 rot, siehe konsolidierung-konzept.md“. Ohne das ist keine der Korrekturen prüfbar oder zurücknehmbar |
| E2 | Speicher-Budget für das angeheftete Board | nach K2 messen und dann festlegen; Vorschlag ≤ 55 MB im Stundenmittel, Spitze ≤ 90 MB |
| E3 | `launchCandidates` umfasst jetzt auch Claude- und ChatGPT-Codex-Wurzeln (Test aus M-X2 rot) | als Rückschritt behandeln und auf `[Codex, agy]` zurückführen, außer die Erweiterung war gewollt (dann Test und `codex-unter-claude.md` anpassen, Kosten der zusätzlichen `KERN_PROCARGS2`-Lesungen messen) |
| E4 | Wer räumt `SoloHistory` und `OrchestratorWorkersHistory`? | Solo (Schreiber), Grenze 7 Tage; Headroom liest nur Dateien der letzten 24 h |
| E5 | Bedeutung des gestrichelten Rahmens | entfällt; ein ruhiger Rahmen für alle Chats |
| E6 | „Immer oben“ in der Fußzeile | in die Einstellungen; Fußzeile nur Symbole |
| E7 | Sprache der Oberfläche | Englisch (bestehende Regel). Falls Deutsch jetzt gewollt ist: Regel in `PROJECT-STATE.md` ändern und dann **alles** deutsch |
| E8 | Abo-Zeile Voreinstellung | an, abschaltbar |

## 6. Nicht geprüft

- Der Fern-Mac selbst: keine Verbindung zu `mbp` aufgebaut, Z1 und Z3 sind am Code belegt, nicht am Gerät nachgestellt.
- Ruhewert der CPU (während der Messung liefen Build, Tests und Agenten); Auslöser der 187-MB-Spitze.
- Ursache des Speicherzuwachses (zwei Kandidaten, K1).
- Blase im Betrieb (nur als Bild gerendert), Hover am Gerät, Settings-Fenster.
- `RunLedger`-Räumung, Bild-Caches der Menüleiste, `TranscriptHistory` / `RolloutHistory` im Inneren, `package.sh` und
  Signierung mit dem Python-Skript im Bündel.
- Ob die fünf Puls-Tests und der Hover-Test am Testumfeld oder am Code scheitern.
