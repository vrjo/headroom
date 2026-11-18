# M-LW1 – Restplan für den Sonnet-Chat (Stand 2026-11-18, Opus)

Ausgangslage: HEAD `c1b12db`, alle Code-Karten K0a–K3d + Nachkarte committet, `swift test` 960 Tests / 19 übersprungen / 0 Fehler,
nichts gepusht. Offen: Messungen K5/K5b, K6a, K6b, Reviews – dazu eine neue Nutzerwunsch-Karte (KZ) und eine Hilfskarte (KA).
Grundlage bleibt `docs/architektur/lightweight-karten.md`; dieser Plan **ergänzt und korrigiert** sie (Abschnitt „Korrekturen an den Karten“).

**Rollen:** Hauptchat = Sonnet hoch, Modus Codex. Code baut Sol/Terra über den Starter, Prüfung über Kreuz wie gewohnt.
Messungen, Auswertung, Urteilstexte und Commits macht der Hauptchat selbst. Nichts parallel zu einer Messung (kein Bau, kein Lauf).

## Reihenfolge

```
KZ (Sol medium) ┐                       ┌─► Commit KZ ─┐
                ├─ parallel erlaubt ────┤              ├─► ./build.sh ─► probe ─► K5 (3,5 h) ─► Gerätetest (Nutzer, 10 min)
KA (Terra low)  ┘                       └─► Commit KA ─┘
  ─► Auswertung + Urteil ─► [Rückbau-Lauf] ─► Meilenstein-Review ─► K6a ─► Commit ─► ./build.sh ─► K5b (90 min)
  ─► K6b ─► Sol pruefen ─► Commit ─► Push ─► Übergabe
```

- KZ und KA berühren getrennte Dateien (KZ: Swift; KA: nur `scripts/`), KA baut nichts → parallel zulässig; im Auftrag jeweils
  „parallel läuft ein zweiter Lauf an <Dateien der anderen Karte>“ nennen. Build/Commit nur der Hauptchat.
- **Testzahlen:** Basis vor KZ selbst messen (erwartet 960/19). Nach KZ: Basis + 7 (erwartet **967/19**). K6a, K6b: gleiche Zahl wie nach KZ
  (bzw. nach einer Rückbau-Karte deren Zahl). KA ändert keine Swift-Tests.

---

## KZ – Verzögertes Zuklappen nach „arbeitet“ (Sol medium) – Nutzerwunsch 2026-11-18

**Nutzer wörtlich:** „Und Chat soll automatisch wieder zuklappen, wenn er von arbeitet auf wartet wechselt. Aber vielleicht eine Minute zeitversetzt.“

**Festgelegt (Opus):**
- Gilt nur bei eingeschaltetem „Keep chats expanded“. Ist der Schalter aus, klappt nichts von selbst auf oder zu (wie heute).
- Ein offener Chat, dessen Gruppe nicht mehr „arbeitet“ ist (`.waiting`, `.idle`, `.leftRunning`), klappt **60 s nach dem Wechsel** zu.
  Auch `idle`/`leftRunning` zählen: der Chat war nur offen, weil er arbeitete.
- Wird er vor Ablauf wieder „arbeitet“, bleibt er offen, die Uhr verfällt.
- Ein Chat, den der Nutzer **von Hand geöffnet** hat, klappt nicht von selbst zu – bis er wieder „arbeitet“ (dann gilt er als automatisch offen).
- Startzeit der Uhr: `agentGroupMemory.since[id]` (Zeitpunkt des Gruppenwechsels), fehlt der Wert (nach Lesepause), dann „jetzt“.
- **Kein neuer Timer** (Projektregel): geprüft wird im bestehenden Agenten-Takt. Das Zuklappen kommt darum nach 60 s bis 60 s + ein Takt.
- Höhe: wie beim manuellen Zuklappen (Reserve wächst nur, `grown(to:)`) – nichts Neues.

**Auftrag (Kurzvorlage, Datei außerhalb des Repos):**

Ziel: Bei eingeschaltetem „Keep chats expanded“ klappt ein offener Agenten-Chat 60 s nachdem seine Gruppe von `.working` auf eine andere wechselt
(`.waiting`, `.idle`, `.leftRunning`) von selbst zu. (1) `Sources/Headroom/AgentsLayout.swift`: Konstante `static let autoCollapseDelay: TimeInterval = 60`
in `enum AgentsLayout` mit deutschem Kommentar. `keepExpanded(current:chats:groups:collapsed:)` bekommt zusätzliche Parameter mit Standardwerten
`openedByUser: Set<String> = []`, `since: [String: Date] = [:]`, `pending: [String: Date] = [:]`, `now: Date = Date()` und liefert zusätzlich
`openedByUser` und `pending` im benannten Tupel (vorhandene Labels `expanded`, `collapsed` bleiben). Regeln in dieser Reihenfolge: (a) `collapsedNext`
wie bisher; (b) `openedNext` = `openedByUser` ohne ids, deren Gruppe `.working` ist oder die in `chats` fehlen; (c) `auto` wie bisher; (d) `open` =
`current ∪ auto` ohne `collapsedNext`-Schlüssel; (e) für jede id in `open` mit bekannter Gruppe ≠ `.working`, die nicht in `openedNext` steht:
`start = pending[id] ?? since[id] ?? now`; ist `now.timeIntervalSince(start) >= autoCollapseDelay`, fällt sie aus `open`, sonst
`pendingNext[id] = start`; (f) `expanded = pruneExpanded(open, chats:)`; `pendingNext` enthält nur ids aus `expanded`. `expansionState(…)` reicht die
neuen Werte durch (neue Parameter mit denselben Standardwerten, Rückgabe um `openedByUser`, `pending` erweitert); im Zweig `keepExpanded == false`
bleibt `openedByUser` unverändert und `pending` ist leer. (2) `Sources/Headroom/MonitorModel.swift`: neue private Zustände
`openedAgentChats: Set<String> = []` und `agentCollapsePending: [String: Date] = [:]` neben `collapsedAgentChats`; `updateAgentExpansion` übergibt
`openedByUser: openedAgentChats, since: agentGroupMemory.since, pending: agentCollapsePending, now: Date()` und übernimmt beide Rückgaben wie
`collapsedAgentChats`; `toggleAgentChat`: beim Öffnen `openedAgentChats.insert(id)`, beim Zuklappen `openedAgentChats.remove(id)`. Wird die
Agenten-Ansicht geschlossen oder der Bericht verworfen, bleiben die Zustände unangetastet (keine weitere Stelle ändern). (3) Doku:
`docs/architektur/uebersicht-konzept.md` [E7] den Satz „Ein schon offener Chat bleibt offen, auch wenn er von „arbeitet“ auf „wartet“ wechselt.“
ersetzen durch „Ein Chat, der nicht mehr „arbeitet“ (wartet, idle, left running), klappt 60 s nach dem Wechsel von selbst zu (Stand 2026-11-18),
außer der Nutzer hat ihn von Hand geöffnet; wird er vorher wieder „arbeitet“, bleibt er offen.“
Testbefehl: set -o pipefail; swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1
Testfälle: `Executed 967 tests, with 19 tests skipped and 0 failures` (Basis 960 + 7 neue in `Tests/HeadroomTests/KeepExpandedTests.swift`), Exitcode 0.
Neue Tests (Namen genau so, alle über `AgentsLayout.keepExpanded` mit festem `now`): `testWaitingChatStaysOpenBeforeDelay` (since = now − 59 s → offen,
pending gesetzt) · `testWaitingChatCollapsesAfterDelay` (since = now − 60 s → zu, pending leer) · `testClockStartsNowWithoutSince` (ohne since → offen,
pending[id] == now; zweiter Aufruf mit diesem pending und now + 60 s → zu) · `testBackToWorkingKeepsOpenAndClearsClock` (pending alt, Gruppe
`.working` → offen, pending leer) · `testUserOpenedChatNeverAutoCollapses` (openedByUser = [id], `.waiting`, since = now − 600 s → offen; Rückgabe
openedByUser enthält id) · `testUserOpenedEndsWhenWorking` (openedByUser = [id], `.working` → Rückgabe openedByUser leer) · `testIdleAndLeftRunningAlsoCollapse`
(je `.idle` und `.leftRunning`, since = now − 60 s → zu). Tests zuerst schreiben und rot sehen.
Umfang: geändert nur `Sources/Headroom/AgentsLayout.swift` (`autoCollapseDelay`, `keepExpanded`, `expansionState`), `Sources/Headroom/MonitorModel.swift`
(zwei Zustände, `updateAgentExpansion`, `toggleAgentChat`), `Tests/HeadroomTests/KeepExpandedTests.swift` (nur neue Tests anhängen),
`docs/architektur/uebersicht-konzept.md` (der eine Satz).
Verboten: neuer Timer, neue Abhängigkeit, Animation; bestehende Tests ändern oder löschen; andere Dateien; `AgentGroupMemory` ändern; commit. Bei Unklarheit nicht raten, melden.
Material: Sources/Headroom/AgentsLayout.swift (Z. 14–55, 440–480), Sources/Headroom/MonitorModel.swift (Z. 260–280, 1500–1520, 1580–1640), Tests/HeadroomTests/KeepExpandedTests.swift, docs/architektur/uebersicht-konzept.md (Z. 100–105)

**Abnahme (Chat):** Testbefehl selbst; Diff lesen: Regel (e) genau so, `toggleAgentChat` setzt/entfernt `openedAgentChats`, kein Timer.
**Prüfer:** `zweitblick` auf den Diff (Sol gebaut). **Gerätetest:** mit dem K5-Gerätetest (Punkt G9 unten).

---

## KA – Urteilsrechnung im Auswerteskript (Terra low)

Warum: K5 verlangt je Zustand d und s mit **Stichproben**-Std.-Abw. über 20 Fenster je Modus; `scripts/auswerten-mlw1.sh` rechnet nur je Versuch
und mit Populations-Std.-Abw. Von Hand ist das fehleranfällig.

**Auftrag (Kurzvorlage):**

Ziel: `scripts/auswerten-mlw1.sh` bekommt den Modus `--urteil`: `scripts/auswerten-mlw1.sh <ordner> --urteil [--endung <suffix>]`. Ohne `--urteil`
bleibt die Ausgabe Byte für Byte wie bisher. Mit `--urteil`: Labels der Form `Z<1-8>-<A|B><1|2><suffix>` aus `<ordner>/reihe.csv` (Spalten:
label,versuch,fenster,zeit,cpu_s,cpu_kinder_s,top_laeufe,draw_dots,draw_watts,draw_temperature,draw_battery,draw_ai). Je Label zählt nur der
**erste** Versuch, der in `<ordner>/teile.csv` (Spalte 2) steht, und davon nur Fenster 1…10 je einmal (doppelte Fensternummer: erste Zeile).
Je Zustand Z: Gruppe A = Fenster aus A1 und A2, Gruppe B = aus B1 und B2. Für die Größen `cpu_s`, `top_laeufe`, `draw_watts` je Gruppe n, Mittel,
Median, Max, Stichproben-Std.-Abw. (Teiler n−1; bei n < 2 gleich 0); d = Mittel(A) − Mittel(B); s = √((s_A² + s_B²)/2); Urteil `unklar`, wenn
n_A < 20 oder n_B < 20, bei `draw_watts` zusätzlich, wenn die Summe von `draw_watts` über A kleiner 10 ist; sonst `wirksam`, wenn d > 2·s,
sonst `unwirksam`. Ausgabe: Kopfzeile `z|groesse|nA|mittelA|medianA|maxA|stdA|nB|mittelB|medianB|maxB|stdB|d|s|urteil`, dann je Z (aufsteigend) und
Größe (Reihenfolge cpu_s, top_laeufe, draw_watts) eine Zeile, Zahlen mit drei Nachkommastellen, `LC_ALL=C`. Dazu neues Testskript
`scripts/test-auswerten-mlw1.sh`, das in einem `mktemp -d`-Ordner synthetische `reihe.csv`/`teile.csv` anlegt und die erwarteten Zeilen prüft.
Testbefehl: bash scripts/test-auswerten-mlw1.sh && echo OK
Testfälle (alle im Testskript): (1) Z1 mit A1/A2/B1/B2 je 10 Fenster, cpu_s A alle 0.30, B alle 0.20 → d 0.100, s 0.000, `wirksam`;
(2) Z3 mit A-Werten 0.1/0.2 abwechselnd und B gleich → d 0.000, `unwirksam`; (3) Z4 mit B2 nur 9 Fenstern → `unklar`; (4) zwei Versuche für Z1-A1,
nur der zweite steht in teile.csv → der zweite zählt; (5) doppeltes Fenster 3 in einem Versuch → nur die erste Zeile zählt; (6) `draw_watts` in A
zusammen 9 → `unklar`; (7) `--endung -aus` wählt nur Labels mit `-aus`; (8) Ausgabe ohne `--urteil` für die vorhandenen Daten in
`docs/architektur/messung-mlw1` gleich der Ausgabe vor der Änderung (vorher in eine Temp-Datei sichern, `cmp`). Exitcode 0 und `OK`.
Umfang: geändert `scripts/auswerten-mlw1.sh`, neu `scripts/test-auswerten-mlw1.sh`.
Verboten: Dateien unter `docs/` ändern; `scripts/measure-mlw1.sh`, `scripts/k5-mlw1.sh` ändern; Swift-Dateien; commit. Parallel läuft ein Codex-Lauf an
`Sources/Headroom/AgentsLayout.swift`, `Sources/Headroom/MonitorModel.swift`, `Tests/HeadroomTests/KeepExpandedTests.swift` – nicht anfassen, kein `swift build`/`swift test`.
Material: scripts/auswerten-mlw1.sh, docs/architektur/messung-mlw1/reihe.csv (Kopf), docs/architektur/messung-mlw1/teile.csv (Kopf)

**Abnahme (Chat):** Testbefehl selbst; Stichprobe: Fall (1) von Hand nachrechnen. Prüfer: Diff-Stichprobe des Chats genügt (Skript, fester Test).

---

## Korrekturen an den Karten (gelten vor `lightweight-karten.md`)

1. **L3-Urteil (K5, Tabelle „Urteil“):** Die Spalte `cpu_kinder_s − cpu_s` ist unbrauchbar – K0b hat gezeigt, dass `ps -S` die CPU der
   `top`-Kinder nicht sieht (`/usr/bin/top` ist setuid root; `cpu_kinder_s == cpu_s` in allen Fenstern). **Neu:** L3 einzeln über Z4,
   Größe `top_laeufe` je 30-s-Fenster (Zeile `Z4|top_laeufe` aus KA): Urteil wie gerechnet; Einsparung in CPU-s je 30 s = d × 0,51 s
   (Direktmessung `## Tor`), im Bericht als „gerechnet aus Laufzahl × Direktmessung“ ausgewiesen. `cpu_s` von Z4 bleibt Paketzeile (L3, L6, L7, L10).
2. **L10-Urteil:** Zeile `Z1|draw_watts` aus KA. **L6/L7/L4/L5:** Paketzeilen aus `cpu_s` je Zustand laut K5-Tabelle.
3. **Build-Stand für K5:** Release-Bau aus dem Commit nach KZ + KA (nicht „nach K3d“). KZ ändert nur das Agenten-Aufklappen; A und B
   laufen in derselben Instanz, der Vergleich bleibt fair. Im Bericht den Commit nennen.
4. **Testzahl K6a/K6b:** 967/19 (bzw. Zahl nach Rückbau).
5. **Hinweistext unter dem Schalter:** bleibt ein Absatz (Vertrag aus K1), solange der Nutzer nichts anderes sagt. Will er eine Liste, wird das eine
   eigene `oberflaeche`-Kleinkarte nach K6b (Text inhaltsgleich, nur Form).
6. **Einstellungen während K5/K5b** wie K0b: Board angeheftet, „Keep chats expanded“ an (so gemessen; nicht umstellen).

---

## Ablauf für den Sonnet-Chat (Schritt für Schritt)

**S1 – KZ und KA starten.** Basis messen (`swift test`, Zahl notieren), dann beide Aufträge aus diesem Plan als Dateien außerhalb des Repos
anlegen und starten: KZ `--klasse sol` (Stufe medium), KA `--klasse terra` (Stufe low). Je Lauf Wächter im Hintergrund. Abnahme je Karte wie oben,
KZ → `zweitblick`, Befunde selbst beurteilen, ggf. `weiter`. Zwei Commits: „M-LW1 KZ: …“, „M-LW1 KA: …“.

**S2 – Bau und Probe (Bildschirm muss entsperrt sein).** `./build.sh`, laufende App beenden, `open Headroom.app`, 60 s warten.
`scripts/k5-mlw1.sh probe`. Erwartet im Log: „Blase offen: ja“, sechs Reiter ok, „Umschalten: ok“.
- Scheitert nur das Umschalten: AX-Baum ansehen (`osascript -e 'tell application "System Events" to tell process "Headroom" to get entire contents of window 1'`
  bei offener Einstellungsseite) und `setze_modus` in `scripts/k5-mlw1.sh` selbst anpassen (Kleines, ≤ 3 Versuche). Danach erneut `probe`.
- Gelingt es nicht: **Fallback** – Modus per `defaults write com.headroom.app lightweightMode -bool <true|false>` geht **nicht** live
  (die App liest den Wert nur beim Start, `MonitorModel.swift` Z. 690). Dann K5 mit Neustart je Teil nicht durchführen, sondern melden (⚠️).
- Gesperrter Bildschirm: Skript bricht mit Code 9 ab → Nutzer bitten zu entsperren (Erinnerung: `messung-braucht-entsperrten-bildschirm`).

**S3 – K5 messen.** `scripts/k5-mlw1.sh k5` im Hintergrund (Timeout weglassen bzw. > 4 h), nichts parallel, nicht pollen – der Hintergrundlauf
weckt den Chat. Fortschritt nur bei Bedarf in `docs/architektur/messung-mlw1/k5-ablauf.log` (Endzeile „Ende k5“). Abbruchcodes ≥ 7 im Log →
fehlende Zustände einzeln nachholen: `scripts/k5-mlw1.sh k5 Z<n> …`. Während der Messung: Gerätetest-Liste für den Nutzer vorbereiten.

**S4 – Gerätetest (Nutzer, nach K5, ≈ 10 min).** Kurze Liste in den Chat, der Nutzer meldet je Punkt ja/nein:
- G1 Modus an → GPU und POWER zeigen den Platzhalter, das Fenster springt beim Reiterwechsel nicht.
- G2 App beenden, neu starten → Schalter steht auf an, GPU-Reiter zeigt den Platzhalter.
- G3 5 min warten, Modus aus → Kurven wieder da, die 5 min als Lücke (keine Nulllinie).
- G4 Temperatur-Item an, Blase zu → Zahl wechselt höchstens alle 5 s; Blase auf RAM → höchstens alle 5–6 s; TEMP offen → jede Sekunde möglich.
- G5 POWER/BATTERY offen → Zahlen höchstens alle 2 s; Punkte in der Menüleiste weiter im Sekundentakt.
- G6 TEMP offen, Modus umschalten → Spur bleibt stehen und läuft ohne Sprung weiter.
- G7 Einstellungen offen, POWER gewählt, Watt- und Akku-Item aus → Watt im Agenten-Kopf leer.
- G8 Hinweistext unter dem Schalter lesbar? (Antwort entscheidet Korrektur 5.)
- G9 (KZ) „Keep chats expanded“ an: ein arbeitender Chat klappt auf; wechselt er auf „wartet“, klappt er etwa 1 min später zu;
  ein von Hand geöffneter wartender Chat bleibt offen.
Danach Temperatur-Item und Modus auf den Stand des Nutzers zurück (Modus aus, Temperatur-Item aus), sofern er nichts anderes sagt.
Ein „nein“ ist ein Fehler: Ursache unklar → `diagnose`, dann Fix als neuer Codex-Lauf; nachstellen auf genau dem Bedienweg.

**S5 – Auswertung und Urteil.** `scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1` (Versuche, Footprint) und
`scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1 --urteil`. Nur neue K5-Labels (`Z<n>-A1` …) – die K0b-Labels (`Z1`, `Z6-POWER` …) passen nicht
ins Muster und fallen von selbst heraus. In `docs/architektur/messung-mlw1.md` die Teile `## Nachher (instrumentiert)` und `## Urteil` nach K5-Karte
schreiben, mit Korrekturen 1–2. Zahlen nur aus der Skriptausgabe übernehmen. Danach `zweitblick` auf die Urteilsabschnitte (Rechnung gegen
Rohdaten stichprobenweise, Urteilsregeln, ehrliche Aussagen zu L1/L2 und Fern-Watt). Commit „M-LW1 K5: …“ mit Rohdaten.

**S6 – Rückbau (nur wenn nötig).** Einzelurteil `unwirksam` bei L3 oder L10 → `kartenplaner` plant die Rückbau-Karte (Code, `Tuning.Light`,
Hint-Satzteil, Tests), dann Codex-Lauf, Commit. Paket ganz `unwirksam` → Nutzer fragen (❓), nichts zurückbauen ohne Antwort; die übrigen
Schritte laufen weiter, K6b wartet dann auf die Antwort. `unklar` → kein Rückbau, Messlücke im Bericht.

**S7 – Meilenstein-Review.** `zweitblick` über `git diff 16eb17a..HEAD -- Sources Tests` (ohne Mess-Rohdaten) mit Frage „Verstößt etwas gegen die
Regeln für alle Codex-Karten (`lightweight-karten.md`) oder das Konzept §3/§7?“. Hohe Befunde → Fix-Karte vor K6a.

**S8 – K6a** laut Karte (Testzahl 967 bzw. nach Rückbau), Abnahme, Commit. `./build.sh`, App neu starten, 60 s warten.

**S9 – K5b** `scripts/k5-mlw1.sh k5b` im Hintergrund (≈ 90 min), danach `--urteil --endung -aus` und Footprint, Teil `## Ausgeliefert`. Commit.

**S10 – K6b** laut Karte (Liste der ausgelieferten Maßnahmen aus Tor, Urteil, Rückbau; Testzahl), Snapshot-Lauf
(`HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mlw1 swift test --filter SnapshotTests`),
`explanation.png` ansehen, Sol `pruefen`, Befunde beurteilen, Commit.

**S11 – Abschluss.** `ueberblick.md` ist in K6b nachgezogen; zusätzlich dort KZ in einem Satz erwähnen (Hauptchat, Kleines). Release-Bau starten
lassen (App läuft mit ausgeliefertem Stand), `git push` (bestehender Zweig `main`, 150+ Commits), Übergabe in `docs/uebergabe/` schreiben.

## Nicht Teil dieses Plans (bleibt offen, nicht anfassen)
- Footprint 70–135 MB mit angeheftetem Board (K0b) – eigene Untersuchung, eigener Plan.
- K12, Meilenstein-Review M-Ü2b, SSH-Alias „local“ – aus älteren Übergaben.
- Loser Screenshot `Codex Image Aug 19, 2026, 02_15_59 PM.png` im Repo-Root – gehört dem Nutzer, nicht löschen, nicht committen.
- Starter-Sperre „xhigh für Prüfer (Astra)“ – Nutzerfrage, für diesen Plan nicht nötig.
