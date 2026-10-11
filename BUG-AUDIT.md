# Headroom – Bug-Audit und Reparaturleitfaden

**Projekt:** Ram Monitor Mac / Headroom  
**Prüfdatum:** 17.08.2026  
**Status:** Audit abgeschlossen; bis zur Erstellung dieses Dokuments wurden keine Quelldateien verändert.

Dieses Dokument ist für ein LLM gedacht, das die Fehler im Projekt nachvollziehen und anschließend beheben soll. Die Befunde sollen vor jeder Änderung am aktuellen Code verifiziert werden. Keine großflächige Neuschreibung und keine Änderungen außerhalb des Projekts.

## Prioritäten

- **P1:** Sicherheits-, Lade- oder Release-Risiko; zuerst beheben.
- **P2:** Deutlich fehlerhaftes oder unzuverlässiges Verhalten.
- **P3:** Geringeres Risiko, Qualitäts- oder Dokumentationsfehler.

## Ausgangslage und Prüfergebnis

Geprüft wurden Swift-Quellcode, Daemon, XPC-Schnittstelle, Prozessscanner, UI, Build-/Packaging-Skripte, Dokumentation und das erzeugte App-Bundle.

- Debug-Build: erfolgreich
- Release-Build: erfolgreich, aber mit Compiler-Warnung
- Strict-Concurrency-Build: erfolgreich
- Build mit `warnings-as-errors`: fehlgeschlagen
- `swift test`: keine Test-Targets vorhanden
- `build.sh`: erfolgreich
- `package.sh`: erfolgreich im nicht notarisierten/ad-hoc Pfad
- Bundle-Signatur und `Info.plist`: grundsätzlich valide
- Keine Quelldateien vor diesem Audit verändert

---

## P1-01 – Charge-Limit-Verifikation öffnet das Lade-Gate wieder

**Symptom**

Nach einer Prüfung kann das Gerät wieder laden, obwohl das konfigurierte Lade-Limit bereits erreicht ist. Der interne Zustand kann weiterhin „pausiert“ anzeigen, während das tatsächliche SMC-Gate offen ist.

**Wie der Fehler entstanden ist**

`verifyGateSemantics()` schreibt zunächst `CHTE = 1` für „geschlossen“, wartet und schreibt anschließend unabhängig vom aktuellen Lade-Limit `CHTE = 0` für „offen“. Danach wird nur der Prüfstatus gespeichert. `applyLimit()` wird nicht erneut ausgeführt. Zusätzlich liegen Verifikation und Zustandsverwaltung auf verschiedenen Dispatch-Queues, sodass eine Prüfung mit einer laufenden Regelanwendung interleagieren kann.

**Fundstellen**

- `Sources/HeadroomChargeDaemon/main.swift`, `verifyGateSemantics()`
- `Sources/HeadroomChargeDaemon/main.swift`, `applyLimit()`

**Vorschlag zur Behebung**

Die gesamte Prüfung mit dem aktuellen Ladezustand serialisieren. Nach der Messung muss in einem `defer` oder einem gemeinsamen Abschlussabschnitt immer der gewünschte Zustand erneut angewendet werden. Bei aktiviertem Limit und erreichtem Prozentwert muss das Gate geschlossen bleiben. Fehlerpfade müssen fail-safe schließen bzw. den letzten sicheren Zustand wiederherstellen.

**Akzeptanzkriterium**

Bei aktivem Limit und Akkustand über dem Limit bleibt `CHTE` nach „Check“, beim Start und bei parallelen Power-Events geschlossen.

---

## P1-02 – „Bis 100 % laden“ wird auf Akku sofort verworfen

**Symptom**

Die UI verspricht, dass „Charge to full“ auf Akku aktiviert und beim nächsten Anschließen ausgeführt werden kann. Tatsächlich wird der Override beim Aktivieren auf Akku sofort gelöscht.

**Wie der Fehler entstanden ist**

In `applyLimit()` wird `fullChargeOverride` gelöscht, sobald `externalConnected == false` ist. `setFullChargeOverride(true)` ruft direkt danach `applyLimit()` auf. Dadurch erreicht der Override nie den Zustand „auf nächsten Anschluss warten“.

**Fundstellen**

- `Sources/HeadroomChargeDaemon/main.swift`, `setFullChargeOverride()`
- `Sources/HeadroomChargeDaemon/main.swift`, Override-Zweig in `applyLimit()`
- `Sources/Headroom/NebulaView.swift`, Text und Button für „Charge to full“

**Vorschlag zur Behebung**

Den Override als persistente Absicht speichern, solange das Gerät auf Akku ist. Erst bei einem echten externen Anschluss aktiv ausführen und nach 100 % löschen. Bei Deaktivierung durch den Nutzer muss er ebenfalls gelöscht werden. Übergänge sollten anhand eines Power-State-Events getestet werden.

**Akzeptanzkriterium**

Auf Akku aktivieren → Override bleibt gespeichert → Netzteil anschließen → Ladegrenze wird temporär auf 100 % gesetzt → nach 100 % wird der normale Grenzwert wiederhergestellt.

---

## P1-03 – System- und Hintergrundprozesse sind trotz Markierung beendbar

**Symptom**

Apple-Hintergrunddienste bzw. nicht reguläre Prozesse können über Kontextmenü, Zeilenaktion oder „Alles schließen“ beendet werden. Das widerspricht der UI-Aussage, dass Systemprozesse nicht beendet werden können.

**Wie der Fehler entstanden ist**

`ProcessScanner` setzt `isSystem` für nicht beendbare Prozesse und erkannte Hintergrunddienste. `MonitorModel.canTerminate` prüft aber nur `killable` und `isProtected`, nicht `isSystem`. Die Sicherheitsprüfung wird damit nur zum Filtern der Anzeige genutzt, nicht als harte Schutzgrenze.

**Fundstellen**

- `Sources/Headroom/ProcessScanner.swift`, Zuweisung von `isSystem`
- `Sources/Headroom/MonitorModel.swift`, `canTerminate` und `terminateAll`
- `Sources/Headroom/NebulaView.swift`, Quit-Aktionen und Kontextmenü

**Vorschlag zur Behebung**

Eine zentrale, nicht umgehbare Bedingung einführen: Nur `killable && !isSystem && !isProtected` darf beendet werden. Diese Bedingung muss im Model und zusätzlich defensiv in der eigentlichen Terminierungsfunktion gelten. UI-Buttons dürfen lediglich diese zentrale Entscheidung anzeigen.

**Akzeptanzkriterium**

Ein Prozess mit `isSystem == true` kann unabhängig von Ansicht, Filter und „Alles schließen“ niemals durch die App beendet werden.

---

## P1-04 – Root-XPC-Daemon authentifiziert seine Clients nicht

**Symptom**

Jeder lokale Prozess, der den Mach-Service erreicht, kann die Ladegrenze, Aktivierung, Overrides und Wiederherstellung der Defaults aufrufen.

**Wie der Fehler entstanden ist**

Der `NSXPCListener` akzeptiert jede neue Verbindung und exportiert sofort das Service-Objekt. Es gibt keine Prüfung von Audit-Token, UID, Bundle-ID oder Code-Signatur. Da der Daemon privilegiert läuft, ist das mehr als ein gewöhnlicher UI-Fehler.

**Fundstelle**

- `Sources/HeadroomChargeDaemon/main.swift`, `listener(_:shouldAcceptNewConnection:)`

**Vorschlag zur Behebung**

Verbindungen anhand des Audit-Tokens prüfen und nur die erwartete, signierte App bzw. einen klar definierten autorisierten Client akzeptieren. Die Prüfung muss vor `resume()` erfolgen. Falls mehrere legitime Clients vorgesehen sind, deren Team-ID/Bundle-ID explizit konfigurieren und dokumentieren. Keine reine Prozessnamenprüfung verwenden.

**Akzeptanzkriterium**

Ein fremder lokaler Prozess erhält keine nutzbare XPC-Verbindung; der normale signierte Headroom-Client funktioniert weiterhin.

---

## P1-05 – Unsichere SMC-Wiederherstellung im Signal-Handler

**Symptom**

Bei SIGTERM, SIGINT oder SIGHUP kann die Wiederherstellung der SMC-Defaults blockieren, abstürzen oder gar nicht ausgeführt werden.

**Wie der Fehler entstanden ist**

Der POSIX-Signal-Handler erzeugt direkt einen `SMCWriter`, führt IOKit-/Dispatch-Arbeit aus und ruft `exit()` auf. Diese Operationen sind nicht async-signal-safe. `atexit` ist nur ein Zusatzpfad und hilft nicht bei SIGKILL, einem Crash oder einem hängenden Signal-Handler.

**Fundstelle**

- `Sources/HeadroomChargeDaemon/main.swift`, Signalregistrierung am Programmende

**Vorschlag zur Behebung**

Im Signal-Handler ausschließlich ein async-signal-sicheres Signal setzen oder ein Byte in eine Self-Pipe schreiben. Die normale Daemon-Schleife verarbeitet dieses Ereignis, führt die SMC-Wiederherstellung über die reguläre Queue aus und beendet anschließend kontrolliert. Für nicht abfangbare Fälle wie SIGKILL muss die Sicherheitsgarantie realistisch dokumentiert werden.

**Akzeptanzkriterium**

SIGTERM führt reproduzierbar zu einer abgeschlossenen Wiederherstellung; im Signal-Handler selbst findet kein SMC-, Swift- oder Queue-Zugriff statt.

---

## P1-06 – Systemprozess-Statistiken bleiben leer

**Symptom**

System- und Hintergrundprozesse erhalten keine verwertbaren RAM-/CPU-Werte und verschwinden aus der Darstellung. Besonders die CPU-Ansicht zeigt dadurch nicht zuverlässig WindowServer, kernel_task oder ähnliche Prozesse.

**Wie der Fehler entstanden ist**

`fetchTopStats()` startet macOS `top` mit `-n 0`. Auf dem geprüften System liefert dieser Aufruf nur Kopfzeilen, aber keine Prozesszeilen. Die nachfolgende Gruppierung nimmt nur Einträge mit Footprint größer als null auf.

**Fundstellen**

- `Sources/Headroom/ProcessScanner.swift`, `fetchTopStats()`
- `Sources/Headroom/ProcessScanner.swift`, Filterung nach Footprint

**Vorschlag zur Behebung**

Entweder eine positive Anzahl an Prozessen anfordern und die Ausgabe robust parsen oder eine stabilere API-/`ps`-basierte Abfrage verwenden. Keine Abhängigkeit von lokalisierten Tabellenüberschriften. Bei fehlenden Daten muss die UI „nicht verfügbar“ statt eines scheinbar vollständigen Ergebnisses anzeigen.

**Akzeptanzkriterium**

Eine Laufzeitprüfung zeigt mindestens mehrere Systemprozesse mit realistischen CPU-/RAM-Werten.

---

## P1-07 – Signierte DMG enthält die App vor der Signierung

**Symptom**

Der signierte Packaging-Pfad kann eine DMG erzeugen, deren enthaltene `.app` noch nicht mit der vorgesehenen Developer-ID signiert ist. Das Signieren der DMG selbst macht die eingebettete App nicht nachträglich gültig.

**Wie der Fehler entstanden ist**

Das Script kopiert die App zunächst in den Staging-Ordner und erzeugt daraus die DMG. Die App-Signierung erfolgt erst danach auf der lokalen Build-Kopie.

**Fundstelle**

- `package.sh`, Staging-/DMG-Erzeugung und späterer `codesign`-Aufruf

**Vorschlag zur Behebung**

Reihenfolge ändern: Build → App vollständig signieren → signierte App in Staging kopieren → DMG erzeugen → DMG signieren/notarisieren. Danach die App aus der gemounteten DMG separat mit `codesign --verify --deep --strict` prüfen.

**Akzeptanzkriterium**

Die aus der finalen DMG extrahierte App zeigt die erwartete Developer-ID-Signatur und besteht der Strict-Verification-Check.

---

## P2-01 – Helper-Update und Fehlerzustand des Clients sind inkonsistent

**Symptom**

Bei einem Verbindungsfehler wird ein veralteter Helper nicht zuverlässig als Update-Fall erkannt. Zusätzlich kann die UI dauerhaft „Checking…“ anzeigen.

**Wie der Fehler entstanden ist**

Der Fehlerpfad setzt `connected = false`, bevor `needsUpdate` geprüft wird. Die Eigenschaft liefert dann zwangsläufig `false`. In `verifyGate()` wird `checking = true` gesetzt; wenn der Callback wegen Verbindungsfehlern nicht erreicht wird, fehlt ein gemeinsamer Abschluss-/Fehlerpfad.

**Fundstelle**

- `Sources/Headroom/ChargeLimitClient.swift`, Verbindungsfehlerbehandlung
- `Sources/Headroom/ChargeLimitClient.swift`, `verifyGate()`

**Vorschlag zur Behebung**

Vor dem Zurücksetzen des Verbindungsstatus den letzten bekannten Versionsstatus sichern. Für jede Anfrage einen garantierten Completion-Pfad mit Erfolg, Fehler und Timeout verwenden; dort `checking` immer zurücksetzen.

**Akzeptanzkriterium**

Verbindungsfehler führen innerhalb eines definierten Timeouts zu einer sichtbaren Fehlermeldung und niemals zu einem dauerhaft blockierten Prüfstatus.

---

## P2-02 – Race Condition beim Speichern der Charge-Limit-Konfiguration

**Symptom**

Eine neue Einstellung kann nach einer laufenden Verifikation wieder verschwinden oder durch einen älteren Zustand überschrieben werden.

**Wie der Fehler entstanden ist**

Die Verifikation schreibt `lastCheck` und speichert die Konfiguration auf ihrer eigenen Queue. Andere XPC-Setter verändern den Zustand auf der State-Queue. Die Datei wird zwar atomar geschrieben, aber ein veralteter Snapshot kann den neueren vollständigen Zustand ersetzen.

**Fundstellen**

- `Sources/HeadroomChargeDaemon/main.swift`, `record()`
- `Sources/HeadroomChargeDaemon/main.swift`, XPC-Setter und State-Queue

**Vorschlag zur Behebung**

Alle Mutationen und Persistierungen über eine einzige State-Queue führen. Für längere SMC-Prüfungen nur Messdaten zurückgeben und das Ergebnis anschließend innerhalb der State-Queue gegen den aktuellen Zustand anwenden.

**Akzeptanzkriterium**

Eine parallel während der Verifikation gesetzte Grenze/Aktivierung bleibt erhalten und wird nicht von einem alten Snapshot überschrieben.

---

## P2-03 – PID-Wiederverwendung kann falsche Prozesse anzeigen oder beenden

**Symptom**

Ein neu gestarteter Prozess kann unter dem Namen bzw. der Gruppe eines früheren Prozesses erscheinen. Eine verzögert geklickte Benachrichtigungsaktion kann nach PID-Recycling einen fremden Prozess beenden.

**Wie der Fehler entstanden ist**

Caches und Benachrichtigungsaktionen verwenden PID allein als Identität. Ein PID wird erst entfernt, wenn es in einem Snapshot fehlt. Wird es schnell wiederverwendet, kann der alte Cacheeintrag bestehen bleiben.

**Fundstellen**

- `Sources/Headroom/ProcessScanner.swift`, PID-basierte Gruppen-/Namens-Caches
- `Sources/Headroom/Notifier.swift`, verzögerte Terminate-Aktion

**Vorschlag zur Behebung**

Zusätzlich zur PID eine Prozessstartzeit und möglichst Executable-/Bundle-Identität speichern. Vor jeder Terminierung muss die Identität erneut geprüft werden. Bei fehlender Übereinstimmung Benachrichtigung verwerfen und keinen Prozess beenden.

**Akzeptanzkriterium**

Eine alte Benachrichtigung kann nach PID-Recycling keinen neuen, anders identifizierten Prozess terminieren.

---

## P2-04 – „Alles schließen“ verliert Verlauf und Messdaten

**Symptom**

Beim Auslösen von „Close Everything“ können die letzten System-, Timeline- und Leak-Radar-Daten verloren gehen.

**Wie der Fehler entstanden ist**

`CloseEverything` beendet die App direkt über `NSApp.terminate(nil)`. Der normale `MonitorModel.quit()`-Pfad, der Verlauf, Recorder und Radar flushen würde, wird umgangen.

**Fundstellen**

- `Sources/Headroom/CloseEverything.swift`, direkter App-Abbruch
- `Sources/Headroom/MonitorModel.swift`, regulärer Shutdown-Pfad

**Vorschlag zur Behebung**

Einen gemeinsamen Shutdown-Coordinator verwenden. Erst alle Persistierungen und Flushes abschließen, danach den Prozess beenden. Doppelte Shutdown-Aufrufe müssen idempotent sein.

**Akzeptanzkriterium**

Nach „Alles schließen“ sind die bis zum Auslösen vorhandenen Messdaten in den erwarteten Dateien vorhanden.

---

## P2-05 – Adapter-Key-Probe meldet auf Akku einen falschen Treffer

**Symptom**

Wenn das Gerät bereits auf Akku läuft, kann der erste getestete Adapter-Key als Treffer gemeldet werden, obwohl die Änderung den Zustand nicht verursacht hat.

**Wie der Fehler entstanden ist**

Die Probe prüft den Vorher-Zustand nicht als Voraussetzung. `externalConnected == false` während der Messung reicht aktuell als Trefferbedingung aus.

**Fundstelle**

- `Sources/HeadroomChargeDaemon/main.swift`, `probeAdapterKeys()`

**Vorschlag zur Behebung**

Vor dem Test zwingend `externalConnected == true` und einen passenden Ausgangszustand verlangen. Wenn das Gerät schon auf Akku läuft, Probe mit „nicht testbar“ abbrechen. SMC-Werte in jedem Fehlerpfad per `defer` wiederherstellen.

**Akzeptanzkriterium**

Auf Akku gibt es keinen „Treffer“; die UI erhält stattdessen einen klaren Status „Test benötigt Netzanschluss“.

---

## P2-06 – Charge-Limit-Implementierung bleibt hinter der dokumentierten Architektur zurück

**Symptom**

Dokumentation und UI vermitteln teilweise ein vollständiges, firmwarebasiertes Charge-Limit mit Sleep-/Boot-Verhalten. Der aktuelle Code steuert im Wesentlichen nur das `CHTE`-Gate; aktives Entladen, vollständige Firmware-Key-Nutzung und zuverlässiger Start vor der Anmeldung fehlen.

**Wie der Befund entstanden ist**

Das Konzept beschreibt `bfF0`, `bfD0`, `bfE0`, Sleep-Erhaltung und `CHIE`. Der produktive Pfad nutzt hauptsächlich `CHTE`; der Installer aktiviert den Daemon nicht dauerhaft bei Boot/Login. Das ist mindestens eine nicht erfüllte Produktanforderung und kann als Bug gelten, wenn das Feature bereits als vollständig beworben wird.

**Fundstellen**

- `docs/CONCEPT-CHARGE-LIMIT.md`, erwartete Firmware-Architektur
- `Sources/HeadroomChargeDaemon/SMCWriter.swift`, aktuell verwendete Keys
- `Sources/HeadroomChargeDaemon/ChargeLimitInstaller.swift`, Launchd-Konfiguration
- `Sources/HeadroomChargeDaemon/main.swift`, Sleep-Verhalten

**Vorschlag zur Behebung**

Entweder die dokumentierte Firmware-/Sleep-/Boot-Architektur vollständig implementieren oder UI, README und Konzept ausdrücklich als experimentellen Zwischenstand kennzeichnen. Für die finale Lösung müssen Start, Crash-Recovery, Sleep/Wake und Reboot als eigene Szenarien spezifiziert und getestet werden.

**Akzeptanzkriterium**

Dokumentation, UI und tatsächliches Verhalten stimmen für Limit, Sleep, Wake, Reboot und 100-%-Override überein.

---

## P3-01 – Nicht verfügbare Sensoren werden als `0` angezeigt

**Symptom**

Auf Geräten ohne Batterie oder ohne verfügbare Leistungsdaten erscheinen Werte wie `0 %` oder `0.0 W`, obwohl die Hardware den Wert nicht liefert.

**Wie der Fehler entstanden ist**

Die UI verwendet bei optionalen Werten `?? 0`, statt den Availability-Status zu berücksichtigen.

**Fundstellen**

- `Sources/Headroom/NebulaView.swift`, Batterie-/Energie-Header
- `Sources/Headroom/MonitorModel.swift`, Availability-Felder

**Vorschlag zur Behebung**

Optionalwerte und Availability gemeinsam rendern. Bei fehlender Hardware „nicht verfügbar“ bzw. einen neutralen Platzhalter darstellen, niemals einen Messwert `0` vortäuschen.

**Akzeptanzkriterium**

Auf einem Desktop-Mac ohne Batterie und auf einem System ohne Power-Controller wird kein falscher Nullwert angezeigt.

---

## P3-02 – Unsicherer generischer `sysctl`-Pointer

**Symptom**

Der Release-Build erzeugt eine Warnung; mit `warnings-as-errors` schlägt der Build fehl.

**Wie der Fehler entstanden ist**

`sysctlValue<T>` übergibt einen Pointer auf einen beliebigen generischen Swift-Typ an `sysctlbyname`. Der Typ kann Referenzen oder eine unerwartete Speicherrepräsentation enthalten.

**Fundstelle**

- `Sources/Headroom/MemorySampler.swift`, `sysctlValue<T>()`

**Vorschlag zur Behebung**

Konkrete, typisierte Hilfsfunktionen für die tatsächlich verwendeten Integer-/Struct-Werte verwenden oder einen kontrollierten Byte-Buffer mit expliziter Länge und anschließender Dekodierung. Danach Release mit `-warnings-as-errors` ausführen.

**Akzeptanzkriterium**

Der Release-Build ist ohne Warnungen erfolgreich.

---

## P3-03 – Veraltete Dokumentation und fehleranfällige Icon-Erzeugung

**Symptom**

README und Konzept nennen teilweise einen Stand ohne Daemon, fünf Modi oder andere Messintervalle. Außerdem kann eine Änderung an `assets/icon.png` beim Build unbemerkt bleiben, weil nur die Generator-Datei und das fertige Icon verglichen werden.

**Wie der Fehler entstanden ist**

Nach der Einführung des Charge-Limit-Daemons wurden Dokumentation und Build-Abhängigkeiten nicht vollständig aktualisiert.

**Fundstellen**

- `README.md`, Architektur, Modi und Intervalle
- `build.sh`, Icon-Generierung
- `assets/MakeIcon.swift`, Eingabedatei `icon.png`

**Vorschlag zur Behebung**

README und Konzept gegen den aktuellen Code aktualisieren. In `build.sh` auch `assets/icon.png` als Eingabe berücksichtigen und das `.icns` neu erzeugen, wenn entweder Generator oder Quelldatei neuer ist.

**Akzeptanzkriterium**

Dokumentation beschreibt den aktuellen Funktionsumfang; eine Änderung von `icon.png` ist nach einem normalen Build im Bundle sichtbar.

---

## Nicht als Fehler weiterverfolgen

Die folgenden zunächst möglichen Verdachtsmomente wurden bei der Prüfung nicht bestätigt und sollten nicht ohne neue Evidenz umgebaut werden:

- Kein PowerWatch-/State-Queue-Deadlock: Die verwendeten Queues sind getrennt.
- Die `NSNumber`-Konvertierung im Battery-Sampler funktioniert auf dem geprüften System.
- Die Umrechnung der Mach-/rusage-Zeitwerte ist plausibel und wurde nicht als Fehler bestätigt.

## Empfohlene Reihenfolge für ein reparierendes LLM

1. P1-01 bis P1-05 beheben und mit Unit-/Integrationstests absichern.
2. P1-06 und P1-07 im realen macOS-Lauf sowie mit final signierter DMG verifizieren.
3. P2-01 bis P2-05 beheben und Race-/PID-/Shutdown-Szenarien testen.
4. Entscheidung zu P2-06 treffen: vollständig implementieren oder Produktversprechen zurückstufen.
5. P3-Befunde beheben und anschließend den Release-Build mit `warnings-as-errors` ausführen.

## Abschlussprüfung nach Änderungen

```text
swift build -c debug
swift build -c release
swift build -c release -Xswiftc -warnings-as-errors
swift build -c debug -Xswiftc -strict-concurrency=complete
swift test
./build.sh
./package.sh
```

Zusätzlich prüfen:

- XPC-Verbindung eines nicht autorisierten Prozesses wird abgewiesen.
- Charge-Limit bleibt nach Check, Wake, Reboot und parallelen Power-Events korrekt.
- Systemprozesse können aus keiner UI-Aktion heraus beendet werden.
- Die aus der DMG extrahierte App besitzt die erwartete Signatur.
- Keine optionalen Sensorwerte werden als falsche Nullwerte angezeigt.
