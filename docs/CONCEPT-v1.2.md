# Konzept v1.2 — Headroom ersetzt Stats

Detailkonzept für die Umsetzung. Zielgruppe: die implementierende Session (Opus),
die dieses Dokument plus `PROJECT-STATE.md` und `ARCHITECTURE.md` liest und ohne
Rückfragen bauen kann. Stand: 2026-08-16, aufsetzend auf Commit `34bce6e`.

**Vom Owner entschieden:**

- Ein Menüleisten-Item mit drei Punkten (RAM · CPU · GPU), Klickzonen öffnen die
  jeweilige Ansicht. Der Metrik-Schalter **im Fenster bleibt erhalten**.
- Der Pfeil des Fensters wandert zwischen den drei Punkten (links/mitte/rechts) je
  nach aktiver Ansicht — **das Fenster selbst bewegt sich dabei nicht**.
- Punktfarben bei CPU und GPU stehen für die **aktuelle Auslastung**, nicht für
  Warnungen. Geglättet über ein kleines Mittel (Zwei-Tick-Mittel, siehe 3.2).
- **Alle Werte werden jede Sekunde gemessen** — CPU, GPU, SMC, und die
  sichtbaren Batteriewerte. Frische geht vor minimalen Wakeups; das ist eine
  bewusste Umkehr der bisherigen 4-s-Entscheidung (siehe 3.2) und der
  Mehrverbrauch wird gemessen und dokumentiert (5.3).
- Watt-Item: **oben, was das Netzteil liefert (DC In), unten, was das System
  verbraucht (System Total)**. Im Akkubetrieb also z. B. „0W / 15W".
- Lightweight bleibt hartes Kriterium: minimaler RAM, minimale Systemlast,
  bestehendes Budget (~0,2 % CPU geschlossen, ~22 MB) als Referenz; die
  bewusste Ausnahme ist der 1-s-Takt (5.3 beziffert den Preis).

## 0. Arbeitsauftrag an die implementierende Session

**Lesereihenfolge:** dieses Dokument vollständig → `PROJECT-STATE.md`
(Entscheidungen, die nicht still zurückgedreht werden dürfen — mit der einen in
3.2 dokumentierten Ausnahme) → `ARCHITECTURE.md` → dann erst Code.

**Geltende Arbeitsvereinbarungen** (aus PROJECT-STATE, hier verbindlich):

- **Measure, don't assume.** Jede Zahl, die dieses Konzept als „zu messen"
  markiert (Kern-Reihenfolge 4.2, SMC-Schlüssel 5.1, Batterie-Einheiten 5.2,
  Verbrauch 5.3), wird auf dieser Maschine gemessen, bevor sie in Code oder UI
  landet; Messdatum in den Kommentar.
- **UI-Sprache Englisch, Kommentare Deutsch** (das Warum, nicht das Was).
- **Kein Fenster-Springen, kein Größenzittern.** Jede sichtbare Bewegung, die
  nicht in der Verhaltensmatrix (2.4) steht, ist ein Bug. Der Owner prüft
  visuell und meldet präzise — seine Meldungen wörtlich nehmen.
- **Farbdisziplin:** Zustand = Ampel, Menge = Neutralweiß, Warnung = ein
  Amber. Die Punktfarben (3.1) sind die dokumentierte Ausnahme in der
  Menüleiste; im Fenster gilt die Regel uneingeschränkt.
- **Ehrlichkeit:** Nicht messbare Werte werden nicht angezeigt (Zeile entfällt),
  nie geschätzt.
- Swift 5.9 (keine trailing commas in Argumentlisten — CI baut mit 5.9, lokal
  ist oft neuer), macOS 14+, keine Abhängigkeiten, kein Netzwerkcode, kein
  `TimelineView`, Build über `./build.sh`.

**Definition of Done je Schritt:** Prüfkriterien des Schritts (Abschnitt 8)
erfüllt, `./build.sh` grün, keine Regression der Invarianten in 3.2 und 6.
Nach dem letzten Schritt: Messwerte in README/PROJECT-STATE aktualisiert,
CHANGELOG-Eintrag.

---

## 1. Die eine harte technische Entscheidung: `NSPopover` muss ersetzt werden

Der wandernde Pfeil bei stehendem Fenster ist mit `NSPopover` **nicht machbar**:
der Systempfeil zeigt immer auf die Mitte des `positioningRect`, und ein anderes
Rechteck verschiebt das gesamte Popover. Den Systempfeil zu verstecken oder zu
übermalen hieße, in private Frame-Views einzugreifen — fragil über
macOS-Versionen, genau die Sorte Hack, die das Projekt meidet.

Die Lösung liegt bereits im Projekt: `FloatingWindow` beweist, dass ein randloses
`KeyablePanel` mit selbst gezeichnetem Rahmen alles kann, was gebraucht wird
(Schatten, Key-Handling, runde Ecken, Größenkorrektur bei Inhaltsänderung). Das
transiente Popup wird auf dieselbe Bauform umgestellt: ein **`TransientPanel`**
(neue Datei), das seine Sprechblase — runde Ecken **plus Pfeildreieck** — selbst
zeichnet. Der Pfeil ist dann SwiftUI-Inhalt und kann animiert gleiten.

Bonus, im Geist von „prefer removing over adding": der `tintPopoverChrome`-Hack
in `HeadroomApp.swift` (Übermalen des grauen Systempfeils) **entfällt ersatzlos**
— wir zeichnen den Pfeil von vornherein im Grundton.

### 1.1 TransientPanel — Verhalten

Neue Datei `TransientPanel.swift`, Singleton wie `FloatingWindow`. Eigenschaften
des Panels (Vorbild `FloatingWindow.open`, dort ist jede Zeile bereits erprobt):

- `KeyablePanel` (die private Klasse aus `FloatingWindow.swift` wird
  dateiübergreifend nutzbar gemacht — eine Klasse, nicht zwei Kopien),
  `styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView]`.
- `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = true` — den
  Schatten rechnet AppKit aus der gezeichneten Form, inklusive Pfeil.
- `level = .statusBar`, `collectionBehavior = [.transient, .ignoresCycle,
  .fullScreenAuxiliary]` — erscheint auch über Vollbild-Programmen auf dem
  aktiven Space (anders als das angeheftete Fenster, das alle Spaces begleitet).
- `NSHostingController` mit `sizingOptions = [.preferredContentSize]` —
  Pflicht, siehe PROJECT-STATE.
- `appearance = NSAppearance(named: .darkAqua)` wie beim bisherigen Popover.
- **Nicht** `isMovableByWindowBackground` — das transiente Fenster wird nicht
  verschoben, das ist Aufgabe des angehefteten.

**Schließverhalten** (ersetzt `NSPopover.behavior = .transient`):

1. Globaler Event-Monitor auf `leftMouseDown`/`rightMouseDown` → schließen.
   (Globale Monitore sehen nur fremde Prozesse; Klicks auf unsere eigenen
   Status-Items laufen über deren Action und sind in der Verhaltensmatrix
   geregelt.)
2. `windowDidResignKey` → schließen (Klick in ein anderes Fenster unserer App
   oder Programmwechsel per Cmd-Tab).
3. `Esc` (lokaler `keyDown`-Monitor, keyCode 53) → schließen.
4. `NSWorkspace.activeSpaceDidChangeNotification` → schließen.
5. Monitore werden beim Schließen **immer** entfernt (deinit-sicher, sonst
   Leck — ausgerechnet in dieser App wäre das peinlich).

**Größenänderungen des Inhalts** (Abschnitte auf-/zuklappen, Liste ziehen):
identisch zu `FloatingWindow.windowDidResize` — Oberkante festhalten, nach unten
wachsen. Der Anker ist die obere **linke** Ecke, gesetzt beim Öffnen, danach
unverändert. Dieselbe `layoutSubtreeIfNeeded`-Sequenz nach dem ersten Anzeigen
wie in `FloatingWindow.open` (SwiftUI vermisst erst im Fenster endgültig).

### 1.2 Sprechblase und Pfeil — Geometrie

Aufbau des SwiftUI-Inhalts (neue View `BubbleRoot`, analog `FloatingRoot`):

```
┌ Pfeilstreifen, Höhe 8 pt, transparent bis auf das Dreieck ┐
│               ▲  ← Dreieck, 14 × 8 pt                     │
├───────────────┴───────────────────────────────────────────┤
│  RoundedRectangle(cornerRadius: 14, style: .continuous)   │
│  Füllung: Grundton RGB(0.043, 0.043, 0.067)               │
│  Rand: Color.white.opacity(0.10), 1 pt                    │
│  Inhalt: PopoverView(model:) — unverändert                │
└───────────────────────────────────────────────────────────┘
```

- Blase und Dreieck sind **ein einziger `Path`** (Rechteckpfad mit eingefügter
  Pfeilspitze an x-Position), damit der 1-pt-Rand durchgehend um beide läuft und
  an der Nahtstelle keine Linie quert. Füllung und Rand exakt wie `FloatingRoot`
  — transient und angeheftet sehen damit identisch aus.
- Die Pfeilspitze endet 2 pt unter der Menüleiste (Fenster-Oberkante =
  `buttonFrame.minY − 2`).
- **Pfeil-x** ist eine `@Published`-Größe des TransientPanel-Controllers, in
  Fensterkoordinaten. Berechnung: Bildschirm-x der Ankermitte (siehe 3.4) minus
  `window.frame.minX`, geklemmt auf
  `[cornerRadius + 7, width − cornerRadius − 7]`.
- Wechsel animiert mit `.easeOut(duration: 0.16)` — exakt die Kurve, die der
  `MetricSwitcher` in `NebulaView.swift` bereits benutzt. Eine einmalige
  Übergangsanimation, kein `TimelineView`, kein Dauerlauf.

### 1.3 Fensterposition — fest

- Beim Öffnen: `x = Ankermitte des geklickten Ziels − Inhaltsbreite / 2`,
  geklemmt auf `screen.visibleFrame` mit 8 pt Rand (rechter Bildschirmrand!).
  Der Bildschirm ist der des Status-Item-Fensters (Mehrmonitor-Fall).
- Danach wird die x-Position **nie mehr angefasst**, egal wie oft die Metrik
  wechselt. Nur der Pfeil bewegt sich. Das ist die zentrale Zusicherung dieses
  Konzepts — jedes Springen des Fensters ist ein Bug (der Owner hat Springen
  bisher jedes Mal sofort gesehen und gemeldet).

### 1.4 Übergabe an das angeheftete Fenster

`AppDelegate.popoverContentFrame` wird ersetzt durch
`TransientPanel.contentFrame`: das Bildschirmrechteck **der Blase ohne
Pfeilstreifen**. `FloatingWindow.open` übernimmt wie bisher die obere linke Ecke
dieses Rechtecks — der Inhalt bleibt beim Anheften pixelstabil stehen, der
Pfeilstreifen verschwindet einfach. (Vorher war es das Popup-Inhaltsrechteck,
die Logik in `FloatingWindow` ändert sich nicht.)

---

## 2. Menüleiste: zwei Items

```
[ ● ● ● ]  [ 0W ]
  R C G      15W
```

### 2.1 Punkte-Item (RAM · CPU · GPU)

Ein `NSStatusItem`, `length = 39`. Bild 39 × 16 pt, drei Zellen à 13 pt, in
jeder ein Punkt ⌀ 9 pt (heutige Größe), zentriert. Reihenfolge **RAM, CPU, GPU**
— dieselbe wie `Metric.allCases` und damit wie der Schalter im Fenster; Pfeil,
Punkte und Schalter sind so immer gleich sortiert.

- **Klickzone** = Drittel des Buttons: `button.convert(event.locationInWindow,
  from: nil).x / 13`, geklemmt auf 0…2. Kein Event greifbar (Accessibility-
  Aufruf): zuletzt aktive Metrik.
- `sendAction(on: [.leftMouseUp, .rightMouseUp])`; Rechtsklick (oder
  Ctrl-Klick) öffnet ein `NSMenu`: „Settings…", Trennstrich, „Quit Headroom"
  (ruft `model.quit()` — sichert die Verläufe). Das Menü ist die Rückfallebene,
  falls das Fenster einmal nicht erreichbar ist.
- Bild-Cache wie heute in `StatusDot`, Schlüssel = Farbtripel (3³ = 27 mögliche
  Bilder, lazy). `isTemplate = false`.
- Barrierefreiheit: `accessibilityLabel` etwa
  „Headroom — RAM normal, CPU 32 %, GPU 5 %".

### 2.2 Watt-Item

Zweites `NSStatusItem` rechts daneben (Erstellung **nach** dem Punkte-Item,
damit es links davon einsortiert wird — macOS fügt neue Items links an; die
endgültige Reihenfolge darf der Benutzer ohnehin per Cmd-Drag ändern).

- Bild statt Text: zwei Zeilen, 9-pt-System-Font mit `monospacedDigit`,
  rechtsbündig, Farbe neutralweiß mit abgestufter Opazität — **oben DC In**
  (was das Netzteil liefert) in 0.95, **unten System Total** (was das System
  verbraucht) in 0.65. Ohne Netzteil steht oben „0W" — gewollt, kein
  Sonderfall-Ausblenden.
- Ganzzahlig gerundet („12W"). Itembreite fest auf die Breite von „000W" — kein
  Breitenzappeln beim Wechsel 9W ↔ 10W. (Netzteile bis 140 W ⇒ 3 Ziffern.)
- Neu gezeichnet nur, wenn sich eines der zwei angezeigten W ändert; die
  Ganzzahl wechselt erst, wenn der Messwert mehr als `Tuning.wattsDeadband`
  (0,75 W) vom angezeigten abweicht — kein 9W↔10W-Pendeln am Rundungsrand.
  Das Pendant zur Regel „der Punkt beobachtet nur das Level".
- Klick: öffnet/wechselt zur Energie-Ansicht (Verhaltensmatrix unten).
  Rechtsklick: dasselbe Menü wie beim Punkte-Item.
- Auf Macs ohne Batterie **und** ohne DC-In-Schlüssel: einzeilig nur System
  Total.

### 2.3 Settings-Erweiterung

Neuer Abschnitt „Menu bar" in `SettingsView`: vier Schalter — RAM dot, CPU dot,
GPU dot, Power readout. Abgeschaltete Punkte verschwinden aus dem Bild, das
Item wird schmaler (Länge = 13 × Anzahl aktiver Punkte); sind alle drei aus,
verschwindet das Punkte-Item ganz. **Invariante: der letzte aktive Schalter ist
deaktiviert (ausgegraut)** — eine reine Menüleisten-App ohne Menüleisten-Item
wäre unerreichbar. Klickzonen-Mapping folgt den aktiven Punkten.

### 2.4 Verhaltensmatrix (vollständig)

| Klick auf | Fenster zu | Transient offen, Metrik M | Angeheftet offen |
|---|---|---|---|
| Punkt *m* | öffnen mit *m*, Pfeil auf *m* | *m* = M → schließen; sonst `model.metric = m`, Pfeil gleitet, Fenster steht | *m* = M → schließen (heutiges Verhalten); sonst `model.metric = m`, Fenster steht |
| Watt-Item | öffnen mit `.energy` | M = `.energy` → schließen; sonst wechseln, Pfeil gleitet zum Watt-Item | analog Punkt |
| Schalter im Fenster | — | Metrik wechselt, Pfeil gleitet | Metrik wechselt (kein Pfeil vorhanden) |
| Rechtsklick auf ein Item | Menü | Menü (Fenster bleibt) | Menü (Fenster bleibt) |
| außerhalb | — | schließen | bleibt (Zweck des Anheftens) |

Der Pfeil folgt **immer** `model.metric`, egal wie gewechselt wurde — ein
Beobachter im TransientPanel auf `model.$metric`, nicht zwei getrennte Pfade.

### 2.5 Ankerpositionen des Pfeils

`MenuBarController` (siehe 7) liefert `anchorScreenX(for metric: Metric) ->
CGFloat?`:

- `.ram/.cpu/.gpu` → Mitte der jeweiligen Zelle des Punkte-Items, aus
  `button.window!.convertToScreen(...)` **bei jedem Aufruf frisch** — Items
  verschieben sich, wenn andere Programme Items an- oder abmelden.
- `.energy` → Mitte des Watt-Items.
- Ziel ausgeblendet (Settings) oder Item entfernt → `nil`; der Pfeil bleibt
  dann, wo er ist. Liegt der Anker außerhalb der Fensterbreite (Benutzer hat
  die Items per Cmd-Drag getrennt), klemmt die Formel aus 1.2 den Pfeil an den
  nächstliegenden Rand — Fenster bewegt sich nie.

---

## 3. Punktfarben: Auslastungsbänder statt Warnstufen

### 3.1 Semantik

| Punkt | Farbe misst | Quelle |
|---|---|---|
| RAM | Speicherdruck (unverändert) | `kern.memorystatus_vm_pressure_level` — die Ampel der Aktivitätsanzeige |
| CPU | aktuelle Gesamtauslastung | 1-s-Tick (`tickPressure`), Zwei-Tick-Mittel, Band siehe unten |
| GPU | aktuelle Auslastung | 1-s-Tick, Zwei-Tick-Mittel |

**Bänder für CPU und GPU:** Grün < 60 %, Gelb 60–85 %, Rot ≥ 85 %.
**Hysterese:** aufwärts bei Erreichen der Schwelle, abwärts erst 5 Punkte
darunter (55/80). Verhindert Flackern an der Grenze, ohne Verzögerung beim
echten Lastwechsel. Schwellen als Konstanten an einer Stelle, damit der Owner
sie nach dem ersten Anschauen justieren kann.

**Bewusste Folge, vom Owner so entschieden:** Der Wärmezustand verschwindet aus
der Menüleiste (heute fließt er als `max(level, thermal)` in den einen Punkt
ein). Er bleibt im Fenster voll sichtbar — Thermal-Bänder hinter den
CPU/GPU-Kurven, unverändert. Die Punkte sagen „wie ausgelastet", das Fenster
sagt „wie geht es dem System dabei".

### 3.2 Takt: eine Sekunde, ein Tick — Owner-Entscheidung

**`pressureInterval` wird 1,0 s** (bisher 4 s), mit `timer.tolerance = 0.2` —
die Toleranz erlaubt macOS, den Wakeup mit anderen zu bündeln, das nimmt dem
höheren Takt einen Teil der Energiekosten. Es bleibt **ein** Timer für alles;
kein zweiter Takt, keine Staffelung: der Owner hat entschieden, dass **alle
Werte jede Sekunde gemessen werden** — Frische vor minimalen Wakeups.

Was jeder Tick tut (Reihenfolge fix, alles auf dem MainActor wie heute):
Memory-Sample → CPU-Delta → GPU-Registry → Thermal → SMC-Reads → abgeleitete
Größen (Bänder, Watt-Ganzzahlen) → `MenuBarState` nur bei Änderung zuweisen.
Batterie-Registry zusätzlich je Tick, aber **nur solange die Energie-Ansicht
sichtbar ist** (geschlossen liefern die Push-Notifications alles, was die
Menüleiste braucht — dort erscheinen keine Batteriewerte).

**Wichtig für spätere Sessions:** Der Kommentar an `pressureInterval` in
`MonitorModel.swift` begründet heute den 4-s-Takt mit halbierten Wakeups
(PROJECT-STATE führt das unter den bewussten Entscheidungen). Diese Entscheidung
ist hiermit **vom Owner ausdrücklich umgekehrt** — der Kommentar wird
umgeschrieben (Frische als Priorität, Toleranz als Ausgleich) und
PROJECT-STATE bei der Umsetzung entsprechend angepasst. Den Takt „zur
Optimierung" wieder zu verlängern wäre ab jetzt das stille Zurückdrehen einer
Owner-Entscheidung.

**Glättung** (der ~1,5-s-Wunsch, jetzt auf 1-s-Basis): Punktfarben und
Kopfzahlen zeigen das **Mittel der letzten zwei Ticks** — ein 2-s-Fenster,
Reaktion binnen 1–2 s, ruhig genug gegen Einzelspitzen. Das CPU-Delta ist dabei
schon das Mittel über seine Ticksekunde; die GPU (Momentwert des Treibers) und
die SMC-Watt werden über dieselben zwei Ticks gemittelt. Die Hysterese aus 3.1
liegt obenauf. Das Diagramm zeichnet dagegen die **ungeglätteten**
Sekundenwerte — die Kurve soll die Wahrheit zeigen, nur die Farb- und
Zahlenanzeigen sollen nicht zittern (History-true, wie bei den Kurvenfarben).

**Folgen für das Diagramm:** `historyPointInterval = max(pressureInterval,
span/450)` bleibt unverändert — bei 15 min Rückblick wird das Raster 2 s
(vorher 4 s), ab 30 min ändert sich nichts. Der 450-Punkte-Deckel und damit
Speicher und Zeichenaufwand bleiben exakt gleich. Bei offenem Fenster zeichnet
SwiftUI Kopf und Diagramm jetzt jede Sekunde — gewollt (lebendigere Anzeige),
und es kostet nur, solange das Fenster offen ist.

**Effizienz-Invarianten am 1-s-Takt** (jede einzeln nachprüfbar):

1. `MenuBarState` wird nur bei tatsächlicher Änderung zugewiesen — die
   Menüleiste zeichnet im Leerlauf **nichts**, obwohl jede Sekunde gemessen
   wird.
2. Das TransientPanel erzeugt seinen `NSHostingController` **beim Öffnen** und
   gibt ihn beim Schließen frei (wie `FloatingWindow`, anders als das alte
   Popover, das ihn dauerhaft hielt). Sonst evaluierte SwiftUI den unsichtbaren
   Fensterinhalt jede Sekunde mit — bei 1 s wäre das erstmals teuer.
3. `CPUSampler` hat weiterhin **genau einen** Aufrufer (`tickPressure`); die
   Zwei-Tick-Mittel entstehen im Modell, nicht durch Mehrfachmessung.
4. Die Prozess-Scans bleiben bei 30 s geschlossen / 3 s offen — der 1-s-Takt
   betrifft die Sensorik, nicht die Prozessliste (`top`-Aufrufe alle 1 s wären
   eine andere, teure Baustelle und sind **nicht** Teil dieser Änderung).

### 3.3 Beobachter-Architektur

`PressureIndicator` wird zu `MenuBarState: ObservableObject` mit einem
`@Published var dots: DotColors` (Struct, `Equatable`: RAM-Level, CPU-Band,
GPU-Band) und `@Published var watts: WattsReadout?` (Struct, `Equatable`: zwei
`Int`, bzw. `nil` wenn Anzeige aus). Zuweisung **nur bei Änderung** (heutiges
Muster). Die Menüleiste beobachtet ausschließlich dieses Objekt, nie das
Modell — die bestehende Begründung am `PressureIndicator` gilt unverändert und
wandert als Kommentar mit.

---

## 4. Fenster-Inhalte

### 4.1 Metric-Schalter: vier Segmente

`Metric` erhält den vierten Fall `.energy` (rawValue `"energy"`, Label
`"POWER"`). Der `MetricSwitcher` bleibt, wie er ist — `ForEach(Metric.allCases)`
trägt das vierte Segment von selbst. Die Ansicht bleibt über Sitzungen gemerkt
(bestehender `defaults`-Schlüssel `metric`; alte Werte lesen sich weiter
sauber ein).

Alle Regeln der Layout-Stabilität gelten fort: **ein** Code-Pfad, **eine**
Regionshöhe (weiter aus der RAM-Liste berechnet, `naturalListHeight`
unverändert), Fenster wechselt die Metrik ohne jede Größenänderung. Die
Energie-Ansicht wird wie die GPU-Ansicht durch das Listen-Layout geroutet
(Commit `8059827` ist die Vorlage).

### 4.2 CPU-Ansicht: P- und E-Kerne

Zwei neue Zeilen im Details-Panel (`Metrics`-View): „P-cores" und „E-cores",
je weißer Balken + Prozentwert, Gestaltung und Zeilenhöhe exakt wie die
bestehenden Panel-Zeilen (Menge ⇒ neutralweiß, keine Ampelfarbe).

- `CPUSampler.Reading` erhält `pCoreUsagePercent` / `eCoreUsagePercent`. Die
  Tick-Schleife in `sample()` aggregiert dafür zusätzlich je Cluster — dieselben
  Deltas, nur zweimal aufsummiert; kein zweiter `host_processor_info`-Aufruf.
- Cluster-Zuordnung: `hw.perflevel0/1.logicalcpu` liest der Sampler schon.
  **Die Reihenfolge der Kerne im Array wird gemessen, nicht angenommen:** beim
  Umsetzen einen Spin-Thread mit QoS `.background` starten (landet auf
  E-Kernen) und schauen, welche Indizes steigen. Ergebnis als Kommentar mit
  Messdatum in den Sampler. (Erwartung auf M-Serie: E-Kerne zuerst — aber die
  Erwartung ist genau das, was zu prüfen ist.)
- Intel (`efficiencyCores == 0`): beide Zeilen entfallen, Panel wie heute.
- Der Sampler hat inneren Zustand (`previousTicks`) — es bleibt beim **einen**
  Aufrufer (`tickPressure`); Punkte, Kopfzahlen und Chart lesen alle dieselbe
  `Reading`-Instanz aus dem Modell. Ein zweiter Aufrufer würde die Deltas beider
  zerstören (halbe Intervalle) — das ist eine Invariante, kein Stilhinweis.

### 4.3 Energie-Ansicht (`.energy`)

**Kurve:** System Total in Watt, weiß (Menge), Thermal-Bänder dahinter wie bei
CPU/GPU (hohe Leistung und Wärmezustand gehören zusammen; drei Ansichten mit
Bändern, eine ohne, wäre inkonsistent). y-Skala: 0 bis Fenster-Maximum,
aufgerundet auf 5 W, Beschriftung „W". Zeiger über dem Diagramm zeigt den
damaligen Wert im Kopf (wie CPU/GPU); keine Zeitreise-Liste (`inspect`/
`togglePin` bleiben RAM-only — die Guards existieren schon).

**Werte-Region** (statt Programmliste; Key-Value-Zeilen in der Gestaltung des
Details-Panels, Werte rechtsbündig `monospacedDigit`):

| Abschnitt | Zeilen | Quelle |
|---|---|---|
| POWER | Battery, DC In, System Total, Average System Total, CPU, GPU — in W, eine Dezimale | SMC; Average = Mittel über das dargestellte Verlaufsfenster |
| VOLTAGE | DC In, 12V rail — in V, zwei Dezimalen | SMC |
| CURRENT | DC In — in A, zwei Dezimalen | SMC |
| BATTERY | Ladung % + Zustandszeile („Charging" / „On hold" / „Discharging" / „Charged", Restzeit), Kapazitätsbalken Maximal- vs. Designkapazität (mAh), Health %, Cycles, Temperature °C, Power W, Current mA, Voltage V | IOPS + AppleSmartBattery |
| ADAPTER | Charging ja/nein, Power „2.9 W / 34 W" (jetzt / maximal), Current mA, Voltage V | AppleSmartBattery `AdapterDetails` |

- **Fehlender SMC-Schlüssel ⇒ Zeile existiert nicht.** Keine Nullen, keine
  Striche für dauerhaft Unlesbares (Ehrlichkeits-Prinzip; identisch zur
  Begründung, warum es keine GPU-Prozessliste gibt). Kein Akku (Desktop) ⇒
  BATTERY- und ADAPTER-Abschnitt entfallen.
- Keine Prozessliste: Leistung je Prozess gibt macOS nicht öffentlich preis —
  derselbe erklärende Hinweistext-Stil wie im GPU-Panel.
- Farben: alles Mengen ⇒ neutralweiß. Genau zwei semantische Ausnahmen: der
  Kapazitätsbalken darf das bestehende Grün tragen (Zustand „gesund"), und
  Health < 80 % oder Temperatur > 40 °C bekommen das eine Amber. Nichts weiter.

**Historie:** `MemorySample` erhält `var watts: Double?` und
`var dcInWatts: Double?` (optional decodiert — alte `pressure.json` lädt
weiter; Altpunkte ohne Wert lassen die Kurve ehrlich lückig beginnen).
Befüllt in `tickPressure` aus dem letzten SMC-Messwert. Speicherkosten: zwei
Doubles × 450 Punkte, irrelevant.

### 4.4 ExplanationView

Drei neue Absätze: (1) Punkte = Auslastungsbänder mit den Schwellen 60/85 und
dem Satz, dass Farben hier Last und keine Warnung bedeuten — RAM als einzige
Ausnahme zeigt weiter den Druckbegriff des Systems; (2) Herkunft der
Leistungswerte (SMC — dieselbe Quelle wie Stats/iStat, keine Root-Rechte, keine
Schätzwerte); (3) warum es keine Leistung je Prozess gibt.

---

## 5. Datenquellen und neue Sampler

### 5.1 `PowerSampler.swift` (SMC)

- Verbindung: `IOServiceOpen` auf `AppleSMC`, **einmal** geöffnet, Handle
  gehalten, bei Fehlschlag `available = false` und alles Abhängige verschwindet.
- Lesepfad: `IOConnectCallStructMethod` Selector 2 mit den bekannten
  SMC-Strukturen (`SMCKeyData`) — vierstellige Schlüssel, Typen `flt `/`ioft`.
- **Kandidaten-Schlüssel** (M-Serie, von Stats verwendet): `PSTR` System Total,
  `PDTR` DC In, `PPBR` Battery, `VD0R` DC-In-Spannung, `ID0R` DC-In-Strom.
  CPU-/GPU-Leistung: auf Apple Silicon zuerst per SMC-Schlüsselliste suchen;
  gibt es keine, **Fallback IOReport** („Energy Model"-Kanäle, dieselbe Quelle
  wie `powermetrics`/asitop, ohne Root nutzbar). Existiert beides nicht:
  Zeilen entfallen.
- **Verifikationspflicht vor UI-Anbindung** (Arbeitsvereinbarung „measure,
  don't assume"): kleines Headless-Werkzeug (temporär, wird nicht Teil der
  App), das die Schlüsselliste samt Werten alle 2 s ausgibt; Werte auf dieser
  Maschine (M4) gegen ein laufendes Stats und gegen `sudo powermetrics`
  abgleichen. Der „12V rail"-Schlüssel wird dabei identifiziert (Stats zeigt
  ihn auf diesem Gerät, er existiert also). Erst wenn die Zuordnung steht,
  werden die Schlüssel im Sampler verdrahtet — mit Messdatum im Kommentar.
- Takt: aus `tickPressure`, jede Sekunde. Kosten je Read: Mikrosekunden; sechs
  bis acht Schlüssel je Tick bleiben zusammen unter 0,1 ms und damit unmessbar.

### 5.2 `BatterySampler.swift` (IOKit Power Sources)

- Ladung, Quelle, Restzeit, Lade-/Haltezustand: `IOPSCopyPowerSourcesInfo` —
  **push-basiert** über `IOPSNotificationCreateRunLoopSource`, kein Polling.
  „In Wartestellung" (Optimized Battery Charging) aus dem entsprechenden
  IOPS-Schlüssel; fehlt er, entfällt der Zustandstext.
- Kapazitäten, Zyklen, Temperatur, mV/mA, `AdapterDetails`: IORegistry
  `AppleSmartBattery`, gelesen beim Notification-Feuern und — nur solange die
  Energie-Ansicht sichtbar ist — jede Sekunde mit dem Tick (Strom/Leistung
  ändern sich laufend; die Registry-Abfrage kostet wie die GPU-Abfrage
  ~1–2 ms und läuft nur bei offenem Fenster, zählt also nicht ins Ruhebudget).
- Einheiten (Temperatur-Rohwert, mV, mA, Vorzeichen von `Amperage`) werden
  gegen Systemeinstellungen > Batterie und Stats gemessen, nicht geraten.

### 5.3 Kostenbilanz (Soll) — ehrlich gerechnet für den 1-s-Takt

| Posten | heute (4 s) | neu (1 s) |
|---|---|---|
| Tick-Inhalt | Memory + CPU + GPU + Thermal | dasselbe + 6–8 SMC-Reads (< 0,1 ms) |
| GPU-Registry (1,55 ms gemessen) | ~0,04 % CPU | ~0,16 % CPU — der dominante Einzelposten |
| Memory + CPU + Thermal + SMC | ~µs je Tick | zusammen < 0,05 % |
| Timer-Wakeups | 1 je 4 s | 1 je 1 s, `tolerance = 0.2` (Coalescing) — **weiterhin kein zweiter Timer**, Batterie push-basiert |
| Menüleiste | 1 Bild bei Levelwechsel | Punkte-Bild nur bei Bandwechsel (Hysterese), Watt-Bild nur bei Ganzzahlwechsel (Totzone) |
| RAM | ~22 MB | + 2 Optionals × 450 Historienpunkte, + 27er-Bildcache (lazy, je ~2 KB), + 2 Ringpuffer à 2 Werte |

**Erwartung geschlossen: ~0,3–0,45 % CPU** statt ~0,2 % — das ist der bewusst
bezahlte Preis für sekundenfrische Werte, vom Owner so entschieden. Nach der
Umsetzung wird gemessen (Aktivitätsanzeige, 10 min geschlossen, Leerlauf) und
die README-Zahl **ersetzt, nicht beschönigt**. Landet der Messwert spürbar über
0,5 %, ist das ein Befund für den Owner (mit Zahlen), keine Lizenz, den Takt
still zu verlängern oder zu staffeln.

Gegen unnötige Arbeit im Leerlauf wirken ausschließlich die
Änderungs-Guards: die Watt-Anzeige wechselt ihre Ganzzahl erst, wenn der neue
Wert mehr als 0,75 W vom angezeigten abweicht (Totzone gegen 9W↔10W-Pendeln am
Rundungsrand), und Bänder wechseln nur durch die Hysterese-Schwellen. Gemessen
wird trotzdem jede Sekunde — gespart wird nur beim Zeichnen, nie beim Messen.

### 5.4 Konstanten an einer Stelle

Alle Stellschrauben dieses Konzepts liegen gebündelt in einem Typ
`Tuning` (neue Deklaration in `MonitorModel.swift`), damit Justieren nach dem
ersten Anschauen ein Ein-Zeilen-Edit ist und Werte nicht über Dateien
verstreuen:

```swift
enum Tuning {
    static let tickInterval: TimeInterval = 1.0   // Owner: alles im Sekundentakt
    static let tickTolerance: TimeInterval = 0.2  // Wakeup-Coalescing
    static let smoothingTicks = 2                 // Mittel für Punkte/Kopfzahlen
    static let bandYellow = 60.0, bandRed = 85.0  // Auslastungsbänder CPU/GPU
    static let bandHysteresis = 5.0               // Abstieg erst 5 Punkte darunter
    static let wattsDeadband = 0.75               // W-Anzeige: Totzone am Rundungsrand
    static let arrowSlide: TimeInterval = 0.16    // wie der MetricSwitcher
}
```

`pressureInterval` verschwindet zugunsten `Tuning.tickInterval`; der erklärende
Kommentar wandert mit (3.2).

---

## 6. Randfälle, ausformuliert

1. **Items verschieben sich zur Laufzeit** (fremde Apps kommen/gehen):
   Ankerpositionen werden bei jedem Metrik-Wechsel und bei jedem Öffnen frisch
   gelesen, nie gecacht. Während das Fenster offen steht, bleibt es stehen,
   auch wenn die Items unter ihm wandern — der Pfeil zieht erst beim nächsten
   Wechsel nach. Bewusst: das Fenster nachzuführen wäre genau das Springen, das
   verboten ist.
2. **Cmd-Drag trennt Punkte- und Watt-Item**: Pfeil klemmt an den Fensterrand
   (1.2), Fenster steht. Kein Versuch, „schlau" neu zu positionieren.
3. **Bildschirmrand**: Fenster klemmt beim Öffnen in `visibleFrame`; der Pfeil
   zeigt trotzdem exakt auf den Anker, weil er aus Bildschirm-x berechnet wird
   — deckungsgleich mit dem heutigen NSPopover-Verhalten am Rand.
4. **Notch**: macOS kann Items hinter dem Notch verstecken; dagegen gibt es
   keine API. Einziger Beitrag: schmale Items (39 pt + Watt-Item fest).
5. **Alte `pressure.json` / alte Defaults**: optionale neue Felder, bestehende
   Schlüssel unverändert — Laden alter Stände ist Teil des Testplans.
6. **Kein Netzteil angeschlossen**: DC In liefert 0 → „0W" oben, gewollt.
   SMC-Schlüssel, die bei Akkubetrieb verschwinden statt 0 zu liefern, werden
   in der Verifikationsphase identifiziert und als 0 behandelt (Abwesenheit ist
   hier ein Messwert, kein Fehler — anders als in 4.3, wo der Schlüssel auf dem
   Gerät generell fehlt).
7. **Fenster offen, Settings blendet gerade aktives Ziel aus**: Ansicht bleibt
   offen, Pfeil bleibt stehen (Anker `nil`). Kein Sonderpfad.
8. **VoiceOver**: ein Button, ein Label mit allen drei Zuständen (2.1); die
   Klickzonen sind eine Optimierung für Maus/Trackpad, die Vollansicht ist
   über jede Zone erreichbar.
9. **`makeKey` auf nonactivating Panel**: identisch zu FloatingWindow
   (`KeyablePanel.canBecomeKey = true`) — Textfelder/Schalter im Fenster
   funktionieren, die vorher aktive App behält den Fokusrahmen.
10. **Statusitem-Highlight**: `NSPopover` hob den Button automatisch hervor;
    beim eigenen Panel `button.highlight(true/false)` beim Öffnen/Schließen —
    Kleinigkeit, aber ihr Fehlen fiele sofort auf.

---

## 7. Datei-Landkarte der Änderungen

| Datei | Änderung |
|---|---|
| `HeadroomApp.swift` | schrumpft: Popover + `tintPopoverChrome` raus; `AppDelegate` delegiert an `MenuBarController` |
| `MenuBarController.swift` **neu** | beide Status-Items, Bilder + Caches, Klickzonen, Rechtsklick-Menü, `anchorScreenX(for:)`, beobachtet `MenuBarState` |
| `TransientPanel.swift` **neu** | Panel, `BubbleRoot` (Blase + Pfeil-Path), Monitore, Pfeil-x, `contentFrame` |
| `FloatingWindow.swift` | minimal: `KeyablePanel` teilen, `popoverContentFrame`-Bezug auf `TransientPanel.contentFrame` umstellen — Anker-/Drag-Logik **unangetastet** |
| `MonitorModel.swift` | `Tuning`-Block; Tick auf 1 s + Toleranz (Kommentar neu begründet, 3.2); `Metric.energy`; `MenuBarState` ersetzt `PressureIndicator`; Bänder + Hysterese + Zwei-Tick-Mittel; SMC-Werte im Tick; `visibleGroups`/`naturalListHeight` um `.energy`-Fall ergänzt (leere Liste, Höhe unverändert aus RAM-Liste) |
| `SystemSamplers.swift` | `CPUSampler`: P/E-Aggregation |
| `PowerSampler.swift` **neu** | SMC-Schicht |
| `BatterySampler.swift` **neu** | IOPS + AppleSmartBattery |
| `MemorySampler.swift` | `MemorySample.watts`/`dcInWatts` (optional, Codable-kompatibel) |
| `NebulaView.swift` | Energie-Panel über den GPU-Panel-Pfad; P/E-Zeilen im Metrics-Panel |
| `SettingsView.swift` | Abschnitt „Menu bar" (2.3) |
| `ExplanationView.swift` | drei Absätze (4.4) |

## 8. Umsetzungsreihenfolge — jeder Schritt einzeln baubar und prüfbar

1. **TransientPanel ersetzt NSPopover** — noch mit festem Pfeil in der Mitte und
   dem heutigen Ein-Punkt-Item. Prüfkriterien: öffnet/schließt wie vorher
   (außen klicken, Esc, Space-Wechsel, Cmd-Tab), Pin-Übergabe pixelstabil,
   Größenänderung wächst nach unten, Vollbild-Space.
2. **Takt + Bänder + `MenuBarState`** im Modell: `Tuning`-Block, Tick auf 1 s
   mit Toleranz, Zwei-Tick-Mittel, Bänder mit Hysterese (reine Logik, ohne
   UI-Änderung testbar). Prüfkriterien: CPU-Ruheverbrauch vorher/nachher
   messen und notieren; Menüleiste zeichnet im Leerlauf nichts
   (Instruments/Ablesen der Bildwechsel).
3. **Punkte-Item + Klickzonen + Pfeilbewegung + Verhaltensmatrix +
   Settings-Schalter.** Prüfkriterien: Matrix aus 2.4 Zeile für Zeile; Fenster
   bewegt sich bei keinem einzigen Wechsel.
4. **P/E-Kerne** inkl. Messung der Kern-Reihenfolge.
5. **SMC-Verifikationsphase** (Headless-Abgleich gegen Stats/powermetrics auf
   dem M4) → dann `PowerSampler` verdrahten.
6. **Energie-Ansicht + Batterie** (`BatterySampler`, Historie, Kurve).
7. **Watt-Item** — zuletzt, braucht 5 und 3.
8. **Nachmessen** (CPU geschlossen, RAM), README/Docs aktualisieren.

Nach Schritt 3 wäre ein Zwischenrelease sinnvoll (der sichtbarste Teil), nach
Schritt 7 das Feature-Release.

## 9. Getroffene Vorgaben, die der Owner noch kippen kann

1. **Energie und Akku sind eine Ansicht** (ein viertes Segment „POWER", Akku
   als Abschnitte darin). Trennung in zwei Ansichten wäre später mechanisch.
2. **Schwellen 60/85 mit 5er-Hysterese** und **Zwei-Tick-Mittel** — Startwerte,
   alle im `Tuning`-Block gebündelt (5.4).
3. **Wärmezustand komplett raus aus der Menüleiste** (Folge der
   Auslastungs-Entscheidung; im Fenster bleibt er).
4. **Segment-Label „POWER"**, Item-Reihenfolge „Punkte links, Watt rechts".

**Bereits fest entschieden (nicht mehr offen):** der 1-s-Takt für alle Werte
(3.2), der Ersatz des NSPopover durch das TransientPanel (1), die
Verhaltensmatrix (2.4), die feste Fensterposition (1.3).
