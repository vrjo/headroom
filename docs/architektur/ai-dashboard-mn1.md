# M-N1 – Detailkonzept Fernabfrage per SSH (2026-11-16)

Risiko **hoch (Sicherheit)**: Headroom startet einen Prozess (`ssh`) und liest Daten aus der Ferne.
Gilt zusammen mit `CONCEPT-HEADROOM-NETZ.md` (§2, §3 Nutzerentscheid 3, §5 Pflichttests) und `ai-dashboard.md` M-N1.
Geklärt wird hier nur, was dort offen war. Entscheidungen **[E]**, Offenes **[O]**.

## 0. Fakten am Gerät (geprüft 2026-11-16)

- `~/.ssh/config` hat `Host mbp` (`HostName macbook-pro-von-admin`, `User admin`, `ControlMaster auto`,
  `ControlPath ~/.ssh/cm-%C`, `ControlPersist 10m`) und `Host hermes-server` (kein Mac, kein Headroom).
- `ssh -o BatchMode=yes -o ConnectTimeout=3 mbp …` läuft ohne Rückfrage (macOS 27.2.1, arm64).
- Auf `mbp` liegt **kein** `/Applications/Headroom.app`. Ohne Installation endet die Abfrage mit Exit 127.
  Die Installation (scp + Starten) ist ein **eigener Schritt mit ausdrücklichem Ja des Nutzers** (siehe §9).
- Im Code vorhanden: `AgentHostSection` (`isLocal`, Punkte, Watt, `report`) und `AgentsDashboard(sections:)`
  nehmen schon mehrere Abschnitte; `QueryState.response`, `QueryClient`, `QueryProtocol` (Format V1);
  Menüleiste: eigene Items `dotsItem`, `wattsItem`, `temperatureItem`, `aiItem` (`MenuBarController`).

## 1. Bausteine und Dateien

| Datei (Ziel) | Inhalt |
|---|---|
| `HeadroomQueryCore/QueryDecode.swift` (neu) | **Reines** Prüfen einer Fernantwort: Bytes → `RemoteSnapshot?` (kein AppKit, kein Process). Hier liegen alle Grenzen (§4). |
| `HeadroomQueryCore/QueryProtocol.swift` (ändern) | Format-Erweiterung (§3): neue **optionale** Felder, `v` bleibt 1. |
| `Headroom/RemoteHostList.swift` (neu) | Hosts aus `~/.ssh/config` lesen, Alias prüfen (§2). Rein, testbar mit Textvorlage. |
| `Headroom/SSHRunner.swift` (neu) | Ein `ssh`-Aufruf als `Process`: feste Argumentliste, Frist, Lesegrenze, aufräumen (§2, §5). Hinter Protokoll `RemoteTransport`, damit Tests ohne ssh laufen. |
| `Headroom/RemoteMonitor.swift` (neu) | Zustand je Host, Takt, Fehlerzählung, Grau-Regel (§5). Hauptfaden-Besitzer. |
| `Headroom/RemoteMenuBar.swift` (neu) | Zeichnen der Fern-Gruppe (Punkte + Watt) und Tooltip (§6). |
| `AgentsView.swift`, `MonitorModel.swift`, `SettingsView.swift`, `MenuBarController.swift` | Anschluss: Reiter + Abschnitte (§7), Settings → Remote (§8), Items (§6). |

Kein neuer Netzwerk-Port, keine neue Abhängigkeit, kein Fernschreiben: über SSH läuft **nur** `headroom-query`.

## 2. SSH-Aufruf (Kern der Sicherheit)

**[E1] Hosts.** Nur literale `Host`-Aliase aus `~/.ssh/config` (keine Muster mit `* ? !`, kein `Match`). `Include`-Zeilen werden
**gelesen** (Review 4; NETZ §5 „Host nur aus der Liste in ~/.ssh/config“): nur Pfade unter `~/.ssh` (relativ dazu aufgelöst, `*`-Glob
erlaubt, kein `..`, kein Symlink hinaus), Tiefe ≤ 3, jede Datei ≤ 256 KB und im Besitz des Nutzers; sonst übersprungen.
Gelesen werden nur `Host`/`Include`-Zeilen, nie Optionen. Ein Alias gilt nur, wenn er
`^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$` erfüllt. Damit kann kein Alias mit `-`, Leerzeichen, `;`, `$`, Anführungszeichen oder
`-o…` je an `ssh` gelangen. Die Prüfung steht im `RemoteHostList` **und** nochmals im `SSHRunner` (zwei Türen).

**[E2] Kein freies Eintragsfeld** (Review 4, vormals „Add host“): Hosts kommen **nur** aus der Config-Liste (E1). Gespeichert wird
nur die Liste der **aktivierten Aliase** (UserDefaults `remoteHosts`, Array von Strings; beim Lesen erneut gegen die Regex,
gegen `maxHosts = 3` **und gegen die aktuelle Config-Liste** geprüft – ein manipuliertes Defaults-File darf nichts durchschleusen,
ein nicht mehr aufgeführter Alias wird verworfen).

**[E3] Aufruf.** `Process` mit `executableURL = /usr/bin/ssh` (fest, nicht per PATH) und **Argumentliste als Array**,
nie als Shell-String. Reihenfolge fest:

```
-T -o BatchMode=yes -o ConnectTimeout=3 -o ServerAliveInterval=2 -o ServerAliveCountMax=2
-o StrictHostKeyChecking=yes -o UpdateHostKeys=no -o LogLevel=ERROR
-o ClearAllForwardings=yes -o ForwardAgent=no -o ForwardX11=no
-o PermitLocalCommand=no -o RequestTTY=no
-o ControlMaster=auto -o ControlPersist=10m -o ControlPath=<eigener Pfad, §2 E4>
-- <alias> <fester Fernbefehl>
```

- `--` steht **vor** dem Alias: selbst ein fehlerhaft durchgerutschter Alias würde nicht als Option gelesen.
- `StrictHostKeyChecking=yes` + `BatchMode`: unbekannter/geänderter Hostschlüssel → ssh scheitert (Exit 255), **nie** eine
  stille Annahme, nie eine Rückfrage. Der Hinweis in Settings sagt dann „Run `ssh <alias>` once in Terminal to trust this Mac“.
- Das ssh-eigene `~/.ssh/config` bleibt in Kraft (Schlüssel, `HostName`, `ProxyJump`); die Kommandozeilenoptionen oben
  gewinnen gegen die Datei, wo sie sich überschneiden (bei ssh gilt der erste gesetzte Wert).
  **Vertrauensgrenze (Review 13):** Die Config des Nutzers ist **vertrauenswürdig**. Was sie ausführt (`ProxyCommand`,
  `Match exec`, `KnownHostsCommand`, `IdentityAgent`), läuft bei **jeder** Abfrage mit; `PermitLocalCommand=no` sperrt nur
  `LocalCommand`. Das gehört in den Hinweis unter Settings → Remote („Headroom runs `ssh <host>` with your ssh config“).
- Umgebung des Kindprozesses: **nur** `PATH=/usr/bin:/bin`, `HOME`, `SSH_AUTH_SOCK` (falls gesetzt), `LANG=C`.
  Kein `SSH_ASKPASS`, kein `DISPLAY`, nichts anderes aus dem Vater (kein Weiterreichen von `ANTHROPIC_*` u. Ä.).
- stdin = `/dev/null`; stdout = Pipe (gelesen bis `maxResponseBytes + 1`); stderr = Pipe, **gleichzeitig** mit stdout gelesen
  (Review 2: sonst blockiert ssh bei > 64 KB stderr und jede Abfrage endet als Frist – ein böswilliger Fernrechner könnte das
  erzwingen). Bis 4 KB werden behalten, alles darüber wird gelesen und **verworfen**. stderr wird **nur nach Exit-Code**
  ausgewertet, nie angezeigt, nie geloggt (Pfade/Namen könnten drinstehen).

**[E4] Eigener ControlPath.** `~/.ssh/hr-%C` (ssh expandiert `~` und `%C` selbst; `%C` = 40 Hex-Zeichen). ssh bindet den Master
zuerst unter `<ControlPath>.<16 Zufallszeichen>` (+17 Byte). Länge also `len(home) + 9 + 40 + 17 ≤ 103`; das gilt bis zu einem
Heimordner von 37 Zeichen (Review 1: der frühere Name `headroom-cm-` hätte bei 30 Zeichen 105 ergeben, ssh hätte das Multiplexing
still abgeschaltet). Der Test rechnet **mit** den 17 Byte und prüft Heimordner bis 30 Zeichen. Wird der Pfad dennoch zu lang
(Heimordner > 37), nimmt der Runner `-o ControlMaster=no -o ControlPath=none` (jede Abfrage ein voller Handshake) und Settings
zeigt „connection reuse off (home folder path too long)“. Eigener Pfad, damit Headroom nicht von der Config des Nutzers abhängt
(Host ohne `ControlMaster` würde sonst bei jeder Abfrage neu verhandeln – teuer) und keinen fremden Master mit anderen Optionen
erbt. Der Master läuft dann bis zu 10 min im Hintergrund, **das ist der gewollte, einzige** langlebige ssh-Prozess je Host.
Beim Beenden von Headroom ruft `RemoteMonitor.shutdown()` (als **Letztes**, nach dem Sichern des Verlaufs) für jeden Host, für den **diese Instanz** eine Abfrage mit Verbindungs-Wiederverwendung gestartet hat (Merker), `ssh -o ControlPath=… -O exit -- <alias>` mit 2 s Frist (best
effort, kein Warten darüber hinaus). Existiert `~/.ssh` nicht, **gehört es nicht dem Nutzer** (`st_uid != getuid()`) oder ist es für
andere schreibbar (`mode & 0o022 != 0`) → Fernabfrage dieses Hosts bleibt aus, Hinweis „~/.ssh must be yours and not writable by
others“ (gleiche Ordnerregel wie M-C1).

**[E5] Fernbefehl.** Eine feste Zeichenkette, vom Code gebaut aus Konstanten und Ziffern, **nie** aus Nutzer-, Fern- oder
Defaults-Eingaben außer dem Pfad (E6):

```
'<pfad>' --agents      (--agents nur wenn verlangt; **kein** --since in M-N1, siehe E8)
```

Der Fernpfad steht in einfachen Anführungszeichen (`'…'`), und er muss `^/[A-Za-z0-9._/ +-]{1,200}$` erfüllen **und**
keine `..`-Teile haben. **[E6]** Default `/Applications/Headroom.app/Contents/MacOS/headroom-query`; je Host in Settings
änderbar (Feld „Path on that Mac“, gleiche Prüfung; ungültig → Feld rot, nicht speicherbar, Standardpfad bleibt). Ein
Pfad mit `'`, `;`, `$`, `` ` ``, `\`, Zeilenumbruch ist dadurch nicht darstellbar (das Hochkomma ist nicht erlaubt).
**Zwei Türen wie beim Alias (Review 5):** Die Regel wird nach dem Lesen aus UserDefaults (`remoteHostPaths`, Alias → Pfad)
**und** im `SSHRunner` unmittelbar vor dem Bau des Fernbefehls geprüft; bei Verstoß gilt der Standardpfad bzw. die Abfrage
unterbleibt mit `failed`. Test „manipulierte Defaults“ (siehe §10A).
Ein späteres `--since` (M-W1/M-L2) darf nur als `Int64 ≥ 0`, also nur Ziffern, angehängt werden.

## 3. Format und Zeit

**[E7] V1 wird ergänzt, nicht gebrochen** (`v` bleibt 1; alte Server liefern die neuen Felder nicht → `nil`):

- `system.gpuPct` (0–100, Anteil der Maschine, `nil` ohne GPU-Wert), `system.dcInWatts` (Netzteil, `nil` am Desktop/ohne Wert).
  Gründe: Nutzerentscheid 3 braucht Rechenpunkt = `max(cpu, gpu)` und Watt zweizeilig (Netz oben, System unten).
- je Agent `model` (nur Alias `opus|sonnet|haiku|fable`, sonst `null`), `effort` (nur `low|medium|high|xhigh|max`, sonst
  `null`), `subagents` (Anzahl laufender, `Int`). **Nie** `description`, nie Subagent-Namen (E21 gilt weiter).
  Das ist O11: ja, aber nur die drei Felder, weil das Dashboard-Chat-Kopf („Opus · high · 3 agents“) sie zeigt.
- Temperatur: **nicht** in M-N1 (Fern-Temperatur fehlt in der Fern-Gruppe; Settings-Schalter „Chip temperature“ bleibt lokal).
  Eigenes Folgethema M-L2/M-N2, damit der Meilenstein klein bleibt.
- Golden-Tests des Encoders und Server-Tests werden angepasst; `QueryDecode` liest fehlende Felder als `nil`.

**[E8] Zeit.** Die Fernuhr wird **nie** für Anzeige oder Logik benutzt. `at` ist nur Information: Abweichung
`|at − jetzt| > 3600` → kleiner Hinweis „clock differs“ im Tooltip, sonst keine Folge. Alles Zeitliche (Alter, „grau nach
2 Abfragen“, Verlauf) richtet sich nach der **Empfangszeit** (`Date()` beim Eintreffen). Es gibt in M-N1 **keinen**
Fern-Verlauf (`history` = null, Format ändert sich nicht): O10 wird so erledigt – `--since` wird in M-N1 **nicht
gesendet**. Die Prüf-Konstante `since` bleibt im Client/Server für M-W1/M-L2 bestehen (kein Rückbau).

## 4. Prüfen der Fernantwort (`QueryDecode`) – alles ist Angreifereingabe

Die Antwort kommt aus einem anderen Rechner (kompromittiert oder kaputt denkbar). Regeln, in fester Reihenfolge, jede
Verletzung → `nil` plus Grund (`RemoteFailure.badResponse`), **nie** Absturz, **nie** Rohtext in der Oberfläche:

1. Größe: gelesen werden höchstens `maxResponseBytes + 1`; mehr → verwerfen (und `ssh` beenden, nicht weiterlesen).
2. Genau **eine** Zeile (kein `\n` vor dem Ende, kein zweites Objekt); leer → verwerfen.
3. Tiefe: Schachtelungstiefe außerhalb von Strings ≤ 64 (nicht die Klammerzählung von `QueryRequest.parse`, die alle Klammern zählt; Karten-Abweichung 2), dann `JSONSerialization`; Wurzel muss ein Objekt sein.
4. `error`-Antwort (`{"error":…,"v":1}`) → eigener Fehlerzweig mit dem Code als **Enum** (unbekannter Code → `unknown`).
   `headroom-query` schreibt sie mit **Exit 1** auf stdout (`QueryClient.swift`); darum wird stdout bei Exit **0 und 1**
   dekodiert (Review 12), bei jedem anderen Exit-Code nie.
5. `v == 1` (Ganzzahl, kein Bool/Float); sonst `badVersion` (Hinweis „update Headroom on that Mac“, nicht „kaputt“).
6. Zahlen: nur endliche, nicht negative Zahlen in plausiblen Bereichen, sonst Feld → `nil` (nicht ganze Antwort):
   `cpuPct` 0…(cores × 100 × 1,05), `gpuPct`/Anteile 0…100, `ram*`/`swapUsed` ≤ 2^50, `cores` 1…1024, `pressure` ∈ {1, 2, 4} (Draht = `PressureLevel.rawValue`: normal 1,
   warning 2, critical 4; 0, 3 und alles andere → `nil`; Karten-Review Befund 1),
   `watts`/`dcInWatts` 0…2 000, `procs` 0…100 000, `subagents` 0…10 000.
7. Texte (`host`, `project`, `chat`, `app.name`, `tool`, `status`, `os`): Typ muss String sein; **Steuerzeichen,
   Zeilenumbrüche, Bidi-/Zero-Width-Zeichen** werden entfernt (gleiche Funktion wie `AgentText.clean`
   (`AgentSessions.swift:13`), nach `HeadroomQueryCore` verschoben, damit Client und App sie teilen). Review 6, Änderungen daran:
   `maxLength` wird **Parameter** (heute fest 60; hier 80, `host` 40); zusätzlich werden Zl/Zp (U+2028/U+2029) entfernt;
   gekürzt wird nach Graphem-Cluster **und zusätzlich nach Unicode-Scalars (≤ 4 × maxLength)**, damit ein Zeichen mit
   tausenden Kombinationszeichen nicht durchkommt. Lokal bleibt es bei 60 (bestehende Tests unverändert grün);
   `tool` nur aus `claude|codex|agy`, sonst Zeile verworfen; `status` nur `busy|waiting|idle`, sonst `nil`.
8. Mengen: höchstens `maxAgents` (200) Agenten, 200 Apps; Rest verworfen. Doppelte Zeilen sind erlaubt (kein Schlüssel,
   keine Annahme über Eindeutigkeit; die Anzeige-ID wird lokal aus dem Index + Host gebildet, **nie** aus Fern-Text).
9. Unbekannte Zusatzfelder werden ignoriert (Vorwärtsverträglichkeit), `history`/`projectHistory` werden nicht gelesen.

Ergebnis: `RemoteSnapshot` (eigener Wert-Typ, **Strings schon bereinigt**), Empfangszeit lokal gesetzt. Nur dieser Typ
erreicht die Oberfläche.

## 5. Takt, Zustand, Fehler (`RemoteMonitor`)

- **Ein** Timer (`DispatchSourceTimer` auf einer Hintergrund-Queue, `leeway` 5 s), kein Timer je Host. Je Tick höchstens
  **eine** laufende Abfrage je Host; läuft noch eine, wird der Tick für diesen Host übersprungen (kein Stau).
- Takt: Fern-Gruppe sichtbar, Dashboard zu: alle **15 s**, ohne `--agents`. Dashboard offen: alle **5 s**, mit `--agents`
  (der Fernrechner misst Agenten im Takt seines Bedarfs, `agentsDemandWindow` 30 s – häufigeres Abfragen liefert dort nur
  frischere Systemwerte, kostet wenig). **Entscheidung:** 5 s statt der 3 s aus NETZ §3 (Review 14), weil der Fernrechner seine
  Agenten höchstens im 3-s-Takt misst und jede Abfrage einen ssh-Aufruf kostet; Messwert in `messung-mn1.md`, ändern erlaubt. Weder Item noch Dashboard für den Host aktiv → **keine** Abfrage (Host aus ⇒ Ruhe).
- **Frist 5 s je Abfrage** (`QueryLimits.clientTimeout`): danach `terminate()`, nach weiteren 1 s `SIGKILL`; der Prozess
  wird **immer** eingesammelt (kein Zombie). **Review 3:** kein `waitUntilExit` plus späteres `kill(pid)`; stattdessen
  `terminationHandler`, und `SIGKILL` nur unter einem Lock, solange der Zustand „noch nicht eingesammelt“ gilt (sonst könnte
  eine wiederverwendete PID einen fremden Prozess treffen). stdout und stderr werden **gleichzeitig** gelesen (E3); Pipes
  werden immer geschlossen.
- Ausgang → Zustand (Enum `RemoteStatus`): `ok` · `unknown` (noch keine Antwort) · `stale` (1 Fehlschlag, alte Werte
  stehen weiter) · `offline` (≥ 2 Fehlschläge in Folge → Punkte grau, Watt „—“). Der nächste Erfolg setzt sofort `ok`.
- Fehlerursache aus Exit-Code (nicht aus stderr): 0 mit gültiger Antwort → ok; 0 mit ungültiger → `badResponse`;
  3 → `notRunning` („Headroom is not running on <host>“); 127 → `notInstalled` („headroom-query not found – check the
  path“); 255 → `unreachable` („Can’t reach <host>“, plus Trust-Hinweis aus E3, wenn die erste Abfrage nie gelang);
  Frist → `timeout`; sonst `failed`. Settings → Remote zeigt je Host Status und Ursache (O-Hinweis aus M-C1).
- App-Ruhe: bei Schlaf **und** Bildschirmsperre/-schlaf kein Abfragen (`NSWorkspace.willSleepNotification`,
  `screensDidSleepNotification` und die verteilte Benachrichtigung `com.apple.screenIsLocked` halten den Timer an;
  Gegenstücke und Aufwachen lösen einen sofortigen Tick aus; Review 14). Kein Netzwerk-Zugriff, wenn die Fern-Gruppe aus ist.

## 6. Menüleiste: Fern-Gruppe

- **[E9] Ein `NSStatusItem` je aktiviertem Host**, Bild = Punkte + Watt in **einem** Bild
  (NETZ Nutzerentscheid 3, Absatz „Jede Gruppe ist ein NSStatusItem“). Das ersetzt die zwei Namen `…remote.dots/.watts`
  aus dem Plan; die lokale Gruppe bleibt unverändert (zwei Items). **Review 7:** macOS setzt neue Items **links** ein und die
  Positionen hängen an fester Erzeugungsreihenfolge (`MenuBarController.swift` ab Z. 40 und Z. 122: sonst Layout-Rekursion).
  Darum werden **beim Start genau drei Fern-Item-Plätze** (`Headroom.remote.0…2`, nach Platz, **nicht** nach Alias) **vor** den
  lokalen Items angelegt (so liegen sie rechts davon) und danach nur ein-/ausgeblendet (`setItem(visible:)`), nie dynamisch
  erzeugt oder entfernt. Welcher Alias auf welchem Platz sitzt, folgt der Reihenfolge der aktivierten Aliase.
  **Karten-Review Befund 5:** AppKit merkt Lage **und** Sichtbarkeit nach Erzeugungsindex (`com.headroom.app`:
  `NSStatusItem Preferred Position Item-<n>`, `NSStatusItem VisibleCC Item-<n>`). Fern-Plätze zuerst heißt: sie erben
  Lage/Sichtbarkeit der bisherigen lokalen Items, die lokalen die fremder Indizes. **[E] Nutzer entschied: Fern-Gruppe
  rechts von Headroom (Fern zuerst).** Das einmalige Zurücksetzen der gemerkten Lage lokaler Items ist akzeptiert und wird
  vorab angekündigt („Items danach mit Cmd-Ziehen neu ordnen“, Gerätetest und Übergabe).
  Zeichnen über neue Funktion in `RemoteMenuBar.swift`, **kein** Eingriff in `StatusDot`/`WattsImage`-Cache-Regeln: die
  Punkte nutzen `StatusDot.image(for:)` (Cache ≤ 64), das Watt-Bild wird je Wertänderung neu gezeichnet und **nicht**
  gecacht (34-MB-Lehre), die Gruppe wird aus beiden zusammengesetzt (`NSImage(size:flipped:)`-Closure, `isTemplate=false`).
- Punkte: **dieselbe `DotLayout.cells(style:order:visible:)` und dieselbe Einstellung wie lokal** (Review 8: heute RAM links,
  Rechenleistung rechts; NETZ Nutzerentscheid 3 nannte es umgekehrt – es gilt, was die lokale Gruppe tut, damit beide Gruppen
  nie verschieden aussehen). RAM aus Fern-`pressure`, Rechenleistung `max(cpuPct/cores, gpuPct)`, `LoadStep` wie lokal. Watt zweizeilig (Netz/System), fehlt `dcInWatts` → nur die System-Zeile einzeilig; ohne Watt-
  Wert kein Watt-Teil (nie „0 W“).
- `offline`/`unknown`: grauer Punkt-Paar, Watt „—“ (keine Zahl behaupten). `stale`: alte Werte stehen, **keine** Änderung
  der Anzeige (kein Flackern).
- Tooltip: „<alias>“ + Einzelwerte, bei `offline` die Ursache (aus §5, Klartext). Barrierefreiheit-Label gleich.
- Klick auf das Item (Punkte **und** Watt, Review 10: eine Klickzone, weil es fern keine eigene Leistungsansicht gibt –
  Abweichung von NETZ Nutzerentscheid 3): öffnet die Blase (`TransientPanel`) auf der AI-Ansicht mit gewähltem Reiter dieses
  Hosts (siehe §7). Kein Fernbeenden, nichts schreibend.
- Platzmangel (`dotsHidden`-Logik): Das Punkte-Item darf **nie zuerst** weichen (Befund 5). Meldet die Prüfung
  `dotsHidden`, solange Fern-Items sichtbar sind, werden zuerst alle Fern-Items ausgeblendet (statt die Punkte neu
  anzulegen); sie bleiben aus, bis der Nutzer in Settings einen Host umschaltet oder Headroom neu startet, Settings →
  Remote zeigt einen Hinweis. Was macOS tatsächlich verdrängt, prüft der Nutzer am Gerät.

## 7. Dashboard: Reiter und gemeinsame Liste

- Kopf: `All · This Mac · <alias>…` (nur wenn ≥ 1 Host aktiv; sonst wie heute). Auswahl in UserDefaults
  `agentsTab` (Standard `All`; ein nicht mehr vorhandener Alias → `All`).
- `All` = **eine** gemeinsame Liste: lokale `AgentChat`s und Fern-`QueryAgent`s, gleiche Sortierung wie bisher
  (Arbeitet zuerst, 10-s-Hysterese nur lokal; Fern-Status kommt von dort und wird nur angezeigt), Rechnername als
  gedimmte Spalte. Höchstens **8 Zeilen**, danach „+ n more“. Fern-Chats sind **nicht** aufklappbar (kein Subagent-Detail
  fern, nur die Zahl `subagents` in der Zeile).
- `This Mac` / `<alias>` = nur dieser Abschnitt (heutiger `AgentHostSectionView`). Fern-Abschnitt: Kopf mit Punkten, Watt,
  RAM `benutzt/gesamt`; Zeilen aus `RemoteSnapshot.agents`, CPU je Chat nur wenn gesendet (sonst „—“).
  Der Last-Block (Claude/Chats/Other) bleibt **lokal**; fern gibt es ihn nicht (keine GPU-Zuordnung über SSH).
- 3-pt-Leiste unter jedem Reiter, nach **Chat-Anzahl je Werkzeug** geteilt, Farben `AgentToolColor` (Claude/Codex/agy);
  Fern-Zeilen tragen Werkzeug-Pille und Balken wie lokale.
- **[E10] „Nur lokal“-Quit (Review 11):** `MonitorModel.quitLeftRunning(_:)` nimmt weiter einen `AgentChat`. Fern-Zeilen sind
  **nie** ein `AgentChat` (auch kein `.leftRunning`): die Liste führt einen eigenen Zeilentyp
  `AgentRow { local(AgentChat) | remote(RemoteRow) }`, und `onQuit` bekommt nur `local`. Fern-IDs `remote:<alias>:<index>`
  sind Anzeige-IDs für SwiftUI, sonst nichts. Die View prüft zusätzlich `section.isLocal` (heutiger Schutz bleibt).
- Fern-Anzeige-IDs: `remote:<alias>:<index>` (nie Fern-Text). `expandedAgentChats` bekommt keine Fern-IDs.
- Höhe: `AgentsLayout.needed(…)` zählt die Zeilen der **sichtbaren** Ansicht (die Reiterleiste steht über dem Listenrahmen und ist schon im Rand von `listCeiling`; je Reiter ist genau ein Listenrahmen sichtbar – K6 legt das fest); `agentReserve`
  wächst nur, schrumpft nie (kein Springen der Blase – Regel `PROJECT-STATE.md` §3).
- Ladezustand: `unknown` → Zeile „Waiting for first answer…“; `offline` → eine Zeile mit der Ursache aus §5.

## 8. Settings → Remote

Abschnitt „REMOTE“ unter „AI agents“: Liste der Aliase aus `~/.ssh/config` (Schalter je Host, höchstens 3 aktiv),
Feld „Add host“ (E2), je aktivem Host: Status/Ursache (grün „connected“ / grau + Klartext) und Feld „Path on that Mac“
(E6, eingeklappt unter „Advanced“). Hinweiszeile: „Headroom must be installed and running on that Mac.“
Kein Feld zum Eintragen freier Hosts (E2), nur die Liste aus der Config. Kein Passwortfeld, kein Schlüsselimport – SSH-Anmeldung bleibt Sache des Nutzers (`ssh-agent`/Schlüssel). Änderungen
wirken sofort (Item erscheint/verschwindet, Timer passt sich an; Abwahl beendet laufende Abfrage; `-O exit` nur, wenn diese Instanz den Master gestartet hat).
Alle Texte Englisch.

## 9. Installation auf `mbp` (nur mit Ja des Nutzers)

Nicht Teil des Baus. Nach grünen Tests und Review fragt der Hauptchat **einmal** ausdrücklich: „Headroom auf `mbp`
installieren (scp der `.app` nach `/Applications`, Start per `open`)?“. Erst bei „Ja“: `./build.sh`-Ergebnis per `scp -r`
oder Zip, dann `ssh mbp open -a Headroom`. Ein LaunchAgent für Autostart ist ein weiterer, getrennter Schritt mit eigener
Frage. Bis dahin prüfen die Tests nur mit einem Fake-Transport; die Gerätetests macht der Nutzer.

## 10. Pflichttests (zuerst schreiben, rot)

NETZ §5 plus Konkretes. Alle ohne echtes SSH (`RemoteTransport` als Fake), außer dem Prozess-Test (`/usr/bin/true`-Ersatz).

**A. Alias und Aufruf** (`RemoteHostListTests`, `SSHRunnerTests`)
- Aliase `a;b`, `a b`, `-oProxyCommand=x`, `-a`, `$(x)`, `a'b`, leer, 64 Zeichen, Unicode, `*`, `?`, `!x` → abgewiesen
  (Liste und Runner, getrennt geprüft).
- Argumentliste exakt wie E3 (Golden-Test); `--` steht vor dem Alias; es gibt **kein** Argument, das nur aus dem
  Alias oder Fernpfad besteht außer an der vorgesehenen Stelle; kein `-c`/`sh`; `executableURL == /usr/bin/ssh`.
- Fernpfad: `'`, `;`, `$`, `` ` ``, `\`, `..`, Zeilenumbruch, relativer Pfad, 201 Zeichen → abgewiesen; Standardpfad ok.
- Umgebung des Kindes: nur die vier Schlüssel aus E3.
- ControlPath-Länge **plus 17 Byte** (ssh-Zufallssuffix) für 30-Zeichen-Heimordner ≤ 103; bei 38 Zeichen Heimordner → `ControlMaster=no`/`ControlPath=none`.
- Kein `--since` im Fernbefehl (Golden-Test); Argumente enthalten `-o UpdateHostKeys=no`, `-o LogLevel=ERROR`.
- „Manipulierte Defaults“: `remoteHosts`/`remoteHostPaths` mit bösem Alias/Pfad, Alias nicht (mehr) in der Config, > 3 Hosts → verworfen bzw. Standardpfad; der Runner weist sie auch dann ab, wenn die Liste sie durchlässt.
- `~/.ssh` einem anderen Nutzer gehörend oder gruppenschreibbar → keine Abfrage. `Include` unter `~/.ssh` wird gelesen (Tiefe 3, Glob); `Include /etc/…`, `..`, Symlink hinaus, Datei > 256 KB werden übersprungen; nur `Host`/`Include`-Zeilen zählen.
- `AgentText.clean` mit Parameter: U+2028/U+2029 entfernt, Kombinationszeichen-Flut (10 000 × U+0301) gekürzt, lokaler Aufruf bei 60 unverändert.

**B. Antwortprüfung** (`QueryDecodeTests`)
- > 2 MB (Abbruch ohne vollständiges Lesen), kaputtes JSON, zwei Zeilen, leer, Wurzel Array, Tiefe 65, `v` 2/`"1"`/`true`,
  `NaN`/`Infinity`/negative/riesige Zahlen (Feld `nil`, Antwort bleibt), Texte mit `\u0000`, `\n`, `‮`, 10 000 Zeichen
  (bereinigt/gekürzt), unbekanntes `tool` (Zeile weg), 201 Agenten (200), Fehlerantwort `{"error":"bad-since","v":1}`,
  unbekannter Fehlercode (Fehlerantwort kommt mit **Exit 1** und wird dekodiert; Exit 2 mit gültigem JSON nicht), fehlende neue Felder (alter Server) → `nil`, Zusatzfelder ignoriert.
- Property-artig: 200 zufällig verstümmelte Varianten einer gültigen Antwort → nie Absturz.

**C. Zustand und Prozess** (`RemoteMonitorTests`, `SSHRunnerProcessTests`)
- **Echte Prozesse (Review 9):** Der Runner nimmt das Programm als Parameter (Produktion: `/usr/bin/ssh`; Test: `/bin/sh`, `/bin/sleep`). Fälle: Prozess hängt (`sleep 30`) → nach Frist beendet und eingesammelt; Prozess ignoriert SIGTERM (`trap '' TERM`) → nach 1 s SIGKILL, kein Rest; Prozess schreibt 1 MB auf stderr und danach eine gültige Antwort → keine Blockade; Prozess schreibt > 2 MB auf stdout → Abbruch ohne vollständiges Lesen; Prozess hat schon geendet, dann kommt die Frist → **kein** `kill` auf die alte PID (Zähler im Test-Hook).
- Schlaf-/Sperr-Benachrichtigung hält den Timer an, das Gegenstück löst einen Tick aus (Fake-Center).
- Grau erst nach 2 Fehlschlägen in Folge; ein Erfolg dazwischen setzt zurück; `stale` ändert die Anzeigewerte nicht.
- Exit 3/127/255/Frist → richtige Ursache; stderr wird nie ausgegeben.
- Abfrage hängt (Fake blockiert): nach 5 s abgebrochen, **kein** Prozess übrig (`kill(pid, 0)` nach Frist + 2 s → ESRCH),
  nächster Tick startet nicht doppelt (höchstens eine laufende je Host).
- Host abgewählt/Beenden: Abfrage endet, `-O exit` wird aufgerufen (Fake zählt), Timer ruht ohne aktive Hosts.
- Fernuhr ± 1 h/± 1 Jahr: Empfangszeit zählt, nichts in der Zukunft, Hinweis nur bei > 1 h.

**D. Oberfläche** (`AgentsViewTests`, Snapshots)
- `All` mischt lokale und Fern-Zeilen, ≤ 8 + „+ n more“, Rechnername gedimmt; Reiter wechseln ohne Höhenänderung;
  Fern-Zeile hat keinen Quit-Knopf, auch bei erzwungenem `onQuit`; Fern-Zeilen sind nie ein `AgentChat` (Typ-Test: `AgentRow.remote` lässt sich nicht an `quitLeftRunning` übergeben; `onQuit` wird nur für `.local` aufgerufen).
- Item-Plätze: drei Plätze beim Start vor den lokalen Items angelegt; nach `setItem(visible:)` bleibt die Reihenfolge fest (lokal links, Fern rechts), es werden nie Items nachträglich erzeugt (Zähler am Fake-Controller).
- Fern-Punkte nutzen `DotLayout.cells` wie lokal (gleiche Reihenfolge bei `two`/`three`).
- Fern-Item: Bilder für ok/stale/offline/unknown (Snapshot), Watt nicht gecacht (Cache-Größe nach 100 Wertwechseln
  unverändert), ohne Hosts kein Item.

Die Gesamtzahl der Tests melden Karte für Karte; vorher 313.

## 11. Abnahme am Gerät (Nutzer)

1. Mit Headroom auf `mbp` (nach Ja aus §9): Abschnitt zeigt dessen Chats, Gruppe in der Menüleiste zeigt Punkte + Watt.
2. Verbindung trennen (WLAN aus/Tailscale aus) → nach 2 Abfragen grau, Ursache in Settings; **kein** hängender `ssh`
   (`pgrep -fl "ssh .*mbp"` zeigt höchstens den Master).
3. `ps`: Headroom-CPU mit Fern-Gruppe, Dashboard zu, < 0,3 %; Footprint ≤ 30 MB.
4. Erster Aufruf nach dem Start startet den ControlPersist-Master und kehrt zurück (kein Hängen auf Pipes); `pgrep -fl "ssh .*hr-"` zeigt danach genau einen Master je Host, nach Beenden von Headroom (`-O exit`) keinen.
5. Fernpfad auf Unsinn setzen → Feld rot, nichts gespeichert; falscher Hostschlüssel → Hinweis, keine Annahme.

## 12. Offene Punkte

- **[O1]** `target ssh` (A5, Sitzungsdatei liegt auf dem Gerät der Sitzung): Test am Gerät, ob die Sitzungsdatei des
  Fernrechners dort liegt, wo `mbp`-Headroom sie sucht; Ergebnis in `messung-mn1.md`.
- **[O2]** Fern-Temperatur und Fern-Verlauf (`history`) → M-L2/M-N2.
- **[O3]** erledigt: `Include` wird gelesen (E1), kein freies Eintragen (E2).
- **[O4]** Autostart auf `mbp` (LaunchAgent) – eigene Frage nach M-N1.
