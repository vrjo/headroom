# Umsetzungsplan — Audit vom 2026-10-10

> **Status: umgesetzt am 2026-10-11**, alle Pakete 1–11. Jede ⚠️-Stelle wurde vor dem
> Ändern am Code gelesen; keine erwies sich als unzutreffend. Abweichungen vom Plan:
>
> - **4.4:** Die Altersgrenze für `top`-Werte ist „Abfrageabstand + 60 s“ statt fest
>   90 s — mit 4.3 fragt das geschlossene Fenster nur alle 300 s, eine feste Grenze von
>   90 s hätte die Systemzeilen dann zwischen zwei Läufen gelöscht.
> - **6.4:** Ältere Radar-Punkte mit vollem Kontext (`system:…-team:…`) gelten als
>   derselbe Kontext wie `team:…` — sonst hätte jede Zeile nach dem Update ihren
>   Verlauf verloren.
> - **7.10:** Der Quit-Knopf heißt für VoiceOver „Quit“ bzw. „Force quit“, ohne
>   Programmnamen.
> - **9.4:** Fehler der Gatter-Prüfung stehen in einem eigenen Feld (`checkError`), die
>   der Schlüsselsuche in ihrem Ergebnis; `commandError` gehört nur Regelbefehlen.
> - **Zusätzlich (Design-Durchgang):** Balken als Füllstand in einer Spur, lesbare
>   Skalen im Diagramm, neutrale Bedienelemente in Einstellungen und Ladelimit,
>   gemeinsamer Kopf für Einstellungen und Erklärseite, Erklärseite mit echten Werten,
>   Takt statt doppeltem „Nominal“ im TEMP-Kopf, `SnapshotTests` als Bildgenerator.

Abarbeitbar ohne Rückfragen, Paket für Paket. Jeder Schritt verweist mit `[bereich#n]`
auf den vollständigen Befund in `docs/AUDIT-2026-10-10.md` (Szenario, Fundstellen,
Fixempfehlung der Gegenprüfer). **Bei Unklarheit dort nachlesen, nicht raten.**

## Ausgangslage

- Build grün (`swift build`, `-warnings-as-errors`), 14 Tests grün.
- Im Arbeitsbaum liegt ein großer, **uncommitteter** Fix-Durchgang vom 2026-09-03
  (31 Dateien, Daemon-Protokoll 7). Er wurde nie am Gerät geprüft.
- Installiert ist ein **Helfer der Fassung 6** (Binär vom 22.08.). In
  `/Library/Application Support/Headroom/charge-limit.json` steht `gateVerified: false`.
  Folge mit Helfer 7: Das Limit greift erst nach einer erfolgreichen Gatterprüfung beim
  nächsten Laden. Das ist so gewollt (siehe Entscheidung in Paket 10), aber die
  Oberfläche muss es sagen (Schritt 9.1).
- Gemessen am laufenden Build: Footprint **74 MB** (Spitze 112 MB) statt dokumentierter
  27,9 MB, davon 34 MB Menüleisten-Bildcaches (Paket 5).

## Status-Zeichen

| Zeichen | Bedeutung | Was der Umsetzer tut |
|---|---|---|
| ✅ | Von zwei unabhängigen Gegenprüfern am Code bestätigt | direkt umsetzen |
| ☑️ | Von mir am Code nachgesehen | direkt umsetzen |
| ⚠️ | Nur vom Prüfer gefunden, **nicht gegengeprüft** | erst die Fundstelle lesen und das Szenario nachvollziehen. Trifft es nicht zu: überspringen und im Abschlussbericht vermerken |

## Regeln für jeden Schritt

1. **Nach jedem Paket:** `swift build`, `swift build -c release -Xswiftc -warnings-as-errors`
   und `swift test`. Erst bei grün das nächste Paket beginnen.
2. **Swift 5.9 (CI-Runner macos-14):**
   - kein Komma nach dem letzten Argument einer Argumentliste;
   - in einem nicht-isolierten Closure kein `self?` innerhalb von `Task {}`;
   - keine API über macOS 14 ohne `#available`.

   Für den `Task`-Fall gilt das Muster aus Commit a344d47:

   ```swift
   { [weak self] _ in
       guard let self else { return }
       Task { @MainActor in self.foo() }
   }
   ```
3. `docs/PROJECT-STATE.md` §3 gilt. **Ausnahme:** Die Regel
   `sizingOptions = [.preferredContentSize]` dort ist veraltet. Der Code nutzt
   `.intrinsicContentSize`, und das ist richtig so; die Doku wird in Paket 11 korrigiert.
   Nicht „zurückreparieren“.
4. **Kein neuer wiederkehrender Timer.** Einmalige `asyncAfter` sind erlaubt, wo es dasteht.
   **Keine animierten Höhenänderungen.**
5. Kommentare auf Deutsch, Oberflächentexte auf Englisch, und zwar wörtlich wie hier
   angegeben.
6. Daemon-Änderungen (Paket 10) wirken erst, wenn der Owner in Settings „Update“ drückt
   (Admin-Passwort). Der Umsetzer installiert nichts selbst, schreibt nicht ins SMC und
   ruft weder `sudo` noch `launchctl` auf.
7. Commit je Paket nur, wenn der Owner das will.

---

## Paket 0 — Stand sichern

- `Package.swift` verweist auf `Tests/`, aber `Tests/` ist untracked. Ein
  `git commit -a` ergäbe einen Stand, der auf jedem frischen Checkout nicht baut.
  Deshalb vor dem Start `Tests/`, `BUG-AUDIT.md`, `docs/CONCEPT-CHARGE-UI-CLEANUP.md` und
  die beiden neuen Audit-Dateien **zusammen** mit dem Sep-3-Stand committen
  (Owner-Freigabe).
- `Codex Image Aug 19, 2026, 02_15_59 PM.png` gehört nicht zum Projekt. Nicht committen;
  den Owner fragen.

## Paket 1 — Build und CI (P1)

**1.1 ✅ Release-Workflow ungültig** [charge-app#1] [release#0] [release#13] —
`.github/workflows/release.yml`

- Zeile 31 `if: ${{ secrets.SIGNING_CERTIFICATE != '' }}` löschen. Als erste Zeile des
  `run:`-Skripts dieses Schritts einfügen:
  `[ -n "$CERTIFICATE" ] || { echo "Kein Zertifikat – unsigniert"; exit 0; }`
- Vor „Abbild bauen“ einen Schritt `- name: Tests` mit `run: swift test` einfügen.
- Den Release-Schritt (`softprops/action-gh-release`) mit
  `if: startsWith(github.ref, 'refs/tags/')` versehen.
- Release-Notiz nur aus dem Abschnitt der Version erzeugen. Neuer Schritt vor dem
  Release:

  ```
  awk -v v="${{ steps.version.outputs.value }}" '$0 ~ "^## "v {f=1;next} /^## /{f=0} f' CHANGELOG.md > dist/NOTES.md
  ```

  Dazu `body_path: dist/NOTES.md`.

**1.2 ☑️ Kompiliert nicht unter Swift 5.x** [release#1] — `Task`-Closures auf das
a344d47-Muster umstellen:

- `MenuBarController.swift:228-229` (Timer)
- `TransientPanel.swift:291-292`, `:295-297`, `:304-305` (`close()`; im Key-Monitor
  `guard let self else { return event }`)
- `Notifier.swift:36-37` (wird in 4.5 ohnehin umgebaut)

`ChargeLimitClient.swift` bleibt unverändert (Gegenprüfer: kompiliert, äußere Closure
erbt `@MainActor`).

**1.3 ⚠️ Version steht immer auf 1.0.0** [release#12]

- Neue Datei `VERSION` mit dem Inhalt `1.2.0` anlegen.
- In `build.sh` und `package.sh` `VERSION="${VERSION:-$(cat VERSION)}"` setzen, außerdem
  `BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"`.
- Im README das Build-Beispiel auf `Headroom-<version>.dmg` ändern.

**Prüfen:** Den Workflow einmal von Hand starten (`gh workflow run release.yml --ref main`).
Das ist erst nach einem Push möglich, und ob es passiert, entscheidet der Owner: macOS-Minuten
kosten das Zehnfache. Erst dieser Lauf zeigt, ob alles unter Swift 5.x baut.

## Paket 2 — Fenster schließt, App bleibt im Offen-Modus (P1)

**2.1 ⚠️ `popoverClosed` läuft nie** [windowing#0] (vom Prüfer an einem Nachbau verifiziert)

Ursache: `PopoverView` zählt offen/zu über `.onAppear/.onDisappear`. Auf macOS 26
kommt `onDisappear` beim Schließen des Panels nicht an. Die App bleibt danach dauerhaft
im 3-s-Takt, lässt `top` laufen und rendert unsichtbar weiter.

- In `PopoverView.swift` `.onAppear { model.popoverOpened() }` und
  `.onDisappear { model.popoverClosed() }` entfernen.
- **`TransientPanel`** und **`FloatingWindow`** zählen künftig selbst:
  - ein privates `var counted = false` anlegen;
  - dort, wo das Panel sichtbar wird: `if !counted { counted = true; MonitorModel.shared.popoverOpened() }`;
  - in `close()` **und** in `windowWillClose`:
    `if counted { counted = false; MonitorModel.shared.popoverClosed() }`.
- In beiden `close()` vor `panel?.close()` die Zeile
  `panel?.contentViewController = nil` einfügen, damit der SwiftUI-Baum wirklich weg ist.
- Übergabe Blase → schwebendes Fenster: `FloatingWindow.open` ruft
  `TransientPanel.shared.close()` auf. Der Zähler geht dabei 1 → 2 → 1, das ist korrekt.

**Prüfen:** App neu bauen und starten, die Blase auf der CPU-Ansicht öffnen und
schließen. Danach 60 s lang `pgrep -x top` aufrufen: Es darf nichts kommen.
`ps -o pcpu -p <pid>` muss nach 2 min bei ≤ 0,6 % liegen.

## Paket 3 — Beenden sicher machen

**3.1 ✅ „Quit all“ beendet geschützte Programme** [processes#0] — `CloseEverything.targets()`

- Am Anfang:
  `let model = MonitorModel.shared; let shielded = Set(model.groups.filter(model.isProtected).flatMap(\.processes).map(\.pid))`
- Im Filter: `guard !shielded.contains(app.processIdentifier) else { return false }`.
- Die Bestätigung um den Satz `Protected programs are kept.` ergänzen.
- „Quit all = alles schließen“ bleibt (bewusste Entscheidung des Owners, 5d742a3).

**3.2 ✅ „Close all“ trifft XPC-Dienste und Helfer** [processes#1] — `targets()`

Für Apps mit `activationPolicy != .regular` zusätzlich überspringen, wenn eines davon
zutrifft:

- `bundleURL == nil`;
- die Endung ist `.xpc` oder der Pfad enthält `/XPCServices/`;
- der Pfad beginnt mit `/System/`, `/usr/` oder `/Library/Apple/` (dieselbe Liste wie
  `ProcessScanner.isBackgroundService`; eine gemeinsame Konstante anlegen).

Außerdem jede App überspringen, deren *responsible PID* `r` die Bedingung
`r > 0 && r != app.processIdentifier` erfüllt. Dafür das vorhandene dlsym-`responsiblePID`
in `ProcessScanner` `static` und intern machen und wiederverwenden.

**3.3 ✅ „Quit normally“ je Prozess tötet ohne Sichern-Dialog** [processes#3] —
`ProcessScanner.terminate(_ entry:, style:)`, vor dem `kill`:

```swift
if style == .graceful,
   let app = NSRunningApplication(processIdentifier: entry.pid),
   app.activationPolicy == .regular {
    return app.terminate()
}
```

**3.4 ✅ Gruppen-Quit fragt nur eine App, schärft aber alle** [processes#2] —
`terminate(_ group:, style:)`, Zweig `.graceful`:

- Jede **unabhängige** App der Zeile höflich fragen. Unabhängig heißt: Zum Ziel gibt es
  ein `NSRunningApplication` mit `activationPolicy != .prohibited`, und seine `ppid` ist
  kein anderer Prozess derselben Zeile.
- Die Lead-App gehört immer dazu. Doppelte nach PID entfernen, für jede `terminate()`
  aufrufen und die Anzahl zurückgeben.
- Nur wenn keine App gefunden wurde, die bisherige SIGTERM-Schleife nehmen.
- Helfern **kein** SIGTERM schicken (§3).

**3.5 ⚠️ Scharfgeschaltetes Force-Quit verfällt nie** [main-ui#2]

- Beim Scharfschalten den Zeitpunkt merken (`armedAt: [ID: Date]`).
- Ein Eintrag gilt als **nicht** scharf, wenn er älter als 30 s ist. Das wird beim Lesen
  geprüft, ohne Timer.
- In `popoverClosed()` alle Scharfschaltungen löschen.

**3.6 ⚠️ Scharf-Zustand bei Zeilen mit Root-Anteil unsichtbar** [main-ui#1] —
`TerminateButton`

- `forceArmed` hat Vorrang: Symbol `bolt.fill`.
- Hilfetext: `Quit was requested. Click again to force quit the processes Headroom can reach; the rest run as root and stay.`

**3.7 ⚠️ Liste sortiert sich unter dem Mauszeiger um** [main-ui#0]

- In der Listenansicht `@State private var frozenOrder: [String]?` anlegen.
- `.onHover { inside in frozenOrder = inside ? <aktuelle sichtbare IDs> : nil }`.
- Solange der Wert nicht `nil` ist, die Zeilen nach ihrem Index in `frozenOrder`
  sortieren. Neue IDs kommen ans Ende, verschwundene fallen weg. Werte aktualisieren sich
  weiter, nur die Reihenfolge steht. Die Zeilenzahl bleibt gleich, also entsteht keine
  Höhenänderung.

**3.8 ✅ Kontextmenü bietet Quit bei geschützten Zeilen an** [processes#12] [main-ui#15] —
`NebulaView.swift:1314-1315`: `.disabled(!model.canTerminate(group))` an „Quit“ und
„Force Quit“ hängen. Das Umschalten des Schutzes bleibt unter `if group.killable`.

**3.9 ✅ Mitteilung bietet Quit für Geschützte an** [processes#9] [model#5]

- In `MonitorModel` (bei ~615):
  `let top = groups.first { $0.killable }` und
  `quittable: top.map { canTerminate($0) && (showEverything || !$0.isSystem) } ?? false`.
- `Notifier.evaluate` bekommt `quittable: Bool`; die Quit-Aktion nur bei `quittable`.
- Der Text nennt weiter den wirklich größten Verbraucher.

**3.10 ✅ Sidekick wird immer neu gestartet** [processes#11] [release#15]

- In `run()`: `apps = targets()`, dann
  `reopen = [Headroom-ID] + extraRelaunch.filter { id in apps.contains { $0.bundleIdentifier == id } }`.
- Den Bestätigungssatz aus derselben Prüfung bilden:
  `Headroom reopens afterwards.` bzw. `Headroom and <Name> reopen afterwards.`

**3.11 ⚠️ Toter Code** [main-ui#18] — die `.programs`-Bestätigung, `terminateAll` und
`terminableCount` entfernen. Vorher mit `grep` belegen, dass sie unerreichbar sind.

## Paket 4 — Messwerte und Prozessliste

**4.1 ✅ Zweiter Scan binnen 0,5 s meldet 0 % CPU** [processes#4] —
`ProcessScanner.resourceUsage`

- Cache-Typ: `[ProcessIdentity: (stamp: Date, nanoseconds: UInt64, percent: Double)]`.
- Wenn es einen Vorwert gibt, `nanoseconds >= prev.nanoseconds` gilt und
  `elapsed <= 0.5`: `(footprint, prev.percent)` zurückgeben und den Eintrag **nicht**
  überschreiben.
- Sonst wie bisher rechnen und `(now, ns, percent)` speichern.

**4.2 ✅ kernel_task und launchd verschwunden** [processes#5] — `ProcessScanner.swift:277`
zurück auf `guard pid >= 0, pid != ownPID else { continue }`.

- Den Schutz `pid > 1` in `ProcessIdentity.isCurrent` lassen.
- Einen Kommentar ergänzen: kernel_task und launchd bleiben bewusst in der Liste; vor
  Signalen schützt `isCurrent`.

**4.3 ✅ `top` alle 30 s bei geschlossenem Fenster** [processes#6]

- `scan(…, systemStatsMaxAge:)` an `refreshSystemStatsIfDue(maxAge:)` durchreichen.
- `MonitorModel.refreshProcesses` übergibt `isPopoverOpen ? 10 : 300` (Konstante in
  `Tuning`).
- `includeSystem` und der Gruppierungskontext bleiben unverändert.

**4.4 ✅ Uralte `top`-Werte gelten als aktuell** [processes#8]

- In `finishSystemStats`: `systemStats = parsed ?? [:]`.
- In `enrichSystemProcesses`:
  `guard !systemStats.isEmpty, Date().timeIntervalSince(systemStatsTime) < 90 else { return }`.
  Nicht 15 s, das würde auf jedem Hintergrundscan flackern.
- Hängt `top` länger als 10 s, wird es über ein einmaliges `asyncAfter` auf der
  Hintergrund-Queue mit `process.terminate()` beendet.

**4.5 ✅ Mitteilungs-Schalter an, aber nichts kommt an** [processes#7]

- In `Notifier.activate()` bleiben nur `delegate` und Kategorien; `requestAuthorization`
  fällt weg.
- Neue Methode `requestIfNeeded()`. Aufgerufen wird sie aus `notifyOnPressure.didSet`,
  wenn der Wert wahr wird, und einmal beim Start, falls er schon an ist.
- Den Fehler behalten und loggen. Veröffentlicht wird
  `MonitorModel.notificationProblem: String?`.
- `getNotificationSettings` wird nur beim Umschalten und beim Öffnen der Settings
  abgefragt, nicht pro Tick.
- Den veralteten `authorized`-Riegel in `evaluate()` entfernen.
- Settings zeigt unter dem Schalter:
  `Notifications are off for Headroom in System Settings.` bzw.
  `macOS did not allow notifications for this build.`

**4.6 ✅ Team-ID-Zusammenführung erst beim übernächsten Scan** [processes#10] — **erst
nach 4.1**

- `ProcessScanner.onTeamIDsResolved: (() -> Void)?` anlegen. Aufgerufen wird es einmal,
  wenn `pendingTeamIDs` leer wird und mindestens eine ID nicht `nil` war.
- `MonitorModel` setzt es auf `{ [weak self] in self?.refreshProcesses() }`.

**4.7 ⚠️ Leistungsfarbe bleibt grün, obwohl der Akku am Netzteil zuschießt** [samplers#0] —
`Bands.swift:140`

- Bei `onAC` mit vorhandenem `dcIn` und `systemTotal` immer die Defizit-/Verweil-Logik
  nehmen; `charging` dient nur als Rückfall.
- Test: `charging: true, onAC: true, dcIn 29.5, systemTotal 32.5` über 10 Ticks ergibt
  `.losing`.

**4.8 ⚠️ Taktanzeige auf M1–M3 1000× zu hoch** [samplers#1] — `FrequencySampler.swift:212`

- Ist der größte Rohwert > 100 000 000, sind es Hz (÷ 1e9), sonst kHz (÷ 1e6).
- Liegt das Maximum danach außerhalb von 0,3–10 GHz: `available = false`.

**4.9 ⚠️ Erste CPU-Messung ist ein erfundenes 0 %** [samplers#3] — `Reading.measured`
nur im Delta-Zweig auf `true` setzen. `tickPressure` lässt `history.append` und die
Glättung aus, solange der Wert `false` ist.

**4.10 ⚠️ Temperatur wird gemessen, obwohl die Anzeige aus ist** [samplers#4] —
die Bedingung bei `MonitorModel.swift:578` um `showTemperature` ergänzen. In
`showTemperature.didSet` einmal sofort messen.

**4.11 ⚠️ GPU-Sensoren doppelt gelesen** [samplers#5] — `ThermalSampler`:
`let gpu = values(of: gpuSensors)` einmal lesen, Maximum und Mittel daraus bilden.

**4.12 ⚠️ Akku zeigt „Charging“, während er entlädt** [samplers#6] — `BatterySampler`

- Bei `amperage < 0` und `onAC` lautet der Zustand `Battery assisting`, ohne
  Restzeit bis voll.
- Den Strom mit Vorzeichen anzeigen (`−173 mA`).
- Den Kommentar „ungeprüft“ durch die Messung ersetzen.

**4.13 ⚠️ Temperatur verschwindet ohne „Tg“-Sensoren** [samplers#7] —
`available = smc.available && (hasCPU || !gpuSensors.isEmpty)`, mit `hasCPU` aus `TCMz`,
`Tp*` oder `Te*`.

**4.14 ⚠️ IOKit-Objekt-Leck** [samplers#8] — Schleife umbauen zu:

```swift
while case let entry = IOIteratorNext(iterator), entry != 0 {
    defer { IOObjectRelease(entry) }
    …
}
```

**4.15 ⚠️ Runaway-Erkennung schlägt bei Neustart einer App sofort an** [model#6] —
`highSince` bei jedem Scan neu aufbauen und nur die Gruppen übernehmen, die gerade da
und ≥ 95 % sind.

## Paket 5 — Leichtgewicht und Speicher

**5.1 ⚠️ (zweimal gemessen) Menüleisten-Bildcaches belegen 34 MB** [windowing#2]
[release#4] — `MenuBarImages.swift`

- Die Caches für Watt, Temperatur und Akku **entfernen** und das Bild bei jeder Änderung
  neu bauen. Die Deadbands begrenzen das auf höchstens einmal pro Sekunde.
- Den Cache der 27 Punkt-Bilder behalten.

**5.2 ⚠️ Watt- und Temperaturzahlen auf heller Menüleiste unlesbar** [windowing#3]

- `TwoLineImage` schwarz zeichnen und `isTemplate = true` setzen.
- Die Akkufarben im Zeichen-Handler über
  `NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua])` wählen, mit
  dunkleren Varianten für `aqua`.

**5.3 ⚠️ Zeitreise speichert ~330 Gruppen und kodiert auf dem Main Thread**
[model#0] [model#1] — `Timeline.swift`

- Nur Gruppen aufzeichnen, die die RAM-Liste zeigen kann: `!isSystem || showEverything`
  und Footprint ≥ 10 MiB.
- Kodieren und Schreiben auf einer Utility-Queue, mit einer Wertkopie.
- Das doppelte `flushPersistence()` in `quit()` streichen; `applicationWillTerminate`
  flusht ohnehin.
- In `state(at:)` `isGone` nur setzen, wenn der Kontext des Snapshots dem Live-Kontext
  gleicht.

**Prüfen:** `timeline.json` ist nach 30 min kleiner als 1 MB, und der Footprint steht
nach 10 min unter 40 MB.

## Paket 6 — Zeitreise und Leak-Radar

**6.1 ⚠️ Gehaltener Moment wandert vorwärts und geht beim Seitenwechsel verloren**
[model#3] [main-ui#4] [main-ui#5]

- Im Modell `pinnedTime: Date?` statt `inspectedIndex` führen.
- Den Index bei Bedarf auflösen: `history.lastIndex { $0.time <= pinnedTime }`.
- Fällt der Moment aus dem Fenster, den Pin lösen.
- `Header` liest den gehaltenen Index aus dem Modell.
- `hoverIndex` zurücksetzen bei `.onChange(of: model.metric)` und wenn `pinned` falsch
  wird.

**6.2 ⚠️ Kopfzeile mischt Vergangenheit und Gegenwart** [main-ui#6] — im Hover:

- `shown.dcInWatts` und `shown.batteryPercent` verwenden;
- TOP und MEMORY zeigen `—`;
- Farbe aus `shown.level`;
- Anzahl aus `timeline.rows`.

**6.3 ⚠️ Leak-Radar hält einen einzelnen Sprung für ein Leck** [model#4] —
`LeakRadar.swift:162`

- Zusätzlich muss die Steigung **jeder Hälfte** ≥ `minimumSlope / 2` sein.
- Bei einer Lücke > 2 × `sampleInterval` nur das letzte Segment werten.

**6.4 ⚠️ CPU-Ansicht verliert den Speicherverlauf** [model#7] — der Radar-Kontext enthält
nur noch das Team-Flag, nicht `includeSystem`.

**6.5 ⚠️ Gruppen-ID kippt bei „merge by Team ID“** [model#2] — mittlerer Aufwand,
zuletzt in diesem Paket

- Bei aktiver Zusammenführung bekommt jedes Bundle mit bekannter Team-ID die ID `team:`,
  auch wenn es allein läuft.
- `isProtected(group)` ist auch dann wahr, wenn die Bundle-ID eines Mitglieds in
  `protectedGroups` steht.

**6.6 ⚠️ „Trend: last 40 min“ stimmt nur bei 1 h** [model#8] [main-ui#11]

- Sparkline-Punkte nach Zeit wählen (neuer als jetzt − 40 min).
- Beschriftung aus der tatsächlichen Spanne: `Trend: last \(n) min`.
- Den Platzhalter „one sample per minute“ aus `sampleInterval` ableiten.

**6.7 ⚠️ (P3, optional)** [model#9] — `minimumSpacing` knapp unter das Scan-Intervall
legen. Den Versatz in der Beschriftung zeigen, wenn er > 5 s ist:
`list from 25 s earlier`.

**6.8 ⚠️ (P3, optional) Uhr zurückgestellt** [model#11] — Einträge mit Zeit > jetzt
verwerfen, in allen drei Recordern und beim Laden.

## Paket 7 — Fenster und Layout (Höhenregeln aus §3 beachten)

**7.1 ⚠️ Hilfeseite im schwebenden Fenster durchsichtig** [main-ui#7] — in `PopoverView`
um den Seitenwechsel herum `.background(Nebula.void).environment(\.colorScheme, .dark)`.

**7.2 ⚠️ Quit-all-Bestätigung abgeschnitten, dann Sprung** [main-ui#8] — `confirming` ins
Modell verschieben (`@Published`) und in beide `watchContentSize`-Listen aufnehmen.

**7.3 ⚠️ TEMP-Hinweis dreizeilig, Fenster springt um 28 pt** [main-ui#9]

- Der TEMP-Hinweis wird einzeilig: `Recorded twice a second since you opened this view.`
- Die Farblegende wandert in `ThermalPanel`.
- `model.metric` ohne `withAnimation` setzen.

**7.4 ⚠️ Fenster ragt über den Bildschirmrand** [main-ui#3] — `fitToContent` berechnet
den Platz auf dem Bildschirm des Panels als `model.screenListCeiling`;
`effectiveListHeight = min(listHeight, naturalListHeight, screenListCeiling)`.

**7.5 ⚠️ Totzone am Griff** [main-ui#12] — der Zug startet bei `effectiveListHeight`
und schreibt diesen Wert zu Beginn nach `listHeight`.

**7.6 ⚠️ Aufgeklappte Gruppe zu niedrig geschätzt** [main-ui#13] — 34 pt pro
Prozesszeile (`102 + 34·n`), als gemeinsame Konstante neben `Detail`.

**7.7 ⚠️ Speicherdetails in der CPU-Liste** [main-ui#14] — `Detail` nur bei
`model.metric == .ram` rendern.

**7.8 ⚠️ Balken skaliert an unsichtbarer Gruppe** [main-ui#16] — als Maßstab
`model.visibleGroups.first?.total`.

**7.9 ⚠️ „on battery“ am Desktop-Mac** [main-ui#10] — ohne Akku keine Akku-Angabe; mit
Akku entscheidet `onAC`.

**7.10 ⚠️ (P3, optional) Bedienungshilfen** [main-ui#17] — Segmente, Schalter und
Quit-Knopf mit Label und Trait versehen (Code im Befund).

## Paket 8 — Menüleiste und App

**8.1 ⚠️ Versteckte Menüleiste gilt als „voll“, Item wird alle 2 min neu gebaut**
[windowing#1]

- „Versteckt“ nur bei `window == nil || width < 1`.
- Die Prüfung entfällt, solange `!NSMenu.menuBarVisible()`.
- Höchstens ein Neuaufbau pro Versteck-Episode.

**8.2 ⚠️ Unsichtbare Items zählen bei Anordnung und Pfeil mit** [windowing#4] —
`!item.isVisible` gilt wie „nicht vorhanden“ (`midX`, `anchorScreenX`, `isStatusWindow`).

**8.3 ⚠️ ⌘, öffnet leeres 900×450-Fenster** [windowing#5]

```swift
.commands {
    CommandGroup(replacing: .appSettings) {
        Button("Settings…") { MonitorModel.shared.page = .settings }
            .keyboardShortcut(",")
    }
}
```

**8.4 ⚠️ Instanz-Übergabe überschreibt Daten** [windowing#6] — bis zu 2 s warten, bis die
alte Instanz `isTerminated` ist, und erst danach `MonitorModel.shared` anlegen.

**8.5 ⚠️ VoiceOver nennt eingefrorene Prozente** [windowing#7] — CPU und GPU als Band
beschreiben (`level.label`) wie RAM.

## Paket 9 — Ladelimit, App-Seite

**9.1 ✅ Statuszeile behauptet ein Limit, das Helfer 7 nicht anwendet**
[charge-app#2] [release#3] [daemon#3] — `limitNote`

Nach den Fällen „Off“ und „Override“ und **vor** den Ladestand-Fällen einfügen:

```swift
if client.state.faultCode == 1 {
    return "The charge gate could not be set — charging is back to normal."
}
if client.state.version >= 7, !client.state.proven {
    return client.state.faultCode == 2
        ? "Not limiting — when measured, the stop command did not stop charging."
        : "Not limiting yet — the helper first checks during a charge that charging really stops."
}
```

Die Erklärseite um diesen Satz ergänzen:
`Until that check has passed once, the helper leaves charging alone.`
Den Schlaf-Satz ebenfalls unter diese Bedingung stellen.

**9.2 ✅ Statuszeile nutzt veralteten Helfer-Zustand** [charge-app#3]

- Einen kleinen `Equatable`-Schlüssel bilden:
  `{ charge: Int?, charging: Bool, onAC: Bool }`.
- `.onChange(of: key) { _, _ in client.refreshState() }` **nur** an dem `VStack`
  anbringen, der `Text(limitNote)` enthält (Zweig
  `client.connected && supported && !needsUpdate`), nicht an der Sektionswurzel.

**9.3 ✅ Abbruch beim Entfernen schaltet das Limit stumm aus** [charge-app#4]

- Die Reihenfolge `restoreDefaults` → `remove` bleibt (Konzept §5.3).
- Vorher `let wasEnabled = state.enabled` merken. Im `catch` von `finish()` bei
  `wasEnabled` `setEnabled(true)` aufrufen.
- Meldung: `Cancelled — the helper is still installed.`

**9.4 ✅ Verbindungsfehler bleiben in der Statuszeile kleben** [charge-app#5] — dem
Vorgehen von „V-trace“ im Befund folgen:

- jeden ändernden Befehl als „pending“ markieren;
- einen Fehler nur setzen, wenn etwas „pending“ war;
- nicht bei erfolgreichem `getState` löschen.

**9.5 ✅ Update-Hinweis falsch für Helfer 6** [charge-app#6] [daemon#2] —
`SettingsView.swift:174-183`

- Bei `helperChecksGateItself`:
  `A newer helper with reliability fixes is available. Replacing it needs your password.`
- Sonst bleibt der bisherige Text.
- `requiredVersion` bleibt 5.

**9.6 ⚠️ Amber-Hinweis „Unplugged before full“ bleibt ewig** [charge-app#7] — nur bei
`state.enabled && !state.fullChargeOverride` zeigen. Der Daemon-Teil steht in 10.5.

**9.7 ⚠️ App friert ein, solange der Passwortdialog offen ist** [charge-app#8]

- `ChargeLimitInstaller.install/remove` in `Task.detached` ausführen und für den Zustand
  zurück auf `@MainActor` springen.
- Für die Dauer einen Zustand `.installing` mit gesperrten Knöpfen führen.

**9.8 ⚠️ Abgebrochenes Einrichten erscheint als Fehler** [charge-app#9] —
`InstallerError.cancelled` stellt den vorigen Zustand wieder her: `.notInstalled` bzw.
`.active`.

**9.9 ⚠️ Abgebrochene Schlüsselsuche gilt als Ergebnis** [charge-app#10] — enthält der
Bericht eine Zeile „abgebrochen“ oder keine Zeilen:
`The last search was interrupted before it finished.`
„abgebrochen“ und „Messwert fehlt“ zählen nicht als „tried“.

**9.10 ⚠️ Settings-Text** [charge-app#11] — `…Clicking it opens the battery view.`

**9.11 ⚠️ Erklärseite** [charge-app#12] [release#8]

- Statt „16.00 GB“ den echten Wert:
  `ByteFormat` von `ProcessInfo.processInfo.physicalMemory`.
- Den Tooltip-Satz ersetzen durch
  `Expanding a row lists each process with its own size.`

## Paket 10 — Daemon (wirkt erst nach Helfer-Update durch den Owner)

> **Entscheidung (Default):** Die Regel aus Fassung 7 „Limit erst nach bewiesenem Gatter“
> **bleibt**. Sie ist sicherer, und auf dem Mac des Owners steht ohnehin
> `gateVerified: false`. Die Oberfläche sagt es ehrlich (9.1). Beim nächsten Laden prüft
> der Helfer automatisch, bei jedem neuen Einstecken erneut, bis das Gatter bewiesen ist.
> `protocolVersion` bleibt 7, denn Fassung 7 ist noch nicht ausgeliefert; nur den
> Kommentar ergänzen.

**10.1 ⚠️ Fremde Prozesse können den Root-Helfer steuern** [daemon#0] [release#5] — zwei
Prüfer unabhängig

- Vor `listener.resume()`:
  `listener.setConnectionCodeSigningRequirement(req)` (macOS 13+, prüft das
  Audit-Token). `req` lautet `identifier "com.headroom.app"`; hat der Daemon eine
  Team-ID, kommt
  ` and anchor apple generic and certificate leaf[subject.OU] = "<TEAM>"` dazu.
- Die PID-Prüfung `isHeadroom(pid:)` entfällt, und der falsche Kommentar wird
  korrigiert.
- Bei Ad-hoc-Signatur bleibt das eine Hürde, kein Schloss. Das wird im Kommentar und
  im README ehrlich gesagt.

**10.2 ⚠️ Schlaf-Zweig umgeht die getestete Regel** [release#7] [daemon#1] — im
`if sleeping`-Zweig von `applyLimit`
`ChargeLimitPolicy.desiredPauseDuringSleep(…)` verwenden. Auch „aus“ und „Override“ laufen
über `ChargeLimitPolicy`.

**10.3 ⚠️ Limit 100 sperrt das Laden im Schlaf** [daemon#5]

- `desiredPauseDuringSleep` bekommt `limit` und liefert bei
  `limit >= ChargeLimit.maximumLimit` `false`.
- Einen Test dazu schreiben.

**10.4 ⚠️ Manueller Check bei ausgeschaltetem Limit bricht sich selbst ab** [daemon#4]

- Im Zweig `!state.enabled` während `verifying` ohne Schreibzugriff zurückkehren.
- `autoCheckedThisPlug` vor den frühen Returns zurücksetzen (Abstecken) und zusätzlich in
  `setEnabled(true)`.

**10.5 ⚠️ `fullChargeInterrupted` wird nie gelöscht** [daemon#6] — löschen in
`setEnabled(false)`, in `restoreDefaults` und beim nächsten Einstecken ohne Override.

**10.6 ⚠️ Abgebrochene Schlüsselsuche überschreibt den Bericht; Abstecken gilt als
Treffer** [daemon#7]

- Bei Abbruch den Bericht nicht schreiben.
- Ein Treffer zählt nur, wenn das Netzteil nach dem Zurückschreiben wieder da ist; sonst
  „Netzteil entfernt“ notieren und die Suche beenden.

**10.7 ⚠️ Schreibfehler: `paused` geraten statt gelesen** [daemon#3] — im Fehlerzweig von
`enforceGate` `state.paused = (smc.read(.chargeGate) == 1)`.

**10.8 ⚠️ Helfer weckt alle 30 s, auch bei ausgeschaltetem Limit** [daemon#8]

- Den Backstop-Timer nur bei `enabled && externalConnected` laufen lassen. Er wird bei
  Übergängen pausiert bzw. wieder aufgenommen; es entsteht kein neuer Timer.
- Ist das Limit aus, `CHTE = 0` nur einmal beim Übergang schreiben, danach das SMC nicht
  mehr anfassen.
- Den Fußkommentar korrigieren.

## Paket 11 — Doku (zuletzt, mit den neu gemessenen Zahlen)

- **README:**
  - „Apple Silicon or Intel“ wird zu „Apple Silicon“ [samplers#2] [release#2];
  - CPU, Footprint und DMG-Größe nach Paket 5 neu messen und **eine** Zahl je Wert
    eintragen; die Zeilenzahl-Angabe streichen;
  - Watt-Farbe: Amber zeigt die Prozentzahl nach 10 s Defizit [release#14];
  - Datenschutz-FAQ: vier Dateien mit App-IDs und Namen, dazu ein Diagnose-Log
    [release#9] [model#10];
  - Homebrew: Quarantäne bleibt, „Open Anyway“ nötig; vor dem Löschen den Helfer in
    Settings entfernen [release#10];
  - Tooltip-Satz streichen; „Quit all“ als „schließt alles“ beschreiben.
- **PROJECT-STATE.md:**
  - §3: die sizingOptions-Regel wird „`.intrinsicContentSize`, SwiftUI darf das Fenster
    nie selbst skalieren“;
  - §3: die Quit-all-Regel neu fassen;
  - Statuszeile, Quellenkarte (32 Dateien, ~11,6k Zeilen) und §4-Zahlen aktualisieren;
  - §5.4: Notarisierung braucht zusätzlich gespeicherte notarytool-Credentials auf dem
    Runner [release#6].
- **ARCHITECTURE.md:** Radar-Datei alle 300 s; `top` kostet ~0,9 s CPU pro Lauf;
  Tooltip-Satz streichen [release#11].
- **CONCEPT-CHARGE-LIMIT.md:** Kopfzeile
  „Status: überholt — umgesetzt als CHTE-Gatter + LaunchDaemon, kein Entladen“.
- **CHANGELOG „Unreleased“:**
  - Quit all = alles schließen;
  - Helfer 7: Limit erst nach bewiesenem Gatter, mit ehrlicher Statuszeile;
  - Sicherheits-, Speicher- und Messfixes in je einem Satz.
- **Homebrew-Cask** (Repo `vrjo/homebrew-tap`, nicht hier): nur als Hinweis an den Owner,
  `uninstall launchctl:` + `delete:` für den Helfer.

---

## Abschlussprüfung

1. `swift build`, `swift build -c release -Xswiftc -warnings-as-errors` und `swift test`
   (inklusive der neuen Tests aus 4.7 und 10.3).
2. `./build.sh`, die laufende Instanz beenden und `Headroom.app` neu starten.
3. Fenster 10 min zu, dann `ps -o pcpu,rss -p <pid>` und `footprint <pid>`. Ziel:
   CPU ≤ 0,6 %, Footprint ≤ 40 MB. Die echten Zahlen kommen ins README.
4. Blase auf der CPU-Ansicht öffnen und schließen; danach 60 s lang kein `top`-Prozess.
5. Owner: Settings → Helper „Update“ (Passwort). Die Battery-Ansicht zeigt
   „Not limiting yet…“ und beim nächsten Laden „Proven“, danach greift das Limit.
6. Erscheinungsbild „Hell“: Zahlen in der Menüleiste sind lesbar.
7. Sichtprüfung des Owners: kein Fenstersprung bei RAM ↔ CPU ↔ TEMP ↔ Battery, bei der
   Quit-all-Bestätigung und beim Limit-Schalter.

## Bewusst nicht im Plan

- **Notarisierung / Developer ID:** braucht ein Apple-Konto; nur die Doku wird
  korrigiert.
- **Universal-Build für Intel:** Sensoren und Gatter sind nur auf M4 gemessen. Das
  README sagt künftig „Apple Silicon“.
- **cdhash-Pin für den Ad-hoc-Helfer:** jeder Neubau verlangte eine Neuinstallation
  mit Passwort.
- **Laufzeitmessung des Audits:** Sie wurde mit dem Workflow abgebrochen. Die Messwerte
  oben stammen von zwei anderen Prüfern.
- **Gegenprüfung:** Nur Prozessliste/Beenden und Teile der Ladelimit-App sind doppelt
  gegengeprüft (✅). Alles mit ⚠️ prüft der Umsetzer vor dem Ändern selbst am Code.
