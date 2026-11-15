# Konzept: Headroom über mehrere Rechner – Sammler, Fernsicht, Lite-Modus

Stand 2026-11-15. Erweitert und ersetzt in der Richtung `docs/CONCEPT-AGENT-LITE.md`:
Dort bleiben gültig §1 (Messung), §3 (Zuordnungsregeln) und die Messung M1 (§10, sobald da).
Die eigenständige Menüleisten-App „Headroom Agents“ entfällt als Ziel – ihre Bausteine wandern
in den **Sammler** (Hintergrunddienst) und in **Headroom** (Oberfläche).

> **Nachtrag 2026-11-15:** `docs/CONCEPT-AI-DASHBOARD.md` geht diesem Dokument vor – dort: AI-Knopf
> und gemeinsame Ansicht beider Rechner (statt Fern-Blase §3), Prozent als Anteil am Rechner,
> kein eigener Lite-Modus (statt §4), neue Reihenfolge der Meilensteine (statt §5).

## 0. Was der Nutzer will (entschlüsselt)

1. Die Agentenlast (Claude Code, Codex, Antigravity, je Projekt und Chat) **auf jedem Rechner**
   messen – heute Mac M4 und MacBook Pro M1 Pro (`mbp`), später der Windows-PC (`pc`, Sitzungen in WSL2).
   Hintergrund: Projekt `Mac-Windows-LLM-Setup` verteilt Sitzungen über Tailscale auf diese Rechner.
2. **Von diesem Mac aus sehen**, wie der andere Rechner läuft: welche Agenten, wie viel CPU/RAM, Watt.
3. **Verlaufsdaten** – ja, aber sparsam.
4. In der Menüleiste von Headroom den anderen Rechner **im selben Stil** wie heute (Punkt, Watt, Last).
5. Headroom bekommt eine **Lightweight-Option**, und Headroom soll grundsätzlich leichter werden.

### Entscheidungen des Nutzers (2026-11-15, zweite Runde) – gehen allem Folgenden vor

- **Ein Tool.** Headroom und „Headroom Agents“ werden eins: **Headroom** läuft auf jedem Rechner,
  misst dort selbst (inkl. Agenten) und zeigt alle Rechner. Kein separater Sammler-Dienst, keine
  zweite App. Die Test-App `HeadroomAgents` aus M1 wird in M-C1 entfernt; `ProcessCore` bleibt.
- **Zeitreise entfällt** (in Lite und Full gleichermaßen verzichtbar). **Verlauf ja.**
- **Keine App-Icons** nötig.
- **Ein Gesamtpunkt statt drei Punkte** (CPU, GPU, RAM) – §3a.
- **Fließende Farben**: Knallgrün nur im Leerlauf, Knallrot nur bei 100 %, dazwischen stufenlos – §3b.
- Je Rechner in der Menüleiste: **Gesamtpunkt, Watt, Temperatur**.

## 1. Antwort auf „Ist 20 MB sehr eingeschränkt?“

Nein. Was RAM kostet, ist nicht das Aussehen, sondern **was im Speicher liegen bleibt**:

- Gemessen an Headroom heute (`vmmap --summary`, 2026-11-15): Footprint 57,8 MB, Spitze **165,6 MB**.
  Davon **~38 MB Heap** (`MALLOC_SMALL`: 10,3 MB resident + 28 MB ausgelagert), 5 MB Bilder
  (266 `CG image`, also App-Icons), knapp 1 MB CoreAnimation. Die Frameworks selbst sind kaum dirty.
- Der Heap wächst durch Spitzen (JSON-Kodierung, `top`-Ausgabe, offene Oberfläche) und schrumpft danach
  nicht, weil der Allokator die Seiten behält. Die 480 KB JSON auf Platte erklären keine 38 MB.
- Verlauf ist billig, wenn er kompakt liegt: 24 h Systemwerte alle 10 s = 8 640 Punkte × 6 Werte ×
  4 Byte = **0,2 MB**. 40 Projekte × 2 Werte alle 30 s über 24 h = **0,9 MB**.
- Diagramme mit Core Graphics in einer offenen Blase: ~360×500 pt @2x = 1,4 MB Puffer, **nur solange offen**.

Folge: Diagramme, Verlauf, zwei Rechner – alles möglich unter ~25 MB, wenn (a) Oberfläche beim Schließen
freigegeben wird, (b) Verlauf als Zahlenreihen statt als Objektlisten liegt, (c) Spitzen vermieden werden.
Eingeschränkt sind nur Dinge, die viel halten: Zeitreise über jedes Programm, Icons aller Programme.

## 2. Architektur

> **Geändert durch Nutzerentscheid „ein Tool“:** Statt `headroom-collector` als eigenem LaunchAgent
> misst **Headroom selbst** und hält den Verlauf. Den Unix-Socket öffnet Headroom. Für die Fernabfrage
> liegt im Bundle ein winziges Hilfsprogramm `Contents/MacOS/headroom-query` (nur Socket → stdout,
> kein AppKit, ohne `ProcessCore`); SSH ruft `ssh <host> "/Applications/Headroom.app/Contents/MacOS/headroom-query" --since <t>`
> auf (fester Pfad, einstellbar je Host). Läuft Headroom auf dem Fernrechner nicht, antwortet
> `headroom-query` mit Exit-Code 3 und der Fernpunkt wird grau. Das Bild unten gilt sinngemäß:
> „headroom-collector“ = Headroom-Prozess. Zielwerte für den Sammler-Teil entfallen; es zählen die
> Lite-/Full-Ziele aus §4.

```
 Mac M4                                   mbp (später pc/WSL)
┌──────────────────────────┐             ┌──────────────────────────┐
│ headroom-collector (LA)  │             │ headroom-collector (LA)  │
│  misst System + Agenten  │             │  misst System + Agenten  │
│  Verlauf als Ringpuffer  │             │  Verlauf als Ringpuffer  │
│  Unix-Socket, nur lokal  │◄─┐       ┌──│  Unix-Socket, nur lokal  │
└──────────────────────────┘  │       │  └──────────────────────────┘
┌──────────────────────────┐  │  SSH  │
│ Headroom (Full oder Lite)│──┘───────┘  ssh mbp headroom-collector query --since T
│  Menüleiste: hier + mbp  │             (bestehender Schlüssel, ControlMaster)
└──────────────────────────┘
```

- **`headroom-collector`**: ein kleines Programm ohne Oberfläche (eigenes Ziel im Paket), als
  LaunchAgent des Nutzers (`~/Library/LaunchAgents/…collector.plist`, `KeepAlive`). Misst alle 10 s
  System (CPU, RAM benutzt, Druckstufe, Swap, Watt per SMC) und alle 10 s die Agenten-Eimer (Regeln
  aus `CONCEPT-AGENT-LITE.md` §3). Hält Verlauf in Ringpuffern, schreibt ihn alle 5 min binär auf Platte.
  Ziel: **≤ 10 MB Footprint, ≤ 0,2 % CPU im Mittel**.
- **Abfrage nur über einen Unix-Socket** (`~/Library/Application Support/Headroom/collector.sock`,
  Rechte 0600). Kein offener Netzwerk-Port. Das Kommando `headroom-collector query [--since <unix>]`
  verbindet sich mit dem Socket und gibt JSON aus.
- **Fernsicht über SSH**: Headroom ruft `ssh <host> headroom-collector query --since <t>` auf, mit
  `ControlMaster=auto`, `ControlPersist=10m`, `ConnectTimeout=3`, `BatchMode=yes`. Host-Einträge
  kommen aus `~/.ssh/config` (gibt es aus dem Setup-Projekt schon: `mbp`, später `pc` Port 2222).
  Begründung: Schlüssel, Tailnet und Firewall sind dort bereits gelöst; ein eigener HTTP-Port wäre
  neue Angriffsfläche ohne Gewinn. Kosten je Abfrage: ein kurzer `ssh`-Prozess über eine stehende
  Verbindung (in M-N1 messen; Ziel < 20 ms CPU je Abfrage).
- **Nur lesend.** Über die Ferne wird nichts beendet, nichts geschrieben. Beenden bleibt lokal.
- **Headroom auf diesem Mac** liest den eigenen Sammler ebenfalls über den Socket (eine Wahrheit für
  Agentendaten); seine bestehenden Sampler für die Vollansicht bleiben unverändert.
- Später kann der Lastwächter aus `Mac-Windows-LLM-Setup` dieselbe Abfrage statt `vm_stat` per SSH
  nutzen. Nicht Teil dieses Konzepts; das andere Projekt wird hier nicht angefasst.

### Datenformat (JSON, Version 1)

```json
{ "v": 1, "host": "mbp", "os": "macos", "at": 1794776540,
  "system": { "cpuPct": 312.5, "cores": 10, "ramUsed": 11811160064, "ramTotal": 17179869184,
              "pressure": 1, "swapUsed": 2147483648, "watts": 18.4 },
  "agents": [ { "tool": "claude", "project": "Shooter", "chat": "Physics tuning",
                "status": "busy", "ram": 1080000000, "cpuPct": 25.1, "procs": 11 } ],
  "apps":   [ { "name": "Claude", "ram": 1150000000, "cpuPct": 60.2 } ],
  "history": { "step": 10, "from": 1794770000,
               "cpuPct": [..], "ramUsed": [..], "watts": [..], "agentsRam": [..], "agentsCpu": [..] },
  "projectHistory": { "step": 30, "from": 1794770000, "Shooter": { "ram": [..], "cpu": [..] } } }
```
Fehlende Werte als `null` (z. B. Watt unter WSL). `--since` liefert nur neuere Verlaufspunkte.
Felder werden nur ergänzt, nie umbenannt (`v` steigt nur bei Bruch). Pfade, Prozessnamen und
Chat-Titel stehen drin – bleibt im eigenen Tailnet und nur über SSH.

### Verlauf im Sammler

| Reihe | Schritt | Dauer | Größe |
|---|---|---|---|
| System (CPU, RAM, Druck, Swap, Watt, Agenten-RAM, Agenten-CPU) | 10 s | 24 h | 7 × 8 640 × 4 B ≈ 0,24 MB |
| je Projekt (RAM, CPU) | 30 s | 24 h | ≤ 40 × 2 × 2 880 × 4 B ≈ 0,9 MB |

Float32-Ringpuffer (`ContiguousArray<Float>`), Projekte ohne Aktivität seit 24 h fallen heraus.
Datei `history.bin` (Kopf + Reihen), atomar geschrieben. Je Chat **kein** Verlauf (zu kurzlebig) –
nur der aktuelle Wert.

## 3. Menüleiste: anderer Rechner im Headroom-Stil

- Je eingetragenem Fernrechner ein **eigenes Statusitem** (abschaltbar in Settings → Remote), gezeichnet
  mit denselben Bausteinen wie heute (`MenuBarImages.swift`): Druck-Punkt in Ampelfarbe + Wert.
  Der Wert folgt derselben Wahl wie beim lokalen Item (Watt / CPU / RAM). Davor ein kurzes Kürzel
  (≤ 3 Zeichen, aus dem Host-Namen, einstellbar), z. B. `mbp ● 18 W`.
- Nicht erreichbar: grauer Punkt, Wert `—`, kein Flackern: erst nach **2 verpassten Abfragen in Folge**
  grau (gleiche Haltung wie „ein verpasster Sensorwert ist ein Schluckauf“).
- Takt der Fernabfrage: 15 s, Toleranz 5 s; bei offener Blase des Fernrechners 3 s.
- Klick auf das Item: Blase für diesen Rechner (Kopf: Rechner, Druck, Watt; Diagramm 1 h / 6 h / 24 h
  aus `history`; Liste Werkzeug → Projekt → Chat wie in `CONCEPT-AGENT-LITE.md` §4). Gleiche Blasen-
  Klasse und Maße wie die lokale (`TransientPanel`), kein neues Fensterverhalten.
- Lokal kommt in die bestehende Headroom-Blase ein Abschnitt **„AI agents“** (eingeklappt eine Zeile:
  Summe RAM/CPU; aufgeklappt die Hierarchie).

> **Nutzerentscheid 3 (2026-11-15, mit Screenshot der heutigen Leiste: drei Punkte + Watt 35W/33W +
> Temperatur 94°/84°) – geht §3a–§3c vor:**
> - **Zwei Punkte je Rechner:** links **Rechenleistung** (`compute = max(cpuLoad, gpuLoad)`),
>   rechts **RAM** (`ramLoad`). Formeln wie in §3a, nur ohne Zusammenlegen von RAM. Der Ein-Punkt-
>   Modus aus §3a entfällt; die Einstellung „Combined/Separate“ wird zu „Two dots (compute, memory)“
>   (Default) / „Three dots (CPU, GPU, memory)“ (heutiges Verhalten, neue Farben).
> - **Watt** wie heute: `WattsImage` zweizeilig, oben Netzteil (`dcIn`), unten System (`systemTotal`).
> - **Temperatur standardmäßig aus**, in Settings einschaltbar (je Rechner gemeinsam, ein Schalter).
>   Bestehende Nutzer: Der gespeicherte Wert wird bei der Migration einmalig auf „aus“ gesetzt.
> - **Zwei gleich gebaute Gruppen nebeneinander:** links dieser Mac, rechts der Fernrechner, je
>   `● ● 35W/33W`. **Kein Kürzel** (§3c entfällt in diesem Punkt). Unterscheidung: feste Reihenfolge
>   (lokal immer links), Abstand zwischen den Gruppen 8 pt (innerhalb einer Gruppe wie heute), Tooltip
>   jeder Gruppe nennt den Rechner („This Mac“ / Host-Name aus `~/.ssh/config`) und die Einzelwerte.
>   Optional in Settings → Remote: „Show machine label“ (Default aus), dann Kürzel davor wie §3c.
> - Jede Gruppe ist **ein** `NSStatusItem` (Punkte + Watt [+ Temperatur] in einem Bild): sonst kann
>   macOS die Teile zweier Rechner auseinanderreißen oder einzeln ausblenden. Klickzonen innerhalb
>   des Items wie heute (`MenuBarController`): Punkte → Blase dieses Rechners, Watt → Leistungsansicht.
> - JSON-`system` ergänzen: `dcInWatts` (Netzteil), `gpuPct`, `tempCpuC`, `tempGpuC`.
> - Bildspeicher: Watt-Bilder nicht cachen (Regel aus `MenuBarImages.swift` – 34-MB-Lehre),
>   Punktbilder je Farbstufen-Paar cachen (32 × 32 = max. 1 024, real wenige; Obergrenze 64 Einträge, LRU).

### 3a. Ein Gesamtpunkt („Load“)

Heute zeigt `StatusDot.image(for: [PressureLevel])` (`MenuBarImages.swift:93`, aufgerufen in
`MenuBarController.swift:329`) bis zu drei Punkte mit je eigener Ampelstufe. Beobachtung des Nutzers:
CPU 50 % grün, GPU 100 % rot, 42 W – der Rechner ist voll, das Bild sagt „halb“.

Neu ein Punkt mit einem Wert `load` in 0…1 = **Engpass**:

```
cpuLoad = cpuPercent / (100 × Kerne)            // Summe aller Kerne, 1 = alle voll
gpuLoad = gpuPercent / 100
ramLoad = max(memoryUsed / memoryTotal × 0.8,    // 100 % belegt allein = 0,8 (gelb-orange)
              Druck normal 0 · warn 0,75 · critical 1,0)
load    = max(cpuLoad, gpuLoad, ramLoad)
```
- Engpass statt Mittelwert, weil der Rechner sich so anfühlt, wie seine knappste Ressource:
  GPU 100 % → Punkt rot, egal wie die CPU steht. Genau der Fall des Nutzers.
- RAM wird nicht über die Belegung allein rot (macOS füllt RAM absichtlich), sondern erst über den
  Speicherdruck – gleiche Haltung wie bisher.
- Fehlt ein Wert (GPU unlesbar, Fernrechner ohne GPU-Wert): er fällt aus dem `max` heraus.
- Glättung: der bestehende 2-Tick-Mittelwert (`Tuning.smoothingTicks`) je Einzelwert, dann `max`.
- **Tooltip** des Punkts: `CPU 50 % · GPU 100 % · Memory 62 % (normal)`. In der Blase bleiben die
  drei Einzelwerte sichtbar.
- Einstellung **Settings → Menu bar → Status dot: „Combined“ (Default) / „Separate“** – „Separate“ ist
  das heutige Verhalten (dann mit den neuen Farben aus §3b). Bestehende Auswahl, welche Metriken als
  Punkt erscheinen, gilt nur für „Separate“.

### 3b. Fließende Farben

Statt drei Stufen mit Hysterese (`Tuning.bandYellow 60`, `bandRed 85`) ein stufenloser Verlauf:

| `load` | Farbe |
|---|---|
| 0,00 | heutiges Grün (`PressureLevel.normal.nsColor`) – „Knallgrün“ = Leerlauf |
| 0,60 | heutiges Gelb (`.warning`) |
| 1,00 | heutiges Rot (`.critical`) – „Knallrot“ nur hier |

- Interpolation zwischen den drei Ankern in **OKLab** (nicht RGB: RGB-Mischung von Grün und Rot wird
  bräunlich-trüb). Hilfsfunktion `LoadColor.color(for load: Double) -> NSColor` in `Bands.swift`,
  rein und testbar.
- **32 Stufen** (`load` auf 1/31 gerundet): Bild-Cache bleibt klein (32 Bilder × ~2 KB), Neuzeichnen
  nur bei Stufenwechsel. Gegen Flackern 1 Stufe Hysterese: gewechselt wird erst, wenn der neue Wert
  mehr als 1,5 Stufen vom gezeigten entfernt ist oder 3 Ticks in Folge auf der neuen Stufe liegt.
- Grau (nicht erreichbar / kein Wert) bleibt wie heute.
- Gleiche Farbfunktion für: Gesamtpunkt, Einzelpunkte („Separate“), Fernpunkte, die Druckkurve im
  Diagramm. Ampelstufen (`Band.level`) bleiben intern erhalten für Benachrichtigungen (`Notifier`),
  die weiter an Schwellen gebunden sind.

### 3c. Menüleiste je Rechner

Je Rechner eine Gruppe aus bis zu drei Teilen, Reihenfolge fest: `[Kürzel] ● [Watt/Temperatur zweizeilig]`.
- Lokaler Rechner: ohne Kürzel (wie heute). Fernrechner: Kürzel (≤ 3 Zeichen) in derselben Schrift
  wie die zweizeiligen Zahlen.
- Watt und Temperatur nutzen die bestehende zweizeilige Bauform (`TwoLineImage`): oben Watt, unten
  Temperatur – je Rechner einzeln abschaltbar.
- Fernwerte kommen aus dem `system`-Block der Abfrage (`watts`, neu `tempC` = heißester Kern wie
  lokal `TCMz`, `gpuPct`). Felder dafür im JSON (§2) ergänzen.

## 4. Headroom Lite (Option in Headroom)

Einstellung **Settings → General → „Lightweight mode“** (Neustart des Modells, nicht der App).
Lite bedeutet:

| Bereich | Full (heute) | Lite |
|---|---|---|
| Menüleiste | wie heute | **wie heute** (gleiche Items, gleicher Stil, inkl. Fernrechner) |
| Feine Zeitebene (`timeline.json`, Zeitreise) | an | **aus**, Datei wird nicht geladen |
| Leak-Radar (`history.json`) | an | aus |
| Systemverlauf (`pressure.json`) | Chart-Auflösung | Ringpuffer 10 s / 24 h (wie Sammler) |
| Programmliste | Hintergrund alle 5 min mit `top` | **nur bei offener Blase**, ohne `top` (nur eigene Prozesse) |
| App-Icons | geladen und gehalten | keine Icons, nur Namen |
| Blase | Inhalt bleibt nach Schließen erhalten (prüfen) | **beim Schließen Hosting-View und Daten freigeben** |
| GPU-/Frequenz-/Thermo-Sampler | nach Einstellung | nur, wenn das Menüleisten-Item sie zeigt |

Ziel Lite: **≤ 25 MB Footprint nach 1 h, Spitze ≤ 60 MB** – endgültig festgelegt erst nach der
Messung in M-L1 (AppKit-vs.-SwiftUI-Wert aus M1 einbeziehen).

### Leichter für beide Modi (zuerst messen, dann ändern)

M-L1 misst mit `vmmap --summary`, `heap <pid> -s` und Allocations-Zählung, **was** die 38 MB Heap und
die 166 MB Spitze verursacht. Kandidaten, nach Verdacht geordnet:
1. Kodierung von `timeline.json`/`history.json` als Ganzes (Spitze) → in Teilen schreiben oder binär.
2. Zeitebene als Liste von Structs mit Strings je Schnappschuss → Gruppennamen einmal als Tabelle,
   Werte als Zahlenreihen.
3. Ausgabe von `top` als ein großer String → zeilenweise lesen.
4. App-Icons in voller Größe (266 Bilder, 5 MB) → auf 16/32 pt verkleinert zwischenspeichern, Obergrenze 40.
5. Nach großen Läufen `malloc_zone_pressure_relief(nil, 0)` aufrufen, damit Seiten zurückgehen.
Jede Änderung nur mit Vorher/Nachher-Zahl im Bericht; keine, die eine Regel aus
`docs/PROJECT-STATE.md` §3 bricht.

## 5. Meilensteine

| | Inhalt | Risiko |
|---|---|---|
> **Stand nach Nutzerentscheid:** Zeitreise und feine Zeitebene (`Timeline.swift`, `timeline.json`)
> werden in **beiden** Modi entfernt, nicht nur in Lite. App-Icons nur noch in Full, verkleinert.
> M-C1 heißt jetzt: Headroom misst Agenten selbst, öffnet den Socket, bringt `headroom-query` mit.
> Neu und zuerst: **M-F1 Zwei Punkte (Rechenleistung, RAM) + Farbverlauf + Temperatur-Default aus** (Nutzerentscheid 3, §3a-Formeln, §3b) – unabhängig, ohne Risiko, sofort sichtbar.
> Fertig wenn: Tests für `LoadColor` (0 → Grün exakt, 0,6 → Gelb exakt, 1 → Rot exakt, monoton in
> OKLab-Helligkeit/Farbton, 32 Stufen) und für `load` (Engpass, fehlender Wert, Druckstufen) grün;
> SnapshotTests rendern Punkt bei 0/0,3/0,6/0,8/1,0; im Lauf flackert der Punkt bei konstanter Last nicht.

| **M1** (fertig) | `ProcessCore`, Messbeweis: AppKit 11,4 MB, SwiftUI 12,6 MB, Test-App 14 MB | – |
| **M-F1** | Zwei Punkte, fließende Farben, Tooltip, Einstellung Two/Three dots, Temperatur aus (lokal; Fern-Gruppe kommt in M-N1) | – |
| **M-T1** | Zeitreise und feine Zeitebene entfernen (Code, Datei, Einstellungen, Snapshot-Tests) | gering: `timeline.json` wird nicht mehr gelesen/geschrieben, **aber nicht gelöscht** (Löschen nur nach ausdrücklichem Ja) |
| **M-C1** | `headroom-collector`: Messung System + Agenten (Regeln §3 alt), Ringpuffer, `history.bin`, Socket, `query`, LaunchAgent-Installation aus Headroom heraus. Die `HeadroomAgents`-Menü-App aus M1 wird zum Testwerkzeug zurückgebaut oder entfernt. | **Sicherheit** (Socket) |
| **M-N1** | Fernabfrage per SSH in Headroom, Fernrechner-Statusitem, Fern-Blase, Settings → Remote (Hosts aus `~/.ssh/config` wählen) | **Sicherheit** (SSH-Aufruf, Eingaben aus der Ferne) |
| **M-L1** | Messung Heap/Spitze in Headroom, Ursachen belegen | – |
| **M-L2** | Lite-Modus + die belegten Verbesserungen für beide Modi | – |
| **M-W1** (später) | Sammler für Linux/WSL auf dem PC (gleiches JSON, `/proc`), Watt `null` | Sicherheit |

Reihenfolge: M1 ✓ → M-F1 → M-T1 → M-L1 (Messung, nach M-T1, damit sie den neuen Stand misst) →
M-C1 → M-N1 → M-L2 → später M-W1.

**Für M-C1, M-N1, M-W1 gilt das Risiko-Muster:** Kartenplan auf Opus hoch, erste Karte schreibt Tests
(rot), `zweitblick` je Karte, Nutzer prüft am Ende selbst. Pflicht-Tests darin:
- Socket: Datei-Rechte 0600, ein anderer Nutzer kann nicht verbinden; übergroße/kaputte Anfrage
  (> 4 KB, kein JSON, `--since` negativ oder in der Zukunft) → Fehlerantwort, Dienst läuft weiter.
- Fernantwort: übergroß (> 2 MB), kaputtes JSON, falsche `v`, unendliche/negative Zahlen, Strings mit
  Steuerzeichen oder 10 000 Zeichen → verworfen bzw. gekürzt, nie Absturz, nie Anzeige von Rohtext.
- SSH-Aufruf: Host nur aus der Liste in `~/.ssh/config`, als festes Argument an `Process` (keine Shell,
  keine Zeichenkettenmontage); Hostname mit `;`, Leerzeichen oder `-o…` wird abgewiesen.
- Zeit: Fernuhr weicht ab (± 1 h) → Verlauf wird nach Empfangszeit ausgerichtet, nichts in der Zukunft.
- Nicht erreichbar / hängt: Abfrage bricht nach 5 s ab, kein Zombie-`ssh`, kein Stau von Abfragen.

## 6. Offene Punkte mit Default

| Punkt | Default |
|---|---|
| Watt am Windows-PC | `null`, Anzeige `—` (WSL sieht keine Leistungswerte) |
| Sammler auf `mbp` installieren | Headroom-DMG enthält ihn; Installation per `scp` + `launchctl` aus Settings → Remote, mit Bestätigung |
| Darf `mbp` auch den Mac sehen? | ja, gleicher Weg in Gegenrichtung, wenn dort Headroom läuft |
| Verlauf je Chat | nein, nur je Projekt |
| Fernaktionen (Beenden) | nein, nie in diesem Konzept |
