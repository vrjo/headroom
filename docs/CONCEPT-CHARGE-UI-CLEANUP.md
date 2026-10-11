# Konzept — Aufgeräumter Ladelimit-Bereich und unsichtbare Scrollleisten

Detailkonzept für die Umsetzung in einer eigenen Session. Selbständig lesbar;
setzt den **aktuellen Arbeitsstand des Repos inklusive der uncommitteten
Änderungen** voraus (siehe 0.2). Arbeitsvereinbarungen aus `PROJECT-STATE.md`
Abschnitt 6 gelten unverändert: measure don't assume, lightweight als hartes
Kriterium, keine Fenstersprünge, Entfernen schlägt Hinzufügen. Stand: 2026-08-22.

**Was der Owner will (wörtlich):** Der Battery-Bereich hat zu viele Optionen,
man weiß nicht, was die einzelnen machen. Ob man die Checks braucht, ist offen.
**Keine Funktion darf verloren gehen**, aber aufgeräumt. Und die Scrollleiste
rechts soll verschwinden.

---

## 0. Ausgangslage

### 0.1 Was der Owner sah (Screenshot, alter Build)

Vier Zeilen mit Bedienelementen untereinander im Battery-Bereich: „Stop
charging at" (Regler + Schalter), „Charge to full once" (Knopf), „Run on
battery above the limit" (Knopf „Search"), „Charge gate" (Knopf „Check") — dazu
je zwei bis drei Zeilen Erklärtext und rechts eine ständig sichtbare
Scrollleiste.

### 0.2 Was im Arbeitsstand schon passiert ist — nicht rückgängig machen

Der Arbeitsbaum enthält uncommittete Änderungen. Zwei Stränge auseinanderhalten:

1. **Gehört zu diesem Konzept, ist Teilstück davon:** Die zwei Diagnose-Zeilen
   („Charge gate", Schlüsselsuche) sind aus `NebulaView.swift`
   (ChargeLimitSection) bereits nach `SettingsView.swift` in eine neue Gruppe
   CHARGE LIMIT unter einer eingeklappten DisclosureGroup „Advanced
   diagnostics" gewandert. Dieses Konzept baut darauf auf und verfeinert es.
2. **Fremder Strang, nicht anfassen:** die Änderungen in `MonitorModel.swift`,
   `SharedViews.swift` und der `forceArmed`-Umbau in `NebulaView.swift`
   (Quit-Button-Eskalation) sowie `README.md`. Unverändert lassen.

### 0.3 Zwei Fakten, die die Entscheidung über die Checks tragen

Beide am Code verifiziert (`Sources/HeadroomChargeDaemon/main.swift`):

- **Die Gatter-Prüfung läuft schon automatisch — aber nur beim Daemon-Start**
  (`init`, `verification.async` wenn `!proven`). Lädt der Mac in diesem Moment
  nicht, bleibt „unbewiesen" stehen, bis jemand von Hand „Check" drückt. Der
  Knopf existiert also nur, weil der automatische Versuch den falschen
  Zeitpunkt erwischen kann. `proven` hat **keinen Einfluss auf die Regel**
  (`applyLimit` liest es nicht) — es ist reine Ehrlichkeits-Auskunft.
- **Die Schlüsselsuche hat ihre Antwort gegeben:** auf diesem M4 wirkt kein
  Kandidat („No key worked. 19 tried, 1 accepted the value without any
  effect."), jeder `CHIE`-Write wird abgewiesen (gemessen, Kommentar in
  `applyLimit`). Aktives Entladen über dem Limit gibt es auf dieser Hardware
  nicht; das Ergebnis liegt in
  `/Library/Application Support/Headroom/adapter-probe.json`.

**Konsequenz:** Die Checks werden nicht gestrichen (keine Funktion geht
verloren), aber sie verschwinden aus dem täglichen Blickfeld. Die
Gatter-Prüfung stößt sich künftig **selbst** an, sobald die Bedingung stimmt
(Abschnitt 4) — damit ist der Knopf nur noch ein manueller Nachschlag für
Neugierige und darf eingeklappt in den Settings liegen.

---

## 1. Zielbild

| Ort | Vorher (Screenshot) | Nachher |
|---|---|---|
| Battery-Ansicht, gesunder Zustand | Helper-Zeile, Regler-Block, Voll-Laden, Schlüsselsuche, Gatter-Check | **genau zwei Elemente:** Regler-Block mit einer Statuszeile, Voll-Laden-Zeile |
| Battery-Ansicht, Störfälle | wie bisher | unverändert: „Set up" / „Not responding" / „Update" / Fehlerpfad bleiben dort, wo man hinschaut, wenn der Regler fehlt |
| Settings → CHARGE LIMIT | DisclosureGroup mit den zwei Checks | Helper-Zeile („Remove") **plus** DisclosureGroup mit den zwei Checks, Texte neu |
| Erklärseite (ExplanationView) | kein Wort zum Ladelimit | ein neuer Topic-Absatz trägt die Erklärung, die aus den Zeilen verschwindet |
| Scrollleisten | sichtbar | in allen drei ScrollViews ausgeblendet |

Die Battery-Ansicht zeigt, **was gilt**; die Settings verwalten, **was
installiert ist**; die Erklärseite sagt, **warum es so ist**. Jede Information
genau einmal, an genau einem Ort.

---

## 2. Battery-Ansicht (`NebulaView.swift`, ChargeLimitSection)

### 2.1 Die Helper-Zeile zieht um

Im Zustand `.active` entfällt die stets sichtbare Zeile „Helper … Remove".
Sie war Verwaltung, keine Regel — und `CONCEPT-CHARGE-LIMIT.md` §5.3 hatte das
Entfernen von Anfang an in den Settings vorgesehen. Folge für das Layout: der
Regler-Block wird das erste Element (`first: true` sinngemäß — kein Trennstrich
darüber, `padding` wie bei den bisherigen ersten Zeilen). Die
„Not responding"-Zeile (bei `!connected`) wird dann ihrerseits erste Zeile.

Der Fehlerpfad `.failed` behält seine „Remove"-Möglichkeit — wer dort landet,
hat womöglich keine funktionierenden Settings-Wege mehr, und ein Fehler ohne
Ausweg war schon einmal eine Sackgasse (Kommentar im Code).

### 2.2 Eine Statuszeile statt drei Sätzen

`limitNote` wird durch eine Zustandsmatrix ersetzt. Immer **genau ein Satz**,
der sagt, was die Regel *jetzt* tut. `limit` = `draggedLimit ?? state.limit`,
`percent` = aktueller Ladestand aus `model.battery` (liegt dort sekündlich vor).

| Bedingung (in dieser Reihenfolge prüfen) | Text |
|---|---|
| `!state.enabled` | `Off — the Mac charges to 100 % as usual.` |
| `state.fullChargeOverride` | `Set aside for one full charge — then <limit> % again.` |
| `percent > limit` | `Above <limit> % — the Mac does not charge; the level falls only through use.` |
| `state.paused` (im Halteband) | `Holding at <limit> %.` |
| lädt (Netz verbunden, `minutesToLimit` liefert Wert > 0) | `Charging to <limit> % — about 35 min.` bzw. ab 60 min `about 1:23 h` (Formatierung wie bisher) |
| lädt, keine belastbare Schätzung | `Charging to <limit> %.` |
| nicht am Netz | `On battery — charges to <limit> % when plugged in.` |
| am Netz, lädt trotzdem nicht (**bei der Umsetzung ergänzt**) | `Plugged in but not charging — the limit is not what is stopping it.` |

Die letzte Zeile stand nicht im ersten Entwurf und ist beim Durchgehen der Fälle
aufgefallen: „auf Akku" war als Auffangfall formuliert, träfe aber auch einen
Mac, der am Kabel hängt und aus anderem Grund nicht lädt — warme Batterie, das
optimierte Laden von macOS. Da oberhalb bereits feststeht, dass das Gatter offen
ist, kann die Zeile das Verdächtige gleich ausschließen, statt eine falsche
Lage zu behaupten.

Die Formulierung „it is not drained on purpose" entfällt hier und wandert in
die Erklärseite (Abschnitt 5) — in der Statuszeile sagt „falls only through
use" dasselbe in vier Wörtern.

### 2.3 Voll-Laden-Zeile

Bleibt an Ort und Stelle (nur bei `state.enabled`), Texte gekürzt auf je einen
Satz:

| Zustand | Titel | Notiz | Knopf |
|---|---|---|---|
| Bereit | `Charge to full once` | `Ignores the limit for this one charge — it ends at 100 % or when you unplug.` | `Charge full` |
| Aktiv | `Charging to full once` | `The limit returns when the battery is full or you unplug.` | `Cancel` |

Der Abbruch-Hinweis (`fullChargeInterrupted`, Amber) bleibt, einen Satz kurz:
`Unplugged before full — the next charge stops at <limit> % again.`

### 2.4 Was sonst nicht angefasst wird

Slider-Mechanik (`draggedLimit`, Senden beim Loslassen), Schalter, die
Zustände `notInstalled` / `needsUpdate` / `.failed` samt Texten, `onAppear` →
`refreshInstallation()`. Höhenänderungen der Sektion entstehen nur durch
Zustandswechsel und werden **nicht animiert** (PROJECT-STATE, Layout-Regel).

---

## 3. Settings (`SettingsView.swift`, Gruppe CHARGE LIMIT)

Sichtbar wie bisher nur bei `chargeLimit.isRegistered`. Aufbau von oben nach
unten:

### 3.1 Neue Zeile: Helper

`SettingRow`, vor der DisclosureGroup, `divider: true`:

- Titel: `Helper`
- Notiz: `Runs with system rights and keeps the limit while the app is closed. Removing it restores normal charging first.`
- Knopf (`settingsAction`): `Remove` → `chargeLimit.removeHelper()`

### 3.2 DisclosureGroup „Advanced diagnostics" — bleibt, Texte neu

Eingeklappt als Vorgabe (bereits so). Beide Zeilen behalten ihre Knöpfe; die
Notizen sagen künftig zuerst, **wozu** die Zeile da ist, dann den letzten
Befund.

**Zeile 1 — Charge gate** (Knopf `Check` / `Checking…`, wie gehabt):

| Zustand | Notiz |
|---|---|
| `checking` | `Measuring — charging pauses for a few seconds.` |
| `state.proven` | `Proven on this Mac: charging really stops at the limit.` |
| `state.faultCode == 2` (widerlegt) | `The stop command had no effect when last measured. The check runs again on the next charge.` |
| sonst | `Not proven yet — the app checks by itself during the next charge. The button re-runs the check now; it needs the Mac plugged in and charging.` |

**Zeile 2 — Adapter key search** (Knopf `Search` / `Searching…`, wie gehabt):

Notiz = Zwecksatz + Befund, immer beides:
`Looks for a way to run on battery above the limit.` + ` ` +
(`probeResult` ?? `Never searched on this Mac.`); während `probing`:
`Looks for a way to run on battery above the limit. Testing candidate keys — a few minutes.`

### 3.3 Der letzte Befund überlebt den Neustart der App

`probeResult` ist heute nur nach einem Lauf in derselben App-Sitzung gefüllt,
obwohl der Bericht als Datei liegt. In `ChargeLimitClient`:
`readProbeReport()` so anpassen, dass sie bei **fehlender Datei `nil`**
zurückgibt (statt „No report was written."), und `probeResult` im `init` des
Clients einmal daraus befüllen. Damit steht „No key worked. 19 tried, …" nach
jedem App-Start wieder da — der Owner sieht die Antwort, ohne neu zu suchen.

---

## 4. Daemon: die Gatter-Prüfung stößt sich selbst an

`Sources/HeadroomChargeDaemon/main.swift`. Ziel: „unbewiesen" ist ein
Übergangszustand, der sich beim nächsten Ladevorgang von selbst auflöst — der
Check-Knopf wird damit von einer Notwendigkeit zu einem Nachschlag.

### 4.1 Auslöser

Ein neues flüchtiges Feld `autoCheckedThisPlug = false`. In `applyLimit`,
innerhalb des bestehenden `queue.sync`, nach der Regelanwendung:

- `reading.externalConnected == false` → `autoCheckedThisPlug = false`
  (Rücksetzen; „einmal je Anstecken" ist die Schranke).
- Wenn **alle** gelten: `state.supported`, `state.enabled` (**Folge für die
  Oberfläche:** ist das Limit aus, misst der Helfer nicht — die Diagnostik-Zeile
  sagt deshalb „during the next charge **with the limit switched on**", statt
  ein Versprechen zu geben, auf das man vergeblich wartet), `!state.proven`,
  `!state.fullChargeOverride` (eine bewusste Vollladung wird nicht durch eine
  Messpause gestört), `reading.externalConnected`, `reading.charging`,
  `reading.amperage > chargingThreshold`, `!autoCheckedThisPlug` →
  `autoCheckedThisPlug = true` setzen (vor dem Dispatch — das ist der
  Reentranz-Schutz) und `verification.async { self?.verifyGateSemantics() }`.

`verifyGateSemantics` endet selbst mit `applyLimit(reason:)`; weil
`autoCheckedThisPlug` dann schon wahr ist, entsteht **keine** Schleife. Die
Prüf-Warteschlange ist seriell; ein parallel gedrückter manueller Check läuft
danach und misst schlicht noch einmal — safe, nur redundant.

### 4.2 Der Start-Sonderfall entfällt

Die Zeilen im `init` (`if !state.proven { verification.async { … } }`)
**ersatzlos streichen**: `applyLimit(reason: "Start")` läuft ohnehin am Ende
des `init` und trifft jetzt dieselbe Entscheidung über den neuen Auslöser —
aber nur, wenn tatsächlich geladen wird. Der bisherige Startversuch ohne
Ladestrom produzierte nur einen „not charging"-Eintrag im Prüfprotokoll.
Zwei Auslösestellen wären außerdem beim Boot am Netzteil eine doppelte Messung.

### 4.3 Protokollversion — **bei der Umsetzung korrigiert**

Der Entwurf sagte: `protocolVersion` 5 → 6, fertig. Das war falsch, und zwar
teuer. `needsUpdate` (`state.version < protocolVersion`) verbirgt in der
Battery-Ansicht den **gesamten** Regel-Block — Schalter, Schieber,
Statuszeile, Vollladung. Der Sprung hätte also jedem laufenden Helfer sämtliche
Bedienelemente entzogen, bis der Benutzer ein Administrator-Passwort eingibt,
obwohl Fassung 5 keinen einzigen Befehl weniger kennt und das Limit unverändert
korrekt hält. Genau der Funktionsverlust, den der Owner ausgeschlossen hat.

Die Zahl beantwortete zwei verschiedene Fragen auf einmal. Sie wird deshalb
geteilt:

| Konstante | Frage | Folge in der UI |
|---|---|---|
| `ChargeLimit.requiredVersion = 5` | Versteht der Helfer alle Befehle? | Nein → Regel-Block verbergen, Austausch verlangen (`needsUpdate`) |
| `ChargeLimit.protocolVersion = 6` | Ist er auf dem neuesten Stand? | Nein → Einstellungen bieten „Newer helper available" an, sonst ändert sich nichts (`helperIsOlderThanApp`) |

Dazu `client.helperChecksGateItself` (`state.version >= 6`): **nur** ein Helfer
ab Fassung 6 lässt die Oberfläche „prüft sich beim nächsten Ladevorgang selbst"
behaupten. Ältere bekommen den wahren Satz „Press Check while the Mac is plugged
in and charging."

`requiredVersion` ist künftig nur zu erhöhen, wenn das Programm einen Befehl
schickt, den ältere Helfer nicht kennen.

---

## 5. Erklärseite (`ExplanationView.swift`)

Neuer `Topic` direkt nach „Where do the watt figures come from?" (dort sitzt
der Energie-Block). Titel und Text exakt:

```
Topic(
    title: "How does the charge limit work?",
    text: """
    A small helper with system rights closes the charging gate in the \
    machine's power controller once the battery reaches your limit. Above \
    the limit the Mac simply does not charge — the level falls only \
    through use, it is never drained on purpose.

    The level is held in a two-point window: it may sag two points below \
    the limit before charging briefly tops it up. A tighter window would \
    cause constant micro-charges — exactly what a limit is meant to spare \
    the battery.

    Before the Mac sleeps the gate is closed, so the limit cannot be \
    overshot while the lid is shut. The honest price: while asleep it \
    does not charge below the limit either. Two more limits of the \
    platform: during a restart there are a few seconds before the helper \
    is back, and a Mac that is shut off but plugged in charges to 100 % — \
    no software runs then.

    That charging really stops is not assumed but measured: the app \
    checks it once against the actual charging current, by itself, during \
    a charge.
    """
)
```

---

## 6. Scrollleisten

Drei ScrollViews, alle bekommen `.scrollIndicators(.never)` direkt am
`ScrollView`:

| Datei | Stelle |
|---|---|
| `NebulaView.swift` | Haupt-ScrollView der Liste (~Zeile 1103) |
| `SettingsView.swift` | ScrollView im `body` (~Zeile 35) |
| `ExplanationView.swift` | ScrollView im `body` (~Zeile 23) |

`.never` statt `.hidden`, weil die Leiste im Screenshot **dauerhaft** stand —
das ist das Verhalten von Systemeinstellungen → Erscheinungsbild →
„Rollbalken einblenden: Immer", und genau dieser Fall soll mit abgedeckt sein.

**Gemessen am 22.08.2026 — der Fallback entfällt.** Statt am Bildschirm (der
war gesperrt) am View-Baum: ein eigenständiges SwiftUI-Programm hostet je einen
`ScrollView` mit und ohne den Modifier, danach wird der `NSView`-Baum nach
`NSScroller` durchsucht. Ergebnis auf macOS 26 / Swift 6.3:

| `AppleShowScrollBars` | `NSScroller.preferredScrollerStyle` | ohne Modifier | mit `.scrollIndicators(.never)` |
|---|---|---|---|
| nicht gesetzt (Automatik) | overlay | 1 Scroller, sichtbar | **0 Scroller** |
| `Always` | **legacy** | 1 Scroller, sichtbar | **0 Scroller** |

Der Modifier legt den Scroller also gar nicht erst an — auch im Legacy-Stil,
also genau in dem Fall, den der Screenshot des Owners zeigt. Der geplante
`NSViewRepresentable`-Fallback wird **nicht** gebaut. Nicht mitgemessen, weil
`.scrollIndicators` laut Schnittstelle nur die Anzeige betrifft und den
Rollvorgang nicht anfasst: dass Scrollen per Trackpad weiter funktioniert —
das bleibt beim nächsten Blick auf die laufende App zu bestätigen.

Bewusst hingenommen: ohne Leiste fehlt der sichtbare Hinweis, *dass* gescrollt
werden kann. Der Owner hat das so entschieden, und Trackpad-Scrollen ist auf
dieser Plattform die erwartete Geste.

---

## 7. Datei-Landkarte

| Datei | Änderung |
|---|---|
| `Sources/Headroom/NebulaView.swift` | Helper-Zeile aus `.active` entfernen, Statuszeilen-Matrix (2.2), Texte 2.3, `.scrollIndicators(.never)` |
| `Sources/Headroom/SettingsView.swift` | Helper-Zeile neu (3.1), Diagnostik-Texte (3.2), `.scrollIndicators(.never)` |
| `Sources/Headroom/ChargeLimitClient.swift` | `probeResult` beim Start aus der Berichtsdatei (3.3) |
| `Sources/Headroom/ExplanationView.swift` | neuer Topic (5), `.scrollIndicators(.never)` |
| `Sources/HeadroomChargeDaemon/main.swift` | Auto-Prüfung (4.1), Start-Sonderfall raus (4.2) |
| `Sources/ChargeLimitShared/ChargeLimitProtocol.swift` | `protocolVersion = 6` (4.3) |
| `CHANGELOG.md` | Eintrag |

Nicht anfassen: `MonitorModel.swift`, `SharedViews.swift`,
`forceArmed`-Stellen, `README.md`-Diff (fremder Strang, 0.2).

---

## 8. Prüfkriterien, jeder Punkt einzeln

1. `./build.sh` baut ohne neue Warnungen.
2. Battery-Ansicht, gesunder Zustand: genau zwei Bedienzeilen (Regler-Block,
   Voll-Laden), keine Helper-Zeile, kein Check, keine Suche. Kein
   Trennstrich über dem Regler-Block.
3. Statuszeile: mindestens die Fälle „Off", „Holding", „Charging … about",
   „Above" am Gerät durchspielen (Schalter aus; Limit unter den Stand ziehen
   für „Above"; Limit über den Stand am Netzteil für „Charging").
4. Settings: CHARGE LIMIT zeigt Helper-Zeile mit „Remove"; „Advanced
   diagnostics" ist beim Öffnen eingeklappt; nach App-Neustart steht der alte
   Suchbefund („No key worked …") ohne neuen Suchlauf da.
5. Auto-Prüfung: in `/Library/Application Support/Headroom/charge-limit.json`
   `gateVerified` entfernen, Helfer neu starten (Update-Fluss oder
   `launchctl kickstart`), Mac auf Akku → Diagnostik zeigt „Not proven yet";
   Netzteil anstecken, unter dem Limit → binnen ~1 min „Proven on this Mac"
   **ohne** Knopfdruck. Abstecken/Anstecken löst keine zweite Messung aus,
   solange `proven` steht.
6. Update-Fluss (**gegenüber dem Entwurf gedreht**, siehe 4.3): mit
   installiertem Helfer der Fassung 5 zeigt die Battery-Ansicht **weiterhin den
   vollständigen Regel-Block**; die Einstellungen zeigen zusätzlich „Newer
   helper available" mit „Update", und die Gatter-Zeile sagt „Press Check…"
   statt „prüft sich selbst". Erst ein Helfer **unter** Fassung 5 löst „Helper
   is older than this app" mit verborgenen Reglern aus.
7. Scrollleisten: Kriterium aus Abschnitt 6, beide Systemeinstellungen, alle
   drei Ansichten.
8. Kein Fenster-Springen beim Wechsel RAM ↔ Battery ↔ Energy und beim
   Umlegen des Limit-Schalters (der Owner sieht so etwas sofort).
9. Daemon bleibt leichtgewichtig: RSS < 5 MB, 0 % CPU im Leerlauf
   (`ps -o rss,pcpu -p $(pgrep -f chargehelper)` nach fünf Minuten Ruhe).

---

## 9. Entschiedene Punkte (Defaults statt Rückfragen)

- **Checks bleiben erhalten, nicht sichtbar im Alltag.** Streichen wäre
  Funktionsverlust (Owner-Bedingung); der Gatter-Check bleibt als manueller
  Nachschlag relevant (nach macOS-Updates kann sich Firmware-Verhalten
  ändern), die Schlüsselsuche dokumentiert ihren Befund und bliebe nach einem
  Firmware-Update wiederholbar.
- **Die Erklärtiefe wandert, sie verschwindet nicht:** aus den Zeilen in die
  Erklärseite. Zeilen sagen den Ist-Zustand, die Erklärseite das Warum.
- **`.never` statt `.hidden`** für die Scrollleisten, wegen des
  „Immer"-Systemsettings; Fallback nur nach gescheiterter Messung.
- **Protokollversion wird erhöht**, obwohl kein Befehl dazukommt — die
  UI-Aussage „checks by itself" muss für den installierten Helfer wahr sein.
- **Während der einmaligen Vollladung keine Auto-Prüfung** — eine bewusste
  Ausnahme wird nicht von einer Messpause unterbrochen.
- Alle englischen Strings stehen wörtlich in diesem Dokument; Abweichungen nur,
  wo eine Zeile sonst umbricht, und dann sinngleich kürzer.
