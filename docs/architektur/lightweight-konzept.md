# Lightweight-Modus – Detailkonzept (M-LW1)

Stand 2026-11-17. Nur Konzept, nichts gebaut. Für Kartenplaner und Umsetzer (Opus).
Grundlage: `ueberblick.md`, `PROJECT-STATE.md` §3/§4, Messungen `messung-ml1.md`, `messung-ml2.md`, `messung-mu0.md`, `messung-mx2.md`, `messung-mu2.md`, Code (HEAD caee256 plus Arbeitsbaum).

## 0. Auftrag und Kurzfassung

Nutzer wörtlich:
- „Wie können wir noch weiter CPU und RAM-Leistung sparen, dass wir eine in den Settings Lightweight aktivieren und deaktivieren können.“
- „dass nicht mehr aufgezeichnet wird, die GPU-Auslastung über die Zeit, genauso dass Power, die Auslastung über die Zeit, nicht mehr angezeigt wird, nicht mehr gemessen wird.“
- „dass wir da einiges an CPU und RAM nochmal einsparen können vielleicht.“

Gemeint ist die Blase aus der Menüleiste mit den Reitern RAM · CPU · GPU · POWER · TEMP · BATTERY.

**Kurzfassung, ehrlich:**
1. GPU- und Power-Verlauf abzuschalten ist der Wunsch des Nutzers und kommt in den Modus. Bei geschlossener Blase spart das aber **kaum etwas**. Beide Werte werden im 1-s-Takt ohnehin gemessen, weil der Compute-Punkt (max(CPU, GPU)), das Watt-Item und die Akkufarbe sie brauchen. Der Verlauf selbst sind 450 Punkte mit je 8–16 Byte. Spürbar wird es nur bei offenem GPU- oder POWER-Reiter (keine Kurve mehr zu zeichnen).
2. Die großen Hebel liegen woanders. Am größten ist **`top` bei offener CPU-Ansicht**: laut `Bands.swift:41-45` etwa 0,9 s CPU je Lauf, alle 10 s, also bis ~9 % eines Kerns. Das läuft in einem Kindprozess und fehlt in **allen** bisherigen Messungen, weil diese nur `ps -o time` des Headroom-Prozesses zählen. Dazu kommen der TEMP-Reiter (3,6 % eines Kerns, belegt), das Temperatur-Item (0,37 %, belegt, falls an), das Neuzeichnen der offenen Blase im Sekundentakt und der Agenten-Takt.
3. RAM: Der Modus senkt den Footprint nur wenig (Schätzung 0–4 MB). Der Rest ist Zerstückelung nach dem Öffnen (`messung-ml2.md`), und Heap-Rückgabe ist widerlegt. Wirksam wären nur Maßnahmen, die beim Öffnen weniger allozieren: kein Chat-Verlauf, keine Programm-Icons.
4. Der Menüleisten-Takt 1 s bleibt (Owner-Entscheidung, `MonitorModel.swift:556-566`). Lightweight lockert ihn **nicht**.

---

## 1. Bestandsaufnahme

### 1.1 Takte und Timer

| Takt | Fundstelle | Intervall | Läuft wann | Kosten (Quelle) |
|---|---|---|---|---|
| Haupttakt `tickPressure` | `MonitorModel.swift:694-703`, `Bands.swift:8,11` | 1 s, Toleranz 0,2 s | immer | 13 ms je 10 s Hauptfaden ≈ 0,13 % (belegt, `messung-ml2.md`) |
| Prozess-Scan `refreshProcesses` | `MonitorModel.swift:719, 729-749, 573, 577` | 3 s (Blase offen und RAM/CPU), sonst 30 s | immer | 4 ms je Scan (§4); bei offenem Dashboard 66 ms je 10 s vor M-Ü0 (belegt, `messung-mu0.md`) |
| `top -l 2 -s 1` (Systemprozesse) | `ProcessScanner.swift:596-620`, `MonitorModel.swift:1026-1031`, `Bands.swift:41-45` | Höchstalter 10 s offen, 300 s zu | nur bei `showEverything` oder offener CPU-Ansicht | ~0,9 s CPU je Lauf bei ~925 Prozessen (Kommentar in `Bands.swift`, **nicht** in einer Messdatei belegt; `messung-ml1.md` „Offene Punkte“: Kosten fehlen). Kindprozess, fehlt in `ps -o time` von Headroom |
| Agenten-Takt `tickAgents` | `MonitorModel.swift:1266-1297`, `AgentSampler.swift:47-63` | 15 s Hintergrund, 10 s angeheftet, 3 s Dashboard | solange AI-Item an (oder Fernbedarf) | Dashboard: 67 ms je 10 s ≈ 22 ms je Lauf (belegt, `messung-mu0.md`); Hintergrund nicht getrennt gemessen (Schätzung 3–8 ms je Lauf) |
| Temperatur fürs Menüleisten-Item | `MonitorModel.swift:782-787`, `Bands.swift:24-30` | jeder Tick (`temperatureEveryNTicks = 1`) | nur wenn Item „Chip temperature“ an (Voreinstellung aus) | 3,67 ms je s = 0,37 % (belegt, `Bands.swift:26-28`) |
| TEMP-Aufzeichnung `tickThermal` | `MonitorModel.swift:851-894`, `Bands.swift:31-38` | 0,5 s | nur bei offenem TEMP-Reiter | 18,15 ms je 0,5 s = 3,6 % (belegt, `Bands.swift:33-34`) |
| Fernabfrage `RemoteMonitor` | `RemoteMonitor.swift:19-20, 104` | 15 s, Dashboard 5 s | nur bei eingeschaltetem Fern-Mac | nicht Teil von Lightweight (Nutzer schaltet Fern-Macs selbst) |
| `QueryServer` | `QueryServer.swift:5` | kein Timer | nur bei Abfrage | – |
| Akku | `MonitorModel.swift:705-716, 768-773` | Systemmeldungen; Registry nur bei offenem POWER/BATTERY | immer | vernachlässigbar |
| Verlauf sichern `persistIfDue` | `MonitorModel.swift:1106-1110`, `1553-1556` | 60 s und beim Schließen | immer | JSON von ≤ 450 Punkten, < 100 KB (`MonitorModel.swift:1538`); nicht gemessen, Schätzung < 0,01 % |
| Leak-Radar sichern | `LeakRadar.swift:152-154, 276` | 300 s und beim Schließen | immer | klein (nicht gemessen) |

### 1.2 Messungen je Haupttakt (`tickPressure`, `MonitorModel.swift:751-841`)

| Messung | Zeile | Abnehmer | Kosten |
|---|---|---|---|
| Speicher `host_statistics64` | 752 | RAM-Punkt, RAM-Reiter, Verlauf | im Tick enthalten |
| CPU `host_processor_info` | 757 | Compute-Punkt, CPU-Reiter, Verlauf | im Tick enthalten |
| **GPU** IORegistry `PerformanceStatistics` | 758, `SystemSamplers.swift:169-180` | **Compute-Punkt** (`Load.compute`, Z. 943), GPU-Reiter, Agenten-Kopf (Z. 1461), Abfrage (Z. 800), Verlauf | 0,28 ms je Abfrage (§4) ≈ 0,03 % |
| **Leistung** SMC `PSTR/PDTR/PPBR` | 769, `PowerSampler.swift:48-60` | **Watt-Item** (Z. 1003-1018), **Akkufarbe** (`Bands.swift:355-380`, „Die Messung schlägt die Meldung“), Agenten-Kopf, POWER-Reiter, Verlauf | 0,91 ms für drei Schlüssel (§4) ≈ 0,09 % |
| Spannung/Strom (3 weitere SMC-Schlüssel) | 768-769 | nur POWER-Reiter | nur bei offenem POWER/BATTERY |
| Temperatur | 782-787 | Temperatur-Item | siehe 1.1 |

Gesamt, Blase zu: **0,52–0,7 % CPU** (belegt, `messung-ml2.md` 0,7 %, `messung-mx2.md` 0,54 %/0,52 %). Das frühere Ziel < 0,3 % ist bei 1-s-Takt unrealistisch (`messung-ml2.md`). Verteilung auf dem Hauptfaden (64 ms je 10 s): **Menüleiste zeichnen ≈ 27 ms**, `tickPressure` 13 ms, Rest (Agenten-Hintergrund, Scan, Timer) ≈ 24 ms.

### 1.3 Aufzeichnungen (über die Zeit)

| Aufzeichnung | Fundstelle | Inhalt | Größe | Datei |
|---|---|---|---|---|
| Systemverlauf `history: [MemorySample]` | `MonitorModel.swift:191, 555, 570-572, 805-814, 1525-1531` | ein `MemorySample` mit allen Feldern, darunter `gpuPercent`, `watts`, `dcInWatts`, `batteryPercent`, Temperaturen (`MemorySampler.swift:36-72`) | fest 450 Punkte, Abstand = Zeitfenster/450, mindestens 1 s; im Heap 82 KB (belegt, `messung-ml1.md`) | `pressure.json` (`MonitorModel.swift:1539-1556`) |
| GPU-Verlauf | Feld `gpuPercent` in obiger Reihe, gezeichnet in `NebulaView.swift:691-692` | – | 450 × 8 Byte | mit `pressure.json` |
| Power-Verlauf | Felder `watts`, `dcInWatts`, gezeichnet `NebulaView.swift:694-695`, Skala `MonitorModel.swift:1604-1609`, Mittelwert `NebulaView.swift:1679-1683`, Rückblick `NebulaView.swift:411, 550` | – | 450 × 2 × 9 Byte | mit `pressure.json` |
| Leak-Radar je Programmgruppe | `LeakRadar.swift:54-67, 103-159` | Speicher je Gruppe, ~60 Punkte im Fenster | `LeakRadar.Point`-Arrays 129 KB (belegt, `messung-ml1.md`) | `history.json` |
| TEMP-Spur `thermalTrace` | `MonitorModel.swift:236, 864-893` | 0,5-s-Punkte, 180 s | ≤ 360 Punkte, nur bei offenem Reiter | keine |
| Chat-Verlauf (M-Ü2/M-Ü2b) `historyCache` | `AgentSampler.swift:144-150, 395-460, 700-745` | Phasen je aufgeklapptem Chat aus Transkript bzw. Codex-Rollout, 60 min | Lesebudget 2 MiB je Lauf ≈ 13–17 ms (belegt, `messung-mu2.md`), 10 min Halten; Heap nicht gemessen | keine |

### 1.4 Caches im Speicher (Auswahl, die einen Hebel haben könnten)

| Cache | Fundstelle | Größe |
|---|---|---|
| Programm-Icons `iconCache` | `ProcessScanner.swift:130, 229-242` | nie geleert; Posten `CG image` 2,3 MB nach 5 min, 6,1 MB nach 1 h mit Dashboard (belegt, `messung-ml1.md`) |
| Bundle-/Team-/Namens-Caches | `ProcessScanner.swift:117-131` | zusammen mit den Prozesstabellen ca. 0,26 MB (belegt, `messung-ml1.md`) |
| Agenten-Caches (`transcriptCache`, `agentCountCache`, `launchCache` …) | `AgentSampler.swift:184-203` | nicht gemessen; Transkript-Teile werden beim Schließen geleert (`MonitorModel.swift:1253`) |
| Blasen-Ansicht | `TransientPanel.swift:158-175` | wird beim Schließen freigegeben (E15); Footprint bleibt trotzdem 35 MB statt 26 MB (Zerstückelung, `messung-ml2.md`) |

### 1.5 Ansichten (Reiter) und was sie neu zeichnen

Die ganze Blase (`NebulaSurface`, `NebulaView.swift:14-122`) beobachtet das ganze Modell. `sample`, `cpu`, `gpu`, `power`, `displayCPU/GPU` sind `@Published` (`MonitorModel.swift:190, 216-236, 914-915`) und ändern sich **jede Sekunde**. Deshalb rechnet SwiftUI die Blase im Sekundentakt neu, einschließlich des `Canvas` mit 450 Punkten (`NebulaView.swift:625-830`). Die Menüleiste beobachtet nur `MenuBarState` (`MonitorModel.swift:164-177`) und hängt nicht daran.

| Reiter | Kopf | Kurve (116 pt, `NebulaView.swift:454-461`) | Bereich darunter |
|---|---|---|---|
| RAM | PRESSURE, USED | Druck/Belegung aus `history` | Programmliste |
| CPU | CPU, Spitzenreiter | CPU aus `history` | Programmliste, mit `top`-Werten |
| GPU | GPU, MEMORY | **GPU aus `history`** | `GPUPanel` (`NebulaView.swift:1447`) |
| POWER | SYSTEM, DC IN | **Watt aus `history`**, Skala `chartTop` | `EnergyPanel` mit „Average system total“ aus `history` |
| TEMP | CPU °, GPU ° | eigene Spur `ThermalTrace` (`NebulaView.swift:834`) | `ThermalPanel` |
| BATTERY | CHARGE, HEALTH | Ladestand aus `history` | Akku, Ladegrenze |

Gemessen bei offener Blase: AI-Dashboard 3,1 % → 2,5 % nach „3-s-Scan nur in RAM/CPU“, davon Neuzeichnen ≈ 160 ms je 10 s (belegt, `messung-mu0.md`). Für RAM/CPU/GPU/POWER gibt es **keine** eigene Messung.

---

## 2. Maßnahmen

Legende: **Einsparung** in Prozentpunkten (pp) eines Kerns bzw. MB Footprint; „belegt“ = aus Messdatei oder gemessener Einzelkosten gerechnet, „Schätzung“ = nicht gemessen. Aufwand S ≤ ½ Tag, M ≤ 1–2 Tage, L mehr.

### 2.1 Übersicht

| Nr. | Maßnahme | Für den Nutzer | CPU | RAM | Risiko | Aufwand | Im Modus |
|---|---|---|---|---|---|---|---|
| **L1** | GPU-Verlauf nicht mehr aufzeichnen, nicht zeigen | GPU-Reiter ohne Kurve, Kopfzahlen live | zu: ≈ 0 (Schätzung < 0,01 pp); GPU-Reiter offen: −0,1 bis −0,3 pp (Schätzung) | < 0,01 MB | gering | M (mit L2) | ja (Nutzerwunsch) |
| **L2** | Power-Verlauf nicht mehr aufzeichnen, nicht zeigen | POWER-Reiter ohne Kurve, Skala und Mittelwert; Live-Watt bleiben | zu: ≈ 0; POWER offen: −0,1 bis −0,3 pp (Schätzung) | < 0,01 MB | gering | M (mit L1) | ja (Nutzerwunsch) |
| L2b | Leistung gar nicht mehr messen, wenn Watt- **und** Akku-Item aus sind | nichts Sichtbares (die Abnehmer sind ja aus) | −0,09 pp (belegt aus 0,91 ms) | – | gering | S | ja |
| L1b | GPU gar nicht mehr messen | Compute-Punkt zeigt nur noch CPU; GPU-Reiter leer | −0,03 pp (belegt aus 0,28 ms) | – | **berührt §3** (Compute = max(CPU, GPU), Owner-Entscheidung) | S | nur nach Frage F1 |
| **L3** | `top` seltener: Höchstalter offen 10 s → 60 s, zu 300 s → 900 s | Systemprozesse in der CPU-Liste bis 60 s alt | CPU-Reiter offen: bis −7,5 pp systemweit (Rechnung aus 0,9 s je Lauf, **Zahl vorher belegen**, K0); zu mit `showEverything`: −0,2 pp | – | mittel: CPU-Werte der Systemzeilen träger | S | ja |
| **L4** | TEMP-Aufzeichnung 0,5 s → 1 s | TEMP-Kurve halb so fein | TEMP offen: −1,8 pp (belegt aus 18,15 ms je Lauf) | Spur halb so lang | **Owner-Vorgabe 0,5 s** (`Bands.swift:31-34`) | S | nach Frage F3 |
| **L5** | Temperatur-Item alle 5 Ticks statt jeden | Gradzahl in der Menüleiste bis 5 s alt | −0,29 pp, nur wenn Item an (belegt aus 3,67 ms je s) | – | gering; Owner hatte 3 → 1 Tick gestellt | S | nach Frage F3 |
| **L6** | Blase im 2-s-Takt neu zeichnen (Menüleiste bleibt 1 s) | Kopfzahlen und Kurve in der offenen Blase springen alle 2 s | Blase offen: −0,3 bis −0,8 pp (Schätzung: knapp die Hälfte des Neuzeichnen-Anteils) | – | **berührt 1-s-Entscheidung** (nur Blase, nicht Punkte); Hover-Zeiger muss weiter sofort reagieren | M | nach Frage F3 |
| **L7** | Agenten-Takt: Hintergrund 15 s → 30 s, Dashboard 3 s → 5 s, angeheftet 10 s → 15 s | AI-Zahl bis 30 s alt; Dashboard alle 5 s | zu: −0,02 bis −0,05 pp (Schätzung); Dashboard offen: −0,3 pp (rechnerisch, `messung-mu0.md`) | – | gering; „working“-Puls kommt später | S | ja |
| **L8** | Chat-Verlauf (60-min-Streifen, M-Ü2/M-Ü2b) im Modus aus | Aufgeklappter Chat ohne Streifen und Prompt-Hover; Liste, Zählung, Modell/Stufe bleiben | beim Aufklappen −13 bis −17 ms je Lauf bis geladen (belegt, `messung-mu2.md`), danach ≈ 0 | Schätzung −0,5 bis −3 MB (Lesepuffer, Phasen, weniger Zerstückelung) | gering; M-Ü2b ist noch im Bau | M | nach Frage F4 |
| L9 | Programmliste ohne Icons, Icon-Cache beim Schließen leeren | Liste ohne App-Icons | ≈ 0 | Schätzung −1 bis −4 MB (`CG image` 2,3 → 6,1 MB, `messung-ml1.md`) | sichtbarer Abstrich; Icons beim Öffnen neu zu laden kostet CPU | S | **nicht** in Stufe 1 (siehe 2.3) |
| L10 | Watt-Item ruhiger: Totzone 0,75 W → 2 W | Wattzahl springt seltener | Schätzung −0,05 bis −0,15 pp (Anteil am Menüleisten-Zeichnen von 27 ms je 10 s, Anteil des Watt-Items unbekannt) | – | gering | S | erst nach K0 (nur, wenn das Watt-Item den Hauptteil des Zeichnens ausmacht) |

### 2.2 Einzelheiten

**L1 + L2 – GPU- und Power-Verlauf aus (Kern des Nutzerwunsches).**
- Aufzeichnung: Im Modus schreibt `tickPressure` `gpuPercent`, `watts` und `dcInWatts` **nicht** in den Verlaufspunkt (`MonitorModel.swift:810-813`). Dafür wird `MemorySample.gpuPercent` optional (`MemorySampler.swift:58`). Grund ist die Regel im Code „Nur Gemessenes aufzeichnen; ein stehengebliebener Wert wäre eine erfundene Kurve“ (`MonitorModel.swift:794`): eine 0 statt „nicht gemessen“ zeichnete nach dem Ausschalten eine falsche Nulllinie. Alte `pressure.json` lassen sich weiter lesen (Optional wird per `decodeIfPresent` dekodiert); das muss ein Test belegen.
- Messung: Die **Live**-Werte bleiben, weil sie Abnehmer außerhalb des Verlaufs haben: GPU → Compute-Punkt (§3 „Two dots … compute = max(CPU, GPU)“), Leistung → Watt-Item und Akkufarbe („Die Messung schlägt die Meldung“, `Bands.swift:374`). „Nicht mehr gemessen“ im wörtlichen Sinn ist L1b/L2b und hängt an Frage F1/F2.
- Anzeige: siehe §3.3.
- Einsparung: Bei geschlossener Blase fast keine. Belegt ist das durch die Größen (82 KB für den ganzen `[MemorySample]`, `messung-ml1.md`) und dadurch, dass die Messung bleibt. Gewinn gibt es nur bei offenem GPU-/POWER-Reiter (keine Kurve). Das muss der Bericht an den Nutzer offen sagen.

**L2b – Leistung nur messen, wenn jemand sie braucht.** Bedingung: Modus an, Watt-Item aus, Akku-Item aus (oder kein Akku) und POWER/BATTERY nicht offen. Dann setzt `tickPressure` keinen SMC-Zugriff ab, und `power` bleibt leer. Der Agenten-Kopf zeigt dann keine Watt; das ist ehrlich, denn es wird nichts gemessen.

**L3 – `top` seltener.** `Tuning.systemStatsMaxAgeOpen/Closed` (`Bands.swift:44-45`) bekommen Lightweight-Gegenstücke. Die Regel aus §3 bleibt unberührt: `top` läuft weiter mit `-l 2` im Hintergrund, nur seltener. Die Altersgrenze `maxAge + 60` (`ProcessScanner.swift:583`) wächst automatisch mit. Vor dem Bau belegt K0 die tatsächlichen Kosten je Lauf (CPU-Zeit des Kindprozesses). Ist die 0,9 s Wandzeit statt CPU-Zeit, schrumpft der Hebel entsprechend.

**L4/L5 – Temperatur.** Beides sind Owner-Vorgaben mit gemessener Begründung im Code. Darum nur im Modus und nur nach Frage F3.

**L6 – Blase im 2-s-Takt.** Die Menüleiste (`MenuBarState`) bleibt beim 1-s-Takt. Im Modus und bei offener Blase setzt der Tick die veröffentlichten Größen der Blase (`sample`, `cpu`, `gpu`, `power`, `displayCPU/GPU`) nur bei jedem zweiten Tick. Das muss an **einer** Stelle geschehen (Hilfsfunktion `publishesBubble(tick:)`, testbar), sonst laufen Kopf und Kurve auseinander. Der Verlaufspunkt wird weiter nach `historyPointInterval` angehängt. Hover und Klicks reagieren weiter sofort (`@State`). Ob das wirkt, zeigt nur die Messung. Ohne Wirkung wird L6 wieder entfernt (wie `MemoryRelief`).

**L7 – Agenten-Takt.** `AgentCadence.interval` (`AgentSampler.swift:47-54`) wird abhängig vom Modus. `RemoteMonitor` bleibt unverändert, denn den Fernbedarf bestimmt der andere Mac.

**L8 – Chat-Verlauf aus.** Im Modus ruft der Sampler den Verlaufsleser nicht auf, `historyCache` bleibt leer, Streifen und Prompt-Hover entfallen (Hinweiszeile statt Streifen, gleiche Zeilenhöhe). Erst nach dem Abschluss von M-Ü2b bauen (dieselben Dateien sind gerade im Arbeitsbaum geändert).

### 2.3 Bewusst nicht im Modus (verworfen oder später)

| Kandidat | Grund |
|---|---|
| Haupttakt 1 s → 2 s | Owner-Entscheidung, im Code ausdrücklich als „stilles Zurückdrehen“ benannt (`MonitorModel.swift:556-566`). Nicht ohne neue Entscheidung des Nutzers |
| Prozess-Scan zu 30 s → 60 s | 4 ms je 30 s ≈ 0,013 %; Ersparnis ≈ 0,007 pp, nicht messbar. Der Leak-Radar braucht die Punkte (`LeakRadar.swift:65-67`) |
| Kürzeres Zeitfenster erzwingen | Die Punktzahl ist fest 450 (`MonitorModel.swift:555, 567-572`), also keine Wirkung auf CPU oder RAM |
| Heap-Rückgabe | belegt wirkungslos und entfernt (`messung-ml2.md`) |
| RAM-/CPU-/Akku-Verlauf abschalten | nicht verlangt; RAM-Kurve ist der Kern der App |
| L9 Icons | sichtbarer Abstrich mit unsicherem Gewinn; erst nach einer Allocations-Messung (Stufe 2, eigene Frage, wenn L1–L8 nicht genügen) |

---

## 3. Verhalten

### 3.1 Schalter und Umschalten zur Laufzeit

- Einstellung `lightweightMode` (UserDefaults, Voreinstellung **aus**), `@Published` im `MonitorModel`, `didSet` speichert und ruft `applyLightweight()`.
- `applyLightweight()` wirkt sofort, ohne Neustart. Sie stellt neu ein: Prozess-Scan-Takt (`applyProcessScanCadence`), Agenten-Takt (`updateAgentCadence`, Timer neu), TEMP-Spur (`updateThermalTrace`: läuft sie gerade, Timer mit neuem Intervall neu anlegen, Punkte bleiben), `top`-Höchstalter (wirkt beim nächsten Scan). Verlauf und Messung prüfen das Flag ab dem nächsten Tick.
- Alle Lightweight-Werte stehen gebündelt in `Tuning` (z. B. `Tuning.Light`), damit ein Blick alle Abweichungen zeigt.

### 3.2 Gespeicherte Verläufe – kein Datenverlust ohne Hinweis

- **Einschalten:** Nichts wird gelöscht. Vorhandene GPU- und Watt-Werte in `pressure.json` bleiben stehen, werden im Modus nur nicht gezeigt und altern mit dem eingestellten Zeitfenster heraus (höchstens 4 h, `HistorySpan`). Neue Punkte tragen für GPU und Watt „nicht gemessen“ (`nil`). RAM-, CPU- und Akku-Verlauf sowie der Leak-Radar laufen unverändert weiter.
- **Hinweis** in der Einstellung (Note der Zeile, Englisch), etwa: „Stops recording graphics and power over time and measures less often. What is already recorded is kept until it ages out of your time span.“
- **Ausschalten:** GPU- und POWER-Kurve erscheinen wieder. Ihr Stück aus der Lightweight-Zeit bleibt eine **Lücke**: Die Kurve wird bei `nil` unterbrochen und nicht überbrückt (gleiche Ehrlichkeitsregel wie bei der TEMP-Spur, `MonitorModel.swift:847-850`). Ältere Werte vor dem Einschalten sind, soweit noch im Fenster, wieder sichtbar. Der Mittelwert „Average system total“ rechnet nur über gemessene Punkte und nennt die Spanne nicht größer, als sie ist.
- Chat-Verlauf (L8): Der Cache wird beim Einschalten geleert (er ist ohnehin nur Lesestand aus dem Transkript, nichts geht verloren) und beim Ausschalten im Budget neu aufgebaut.

### 3.3 Settings

- Neue Gruppe **„PERFORMANCE“** ganz oben in `SettingsView` (vor „HISTORY“, `SettingsView.swift:27`). Darin eine `SettingRow` „Lightweight mode“ mit `Switch` und der Note aus 3.2.
- Ist der Modus an, steht darunter ein `Hint` mit dem, was ruht. Die Liste richtet sich nach den Antworten auf F1–F4, z. B. „Paused: graphics and power history, chat timelines. Slower: system processes in the CPU list (every minute), agent count (every 30 s), temperature view (once a second).“
- In „HISTORY“ ergänzt die Note von „Time span“ im Modus: „Applies to memory, processor and battery.“ (die Höhe ändert sich nur auf der Einstellungsseite, nicht in der Blase).

### 3.4 Reiter im Lightweight-Modus

Regel aus §3: Alle Ansichten teilen einen Codeweg und eine Regionshöhe; das Fenster darf beim Umschalten nicht springen. Darum:
- **Alle sechs Reiter bleiben**, gleiche Reihenfolge (`metricOrder`), gleiche Pfeil-Anker in der Menüleiste. Keine Reiter ausblenden, denn das verschöbe den Schalter und die Pfeile.
- **GPU:** Kopf live (GPU %, MEMORY %), Bildunterschrift unverändert. Die Kurvenfläche (116 pt, `NebulaView.swift:461`) zeigt einen ruhigen Platzhalter derselben Höhe: eine gedämpfte Zeile „Graphics history is off in Lightweight mode.“, kein Hover, keine Markierung. `GPUPanel` unverändert.
- **POWER:** Kopf live (SYSTEM, DC IN), Platzhalter „Power history is off in Lightweight mode.“, Skalenmarke („… W“) entfällt. In `EnergyPanel` entfällt die Zeile „Average system total“; die Region behält ihre feste Höhe. Spannung und Strom bleiben (nur bei offenem Reiter gemessen).
- **TEMP:** unverändert, Spur gegebenenfalls im 1-s-Abstand (F3). Die Unterzeile „Recorded twice a second …“ (`NebulaView.swift:1228`) wird dann zu „Recorded once a second …“.
- **RAM, CPU, BATTERY:** unverändert; in der CPU-Liste sind Systemzeilen gegebenenfalls bis 60 s alt (L3).
- Kein eigenes Abzeichen „Lightweight“ in der Blase (Linie „lieber entfernen als hinzufügen“). Die Platzhalter sagen, was los ist.
- Prüfung per Snapshot: alle sechs Reiter × Modus an/aus, gleiche Fensterhöhe beim Wechsel (bestehender Weg `SnapshotTests.swift`).

### 3.5 Regeln aus PROJECT-STATE §3 – wie sie gewahrt bleiben

1024er-Einheiten, „Memory Used“-Formel, `KERN_PROC_ALL`: unberührt. `top -l 2` im Hintergrund: bleibt, nur seltener. Kein Animieren von Höhenänderungen, kein Hover-Wachsen, keine Größenänderung beim Reiterwechsel: Platzhalter mit gleicher Höhe. Compute-Punkt = max(CPU, GPU): bleibt (L1b nur nach F1). 1-s-Takt der Menüleiste: bleibt. „Nur Gemessenes aufzeichnen“: `nil` statt 0.

---

## 4. Messplan

Gleiche Methode wie `messung-mx2.md`/`messung-mu0.md`, ergänzt um Kindprozesse.

**Aufbau.** Release-Bau (`./build.sh`) aus demselben Commit für Vorher und Nachher. Die App frisch starten, 60 s warten, Standard-Einstellungen des Nutzers (Watt- und Akku-Item an, AI-Item an, Temperatur-Item aus; Abweichungen notieren), keine Fern-Macs. Vorher = Modus aus, Nachher = Modus an, **in derselben App-Instanz** umgeschaltet. Reihenfolge A-B-B-A gegen Drift der Last. Die Blase öffnen und schließen nur per `osascript … click menu bar item <n> of menu bar 2` (`messung-mu0.md`), nie per Hand: ein Klick machte Messung A in `messung-mn1.md` ungültig. Das Unified Log auf Klicks prüfen.

**Größen.**
- CPU Headroom: Differenz `ps -o cputime -p <pid>` je 30-s-Fenster, 10 Fenster je Zustand. Angeben: Mittel, Median, Max.
- **Neu:** CPU einschließlich beendeter Kinder (`top`): `ps -S -o cputime -p <pid>`, dieselben Fenster. Zusätzlich die Zahl der `top`-Läufe (Unified Log oder `pgrep`-Zählung). Daraus CPU je `top`-Lauf (beantwortet den offenen Punkt aus `messung-ml1.md`).
- Speicher: `footprint` je Minute (Mittel, Spitze `phys_footprint_peak`), nach einem Öffnen/Schließen-Zyklus und nach 1 h zu.
- Verteilung: `sample <pid> 10` je Zustand, Anteile wie in `messung-mu0.md` (Neuzeichnen, `tickPressure`, `tickAgents`, `refreshProcesses`, Menüleiste).
- Menüleiste: Zahl der Bildwechsel je Item über 10 min (für L10). Dafür in K0 ein Zähler per `Logger`/`os_signpost`; das ist die einzige Code-Ergänzung für die Messung.

**Zustände (je A/B):**

| Z | Zustand | erwartet bewegt durch |
|---|---|---|
| Z1 | Blase zu, Standard | L2b (nur wenn Items aus), L7 |
| Z2 | Blase zu, Temperatur-Item an | L5 |
| Z3 | Blase offen, RAM | L6 |
| Z4 | Blase offen, CPU (mit `ps -S`) | L3, L6 |
| Z5 | Blase offen, GPU | L1, L6 |
| Z6 | Blase offen, POWER | L2, L6 |
| Z7 | Blase offen, TEMP | L4 |
| Z8 | AI-Dashboard offen, ein Chat aufgeklappt | L7, L8 |

**Bewertung.** Eine Maßnahme gilt als wirksam, wenn ihr Unterschied größer ist als die Schwankung zwischen den Fenstern (Richtwert: Unterschied der Mittel > 2 × Standardabweichung der Fenster). Was der Nutzer ausdrücklich wollte (L1, L2), bleibt auch ohne messbare Wirkung, und der Bericht sagt das. Alle anderen Maßnahmen ohne Wirkung werden wieder entfernt („kein Code ohne Beleg“, wie bei `MemoryRelief`). Vergleichswerte: zu 0,52–0,7 % / 25–28 MB; AI-Dashboard offen 2,5 % / 37 MB; Footprint nach Schließen 35 MB.

**Ergebnisdatei:** `docs/architektur/messung-mlw1.md` (Vorher/Nachher-Tabelle je Z, Rohdaten in `messung-mlw1/`).

---

## 5. Schnitt: Meilenstein M-LW1, Karten-Umrisse

Reihenfolge K0 → K1 → K2 → K3 → (K4) → K5 → K6. K1–K4 berühren alle `MonitorModel.swift`, darum nacheinander und nicht parallel. K4 erst nach dem Commit von M-Ü2b.

| Karte | Ziel | Dateien | Prüfung |
|---|---|---|---|
| **K0** Grundlinie | Vorher-Werte Z1–Z8; CPU je `top`-Lauf mit `ps -S`; Bildwechsel je Menüleisten-Item; entscheidet L3-Werte und ob L10 kommt | Zähler in `MenuBarController.swift` (nur `Logger`), Skript unter `scripts/` | Tabelle in `messung-mlw1.md`, Teil „vorher“ |
| **K1** Schalter | `lightweightMode` + `applyLightweight()`, `Tuning.Light`, Gruppe PERFORMANCE mit Note und Hint | `MonitorModel.swift`, `Bands.swift`, `SettingsView.swift` | Unit-Test: an/aus stellt Takte um, Wert bleibt nach Neustart; Snapshot Settings an/aus |
| **K2** GPU-/Power-Verlauf aus | `gpuPercent` optional, Aufzeichnung `nil` im Modus, Lücken in `Trace`, `chartTop`/Mittelwert nur über Gemessenes, Platzhalter GPU/POWER, L2b | `MemorySampler.swift`, `MonitorModel.swift`, `NebulaView.swift` | Test: alte `pressure.json` lädt; Punkte im Modus ohne GPU/Watt; Lücke statt Nulllinie; keine SMC-Zugriffe bei L2b-Bedingung; Snapshots GPU/POWER an/aus, gleiche Höhe beim Reiterwechsel |
| **K3** Takte im Modus | L3, L7 sowie, je nach F3, L4, L5, L6 | `MonitorModel.swift`, `AgentSampler.swift` (`AgentCadence`), `Bands.swift`, `NebulaView.swift` (Unterzeile TEMP) | Tabellen-Tests der Takte (Vorbild `ProcessScanCadenceTests`, `BoardCadenceTests`); Test „Blase veröffentlicht jeden 2. Tick, Menüleiste jeden“ |
| **K4** Chat-Verlauf aus (nur bei F4 = ja) | Kein Verlaufslesen im Modus, Cache leer, Hinweis statt Streifen | `AgentSampler.swift`, `AgentsHistoryView.swift`, `AgentsView.swift`, `MonitorModel.swift` | Test: keine Lesebytes (`historyBytesThisRun == 0`) im Modus; Snapshot Dashboard an/aus |
| **K5** Messung nachher + Gerätetest | Messplan §4 Nachher; unwirksame Maßnahmen zurückbauen; Umschalten am Gerät (Lücke sichtbar, kein Springen) | `messung-mlw1.md` | Vorher/Nachher je Z, Urteil je Maßnahme |
| **K6** Doku | Hilfetext in `ExplanationView.swift`, PROJECT-STATE §4 (Leistungsrahmen mit Modus), `ueberblick.md` | Doku-Dateien, `ExplanationView.swift` | Durchsicht; Snapshot Hilfeseite |

Review: Konzept und Karten vor dem Bau durch zweitblick (wie M-Ü2), Meilenstein-Review nach K5.

---

## 6. Offene Fragen an den Nutzer

**F1 – GPU: nur den Verlauf abschalten oder die Messung ganz?**
Der rechte Menüleisten-Punkt zeigt „das Stärkere aus CPU und GPU“. Ohne GPU-Messung zeigte er nur noch die CPU, und der GPU-Reiter wäre leer. Ersparnis wäre ~0,03 % CPU.
*Empfehlung:* nur den Verlauf abschalten; der Live-Wert bleibt.

**F2 – Power: nur den Verlauf abschalten oder die Messung ganz?**
Watt-Item und Akkufarbe (gelb, wenn der Akku am Netzteil zuzahlt) brauchen die Messung. Ganz aus hieße: Watt-Item weg, POWER-Reiter leer, Akkufarbe nur noch nach Systemmeldung. Ersparnis wäre ~0,09 %.
*Empfehlung:* nur den Verlauf abschalten. Gemessen wird nicht mehr, sobald Watt- und Akku-Item aus sind (L2b).

**F3 – Darf Lightweight drei frühere Feinheits-Vorgaben lockern?**
Gemeint sind: die TEMP-Kurve einmal statt zweimal je Sekunde (−1,8 % bei offenem TEMP), die Gradzahl in der Menüleiste alle 5 s statt jede Sekunde (−0,3 %, nur wenn an) und die offene Blase alle 2 s statt jede Sekunde neu zeichnen (geschätzt −0,3 bis −0,8 %). Die Punkte in der Menüleiste bleiben beim 1-s-Takt.
*Empfehlung:* ja, alle drei, nur im Modus.

**F4 – Soll der Modus auch den 60-min-Verlauf je Chat im AI-Dashboard abschalten?**
Liste, Zählung und Modell/Stufe blieben; Streifen und Prompt-Hover entfielen. Gewinn: weniger Lesen beim Aufklappen und geschätzt 0,5–3 MB weniger Speicher.
*Empfehlung:* ja. Das ist dieselbe Idee wie bei GPU/Power: kein Verlauf über die Zeit.

**F5 – Voreinstellung und Reiter.**
*Empfehlung:* Der Modus ist bei bestehenden und neuen Installationen aus. GPU- und POWER-Reiter bleiben sichtbar, mit Live-Zahlen und einem Hinweis statt Kurve. Ausblenden würde die Reiterleiste und die Pfeile in der Menüleiste verschieben.

## 7. Entscheidungen des Nutzers (2026-11-17)

- **F1/F2:** nur den Verlauf abschalten (L1, L2); L1b entfällt. L2b (Power-Messung ruht, wenn Watt- und Akku-Item aus sind) bleibt wie empfohlen.
- **F3:** ja, alle drei Lockerungen, nur im Modus (L4, L5, L6).
- **F4:** **nein** – der Chat-Verlauf im AI-Dashboard bleibt im Modus vollständig. L8 und Karte K4 entfallen.
- **F5:** wie empfohlen – Modus voreingestellt aus, GPU- und POWER-Reiter bleiben mit Live-Zahlen und Hinweis statt Kurve.
