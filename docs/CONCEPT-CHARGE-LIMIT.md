# Konzept — Ladelimit (Battery-Toolkit-Ersatz)

> **Status: überholt.** Umgesetzt wurde das Gatter `CHTE` mit einem klassischen
> LaunchDaemon (`ChargeLimitInstaller`), nicht `SMAppService`, und **ohne aktives
> Entladen** — auf dem M4 wirkt kein Schlüssel für den Netzteil-Eingang (Suchbericht in
> `/Library/Application Support/Headroom/adapter-probe.json`). Maßgeblich sind der Code
> und `CONCEPT-CHARGE-UI-CLEANUP.md`; dieses Dokument bleibt als Herleitung stehen.

Detailkonzept für die Umsetzung in einer eigenen Session (Opus). Selbständig
lesbar; setzt `CONCEPT-v1.2.md` (Energie-Ansicht mit Batterie-Abschnitt) als
**vorher umgesetzt** voraus. Arbeitsauftrag und Arbeitsvereinbarungen aus
`CONCEPT-v1.2.md` Abschnitt 0 gelten unverändert. Stand: 2026-08-16.

**Was der Owner will (vollständige Anforderungsliste):**

1. Ein Ladelimit X %: darunter lädt der Mac, darüber entlädt er sich aktiv bis
   X, bei X hält er den Stand. **Ein einziger Wert**, kein oberes/unteres Paar
   wie in Battery Toolkit — sofern technisch möglich (Antwort: ja, mit einer
   kleinen, ehrlichen Einschränkung, siehe 2.2).
2. Kein „Disable Power Adapter"-Knopf — der Mechanismus wird nur intern fürs
   Entladen gebraucht (2.3).
3. Regelung über einen **Slider im Battery-Bereich** der App; Änderungen wirken
   **sofort**.
4. **Prediction**: wann wird X erreicht bei aktueller Stromversorgung (nur wenn
   der Stand darunter liegt).
5. **Charge to Full once**: kleiner Knopf, lädt einmalig auf 100 %; beim
   nächsten Ladevorgang gilt automatisch wieder X. Wird vorher abgesteckt
   (z. B. bei 90 %), erscheint ein kleines Popup: „nächstes Mal gilt wieder X".
6. **Kritisch: funktioniert im Sleep.** Zugeklappt am Netzteil darf die
   Schwelle nicht überschritten werden.

---

## 1. Rechercheergebnis — die Architektur richtet sich nach der Firmware

Quellen: Battery Toolkit (mhaeuser/BatteryToolkit), batt (charlie0129/batt),
OpenDente. Kernbefunde, auf denen dieses Konzept steht:

1. **SMC-Schreibzugriffe brauchen Root.** Jedes dieser Werkzeuge installiert
   einen privilegierten Daemon (launchd, XPC). Ohne Helfer geht es nicht.
2. **Es gibt zwei Generationen der Ladesteuerung:**
   - **Alt (M1–M3, ältere Firmware):** binäres Laden über `CH0B`/`CH0C`
     (Laden an/aus) bzw. `CHTE` auf neueren Systemen; das Werkzeug muss den
     Ladestand selbst überwachen und das Gatter aktiv umschalten. Folge: im
     Schlaf muss entweder wachgehalten (Battery Toolkit: „disables sleep while
     charging") oder vor dem Schlafen das Laden abgeschaltet werden (batt).
   - **Neu (Firmware 20xxx+, d. h. auch der M4 dieses Projekts):** die
     **Firmware verwaltet das Limit selbst**. batt schreibt Ober- und
     Untergrenze nach `bfD0`/`bfE0`, aktiviert über `bfF0` — „Apple firmware
     then decides when charging starts and stops" und „the limit continues to
     work while macOS and the batt daemon are asleep". **Keine
     Sleep-Verhinderung, keine Pre-Sleep-Hooks nötig.**
3. **Entladen über dem Limit** = Netzteil-Eingang abschalten (`CH0I` alt /
   `CHIE` neu); der Mac läuft dann trotz Kabel auf Akku. Zugeklappt ohne
   aktives Netzteil schläft ein Mac allerdings ein (Clamshell braucht Strom) —
   Entladen funktioniert also nur wach.
4. **Grenzen, die alle Werkzeuge teilen:** Ausgeschaltet am Netzteil lädt die
   Hardware auf 100 % (kein macOS, kein Daemon). Kaltstart/Reboot setzt den
   Plattformzustand zurück — der Daemon muss das Limit beim Boot neu anlegen.
5. **Signierung:** Battery Toolkit ist **nicht notarisiert** und funktioniert —
   der Präzedenzfall, dass der SMAppService-Daemon-Weg ohne bezahltes
   Developer-Programm gangbar ist.

**Konsequenz:** Headroom implementiert primär den **Firmware-verwalteten Pfad**
(`bfF0`/`bfD0`/`bfE0`) — er erfüllt die kritische Sleep-Anforderung von Natur
aus, braucht keinerlei Wachhalte-Logik und ist damit auch die
Lightweight-korrekte Lösung. Der alte Umschalt-Pfad wird **nicht** gebaut
(Anhang A erklärt, was zu tun wäre, falls je ein Alt-Gerät dazukommt); fehlen
die bf-Schlüssel, zeigt die UI das ehrlich an, statt eine zweite Engine zu
verstecken.

---

## 2. Regel-Logik

### 2.1 Zustandsmodell des Daemons

Konfiguration (persistiert): `enabled: Bool`, `limit: Int` (50…100).
Laufzeitzustand (flüchtig): `fullChargeOverride: Bool`.

| Zustand | Bedingung | Wirkung |
|---|---|---|
| **Aus** | `!enabled` | bf-Limit deaktiviert, Netzteil aktiv — Werkszustand |
| **Halten/Laden** | `enabled`, Ladung ≤ X | bf-Limit aktiv (`bfD0 = X`, `bfE0 = X − 2`); die Firmware lädt bis X und hält — auch im Schlaf |
| **Entladen** | `enabled`, Ladung > X, Netz verbunden, wach | zusätzlich Netzteil-Eingang aus (`CHIE`); bei Erreichen von X: Eingang wieder an, Firmware-Limit übernimmt |
| **Voll-Laden** | `fullChargeOverride` | bf-Limit deaktiviert → Firmware lädt normal bis 100 % |

Auslöser für Neubewertung (rein ereignisgetrieben, kein Polling):
IOPS-Notifications (Prozentänderung, Quelle Netz/Akku), System-Sleep/Wake
(`IORegisterForSystemPower`), XPC-Befehle, Daemon-Start. Zusätzlich ein
**Verifikations-Check** der drei bf-Schlüssel bei jedem Ereignis (batt macht
das periodisch; wir hängen es an die ohnehin eintreffenden Ereignisse — bei
angeschlossenem Netzteil feuern Prozent-Notifications regelmäßig genug).

### 2.2 Antwort auf die „Turn charging on below"-Frage

Die Firmware-Schnittstelle verlangt **selbst** ein Fenster (Ober- und
Untergrenze). Die UI braucht trotzdem nur **einen** Slider: die Untergrenze
wird intern fest auf **X − 2** gesetzt (batts Default). Praktisch heißt das:
der Akku steht auf X, sackt über Stunden auf X − 2 ab und wird dann kurz auf X
nachgeladen. Exakter geht es physikalisch nicht sinnvoll — ein 0-Punkte-Fenster
würde im Minutentakt Mikro-Ladezyklen erzeugen, genau das, was ein Ladelimit
dem Akku ersparen soll. Der Explanation-View sagt das in einem Satz. Battery
Toolkits zweiter Slider ist damit beantwortet: technisch existiert das Fenster,
als Bedienelement ist es überflüssig.

### 2.3 Entladen über dem Limit

Tritt ein, wenn der Slider unter den aktuellen Stand gezogen wird oder nach
einem Voll-Laden wieder angesteckt wird. Regeln:

- Nur bei verbundenem Netzteil und nur im Wachzustand. **Vor dem Einschlafen
  wird der Netzteil-Eingang wieder aktiviert** (Sleep-Notification) — sonst
  liefe der schlafende Mac auf Akku und sänke unbemerkt **unter** X. Kein
  Überschreitungsrisiko dadurch: das Firmware-Limit lässt oberhalb X ohnehin
  kein Laden zu. Nach dem Aufwachen wird neu bewertet und ggf. weiter entladen.
- Abbruch sofort bei: Abstecken, Limit-Deaktivierung, Erreichen von X,
  Daemon-Ende (siehe 5, Fail-safes).
- UI benennt die Einschränkung: „Discharging to 80 % — pauses while sleeping."
- Kein Benutzer-Knopf „Disable Power Adapter" — der Schlüssel ist reines
  Innenleben dieser einen Betriebsart.

### 2.4 Charge to Full once — Sitzungs-Zustandsmaschine

Eine „Sitzung" ist Anstecken → Abstecken. Der Override ist **flüchtig** (nicht
persistiert): ein Daemon-Neustart oder Reboot fällt sicher auf das Limit
zurück.

| Ereignis | Reaktion |
|---|---|
| Knopf gedrückt, Netz verbunden | Override an: bf-Limit deaktivieren, Firmware lädt bis 100 %; Status „Charging to full — once" |
| Knopf gedrückt, auf Akku | Override „scharf": Status „Will charge to full on next connect"; greift beim nächsten Anstecken |
| Knopf erneut gedrückt | Override abbrechen: Limit sofort wieder aktiv (steht der Akku jetzt über X, beginnt Entladen — konsistent mit 2.3) |
| 100 % erreicht, weiter angesteckt | bleibt voll (Override endet **nicht** vor dem Abstecken — wer voll lädt, will mit vollem Akku losziehen, nicht mit einem, der schon wieder Richtung X entladen wurde) |
| **Abstecken** | Override endet immer; Limit wieder aktiv. War die Ladung < 100 %: Benachrichtigung „Charged to 90 % — the 80 % limit is active again for the next charge." (konkrete Zahlen eingesetzt) |
| Abstecken im Schlaf | dasselbe, nachgeholt beim Aufwachen |

Die Benachrichtigung läuft über den vorhandenen `Notifier`
(UserNotifications) in der **App** — der Root-Daemon hat keine UI-Session. Der
Daemon meldet Zustandswechsel über die stehende XPC-Verbindung an die App
(6.2); läuft die App ausnahmsweise nicht, entfällt nur das Popup, nie die
Limit-Logik. (Headroom ist ein Immer-an-Menüleistenprogramm — der Fall ist
theoretisch, wird aber nicht verschwiegen.)

### 2.5 Sleep-Matrix — die kritische Anforderung, Fall für Fall

| Situation | Verhalten | Warum sicher |
|---|---|---|
| Lädt unter X, Mac schläft ein (zugeklappt) | Firmware lädt bis X und stoppt | Limit lebt in der Firmware, nicht im Daemon |
| Steht bei X, schläft am Netz | Firmware hält X − 2 … X | dito |
| **Wird im Schlaf angesteckt** | Firmware lädt nur bis X | Limit war schon vor dem Schlaf gesetzt; der Daemon muss nicht einmal aufwachen |
| Über X, schläft ein | Entladen pausiert (2.3), kein Laden oberhalb X | Eingang reaktiviert, Limit verbietet Laden |
| Reboot | Firmware-Zustand ist zurückgesetzt; der Daemon (LaunchDaemon, startet vor dem Login) legt das Limit sofort neu an | Lücke von Sekunden während des Boots — dokumentiert |
| **Ausgeschaltet am Netzteil** | lädt auf 100 % | prinzipbedingt (kein macOS läuft); gilt für Battery Toolkit und batt genauso — steht ehrlich im Explanation-View |

---

## 3. Prozess-Architektur

```
Headroom.app (Benutzer, wie bisher)
   │  NSXPCConnection („de.headroom.chargedaemon")
   ▼
HeadroomChargeDaemon (Root-LaunchDaemon, SMAppService.daemon)
   ├─ SMC-Schicht: Allowlist {bfF0, bfD0, bfE0, CHIE}, Write + Read-back
   ├─ Regel-Engine (Abschnitt 2), rein ereignisgetrieben
   ├─ Konfig: /Library/Application Support/Headroom/charge-limit.json (root)
   └─ os_log für jeden SMC-Write (alter Wert → neuer Wert)
```

- **Registrierung:** `SMAppService.daemon(plistName:)`; Plist unter
  `Contents/Library/LaunchDaemons/`, Binary im Bundle (`BundleProgram`).
  Freigabe durch den Benutzer einmalig in Systemeinstellungen → Anmeldeobjekte
  (die UI führt dorthin, 6.1). Battery Toolkit belegt, dass das ohne
  Notarisierung funktioniert; trotzdem ist die Registrierung mit Ad-hoc-Signatur
  **Spike 0** (7) — erst beweisen, dann bauen.
- **Daemon-Eigenschaften:** startet beim Boot (Limit gilt vor dem Login),
  `KeepAlive` für Neustart nach Crash, kein Netzwerk, keine Timer im
  Akkubetrieb — Ziel < 5 MB RSS, 0 % CPU im Leerlauf (Ereignisse statt
  Polling; das Lightweight-Kriterium gilt auch für den Helfer).
- **XPC-Protokoll, bewusst eng** (die eigentliche Sicherheitsmaßnahme):
  `getState(reply:)`, `setEnabled(Bool)`, `setLimit(Int)`,
  `setFullChargeOverride(Bool)`, `restoreDefaults()` — **kein** generischer
  SMC-Zugriff über XPC, Werte hart auf 50…100 geklemmt. Client-Prüfung nach
  bestem verfügbarem Mittel (Audit-Token, Bundle-Pfad; ohne stabile
  Signaturidentität ist mehr nicht ehrlich zu versprechen — der enge
  Befehlsumfang begrenzt den Schaden eines lokalen Angreifers auf
  „Ladeverhalten verstellen", und genau das steht so im Code-Kommentar).
- **App-Seite:** ein `ChargeLimitClient` (neue Datei) hält die Verbindung,
  spiegelt den Daemon-Zustand als `@Published`-Struct ins Modell, empfängt
  Push-Events (2.4) und liefert die Befehle für Slider/Knöpfe.

---

## 4. SMC-Schicht des Daemons

- Verbindung zu `AppleSMC` wie in `CONCEPT-v1.2.md` 5.1 (dieselben Strukturen,
  zusätzlich der Write-Selector).
- **Allowlist als einzige Wahrheit:** genau vier Schlüssel, jeder mit
  erwartetem Typ und Wertebereich. Ein Write außerhalb der Liste ist ein
  Programmierfehler und crasht im Debug-Build (assert), statt still zu
  schreiben.
- **Jeder Write:** vorher lesen (alter Wert), schreiben, **zurücklesen und
  vergleichen**; Abweichung → os_log-Fehler + Rückzug in den sicheren Zustand
  (5). Semantik und Byte-Format der Schlüssel werden vor dem ersten Write auf
  dem M4 verifiziert (7, Spike 0) — batt/gosmc sind die Referenzquellen, aber
  gemessen wird am eigenen Gerät („measure, don't assume").
- `CHIE`-Fallback: existiert der Schlüssel nicht, wird `CH0I` probiert;
  existiert keiner, gibt es die Entladen-Funktion nicht — Zeile entfällt,
  Limit-Halten funktioniert trotzdem (Ehrlichkeits-Prinzip, kein Verstecken).

## 5. Fail-safes — Reihenfolge der Sicherheit: Akku > Feature

1. **Daemon-Start (auch nach Crash/Reboot):** zuerst Netzteil-Eingang
   aktivieren (`CHIE` zurücksetzen), dann Konfig laden und Limit anlegen. Der
   Entlade-Zustand ist flüchtig und überlebt nie einen Neustart.
2. **Daemon-Ende** (Signal-Handler + `atexit`): Netzteil-Eingang aktivieren.
   Das bf-Limit bleibt bewusst stehen — es ist der gewollte Dauerzustand und
   in der Firmware gut aufgehoben.
3. **Deaktivieren des Features** (Toggle aus): `restoreDefaults()` — bf-Limit
   deaktivieren, Eingang aktivieren. **Helfer entfernen** (Settings, nicht
   Battery-Tab): erst `restoreDefaults()`, dann `SMAppService.unregister`.
4. **Read-back-Fehler oder unbekannter Firmware-Zustand:** alles auf
   Werkszustand, Feature in der UI als „Error — charging restored to default"
   mit os_log-Verweis. Nie in einem halben Zustand weitermachen.
5. **Abstecken während Entladen:** Eingang sofort aktivieren (sonst bliebe der
   Mac nach erneutem Anstecken auf Akku).

## 6. UI — alles im Batterie-Abschnitt der Energie-Ansicht

Gestaltung nach den bestehenden Regeln: Mengen neutralweiß, genau ein Amber
für Warnung, Zeilenraster und Abschnittsköpfe wie in `CONCEPT-v1.2.md` 4.3.

### 6.1 Neuer Unterabschnitt CHARGE LIMIT

| Element | Verhalten |
|---|---|
| Toggle „Limit charging" | erster Einschalt-Versuch startet den Installationsfluss: Status „Helper required" → `SMAppService.register` → bei `.requiresApproval` Inline-Hinweis + Knopf „Open Login Items settings" (`SMAppService.openSystemSettingsLoginItems()`) → „Active". Fehler werden als Text gezeigt, nicht als Alert-Kaskade |
| Slider 50–100 %, Schritt 1, Wertlabel | wirkt **sofort**: `onChange` → XPC `setLimit`, entprellt auf 150 ms (Slider-Ziehen erzeugt sonst Dutzende Writes); beim Loslassen persistiert der Daemon. Zieht man unter den aktuellen Stand, beginnt sichtbar das Entladen — genau die gewünschte Sofort-Reaktion |
| Statuszeile (eine, ersetzt sich je Zustand) | „Holding at 80 %" · „Charging to 80 % — ≈ 35 min" · „Discharging to 80 % — pauses while sleeping" · „Charging to full — once" · „Will charge to full on next connect" |
| Knopf „Charge to full once" | klein, neben der Statuszeile; während des Overrides beschriftet als „Cancel" und Statuszeile in Amber (bewusste Abweichung vom Schutzlimit = der eine Warnton) |

### 6.2 Prediction

„≈ 35 min" in der Statuszeile, nur wenn geladen wird und der Stand unter X
liegt. Rechnung in der **App** (die Werte liegen dort ohnehin sekündlich vor,
`CONCEPT-v1.2.md` 5.2): Restkapazität bis Ziel =
`(X/100 × AppleRawMaxCapacity) − AppleRawCurrentCapacity`, geteilt durch den
Ladestrom (`Amperage`), geglättet als gleitendes Mittel über 30 s — der
Momentanstrom schwankt zu stark für eine ruhige Anzeige. Anzeige gerundet auf
5 min unter einer Stunde, sonst „1 h 10 min"; unter 50 mA Ladestrom oder bei
instabilem Mittel keine Schätzung (ehrlich leer statt zappelnd falsch).
Dasselbe Verfahren, dieselbe Stelle im Code wie die „Zeit bis Aufladung" aus
der bestehenden Batterie-Sektion — eine Formel, zwei Ziele.

### 6.3 ExplanationView

Neuer Absatz: was das Limit tut, dass die **Firmware** es hält (deshalb
schlaffest), das X−2-Fenster (2.2), Entladen nur im Wachzustand, und die zwei
prinzipbedingten Grenzen: ausgeschaltet am Netz lädt die Hardware voll; beim
Boot gibt es Sekunden ohne Limit. Formuliert als Eigenschaften der Plattform,
nicht als Entschuldigungen.

## 7. Umsetzungsreihenfolge — jeder Schritt einzeln prüfbar

0. **Spike (Gate für alles):** Nur-Lese-Werkzeug listet `bfF0`/`bfD0`/`bfE0`/
   `CHIE` auf dem M4 (Existenz, Typ, aktuelle Werte) und gleicht die Semantik
   mit den batt-/gosmc-Quellen ab. Zweiter Teil: `SMAppService.daemon`-
   Registrierung eines Hello-World-Daemons mit Ad-hoc-Signatur beweisen.
   Scheitert Teil 2, ist der Fallback die einmalige Plist-Installation mit
   Admin-Dialog (osascript) — Entscheidung dann mit Befund an den Owner.
1. **Daemon-Gerüst:** Registrierung, XPC-Ping, Install-Fluss in der UI (6.1,
   noch ohne SMC). Prüfkriterium: Freigabe-Fluss auf frischem System-Zustand
   (`sfltool resetbtm` zum Zurücksetzen) durchspielbar.
2. **SMC-Schicht** mit Allowlist, Read-back, `restoreDefaults`; erster
   überwachter Write auf dem M4 mit bereitliegendem Revert (7.0-Werkzeug).
3. **Limit-Engine:** Konfig, Boot-Anwendung, IOPS-Ereignisse,
   Verifikations-Check. Prüfprotokoll (jeder Punkt am Gerät): Limit 80 bei
   Stand ~75 → stoppt bei 80; zugeklappt weiterladen → stoppt bei 80;
   **im Schlaf anstecken** → lädt nur bis 80; Reboot → Limit steht vor dem
   Login wieder (Nachweis: `pmset -g batt` / ioreg nach Wake bzw. Login).
4. **Entladen über X** inkl. Pre-Sleep-Reaktivierung (2.3). Prüfen: Slider
   unter Stand ziehen → Entladen beginnt sofort; Deckel zu → Eingang wieder
   aktiv (ioreg), kein Laden; Deckel auf → Entladen läuft weiter bis X.
5. **Charge-to-Full-Zustandsmaschine** (2.4) + Push-Event + Notifier-Popup.
   Prüfen: alle sechs Zeilen der Ereignistabelle einzeln.
6. **UI-Feinschliff:** Statuszeile, Prediction, Explanation, Settings-Zeile
   „Remove helper".
7. **Nachmessen und dokumentieren:** Daemon-RSS und -CPU (Ziel: < 5 MB, 0 %
   idle), README („needs one-time admin approval"; die Grenzen aus 2.5),
   PROJECT-STATE-Aktualisierung, CHANGELOG.

## Anhang A — falls je ein Gerät ohne bf-Schlüssel dazukommt

Der alte Pfad (nur zur Einordnung, **nicht bauen**): Laden binär über
`CHTE`/`CH0B`+`CH0C` gaten, Ladestand selbst überwachen, im Ladefenster den
Schlaf verhindern (Battery-Toolkit-Modell: Assertion, solange geladen wird)
oder vor dem Schlaf das Laden kappen (batt-Modell, verliert das
„Nachladen-im-Schlaf"). Beides steht im Widerspruch zu Lightweight und
Sleep-Anforderung — deshalb die bewusste Entscheidung, Alt-Firmware ehrlich
als „nicht unterstützt" zu zeigen, statt zwei Engines zu pflegen.

## Quellen

- github.com/mhaeuser/BatteryToolkit — Daemon-Architektur, Sleep-Verhalten
  („disables sleep while it is charging"), Shutdown-/Reboot-Grenzen, läuft
  ohne Notarisierung
- github.com/charlie0129/batt — Firmware-verwaltetes Limit über
  `bfF0`/`bfD0`/`bfE0` („works while macOS and the batt daemon are asleep"),
  X−2-Default, Laufzeit-Probing der Schlüssel, Clamshell-Einschränkung
- github.com/killerk3emstar/OpenDente — Schlüssel-Generationen
  `CH0B`/`CH0C`/`CH0I` (M1–M3) vs. `CHTE`/`CHIE` (neuere Chips)
