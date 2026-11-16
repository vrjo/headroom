# M-Ü1 – Karten: Board, Zählung, „immer aufgeklappt“

Quelle: `docs/architektur/uebersicht-konzept.md` §1, §2a („jetzt“), §3 (E4–E8), §4 (E9), §9 (Zeilen M-Ü1), §10 (Zeile M-Ü1);
Messung `docs/architektur/messung-mu0.md`. **Nicht Teil:** Verlauf E10–E13b (M-Ü2), Geräteleiste (M-Ü3).
Stand des Codes: HEAD `30a40d6` (M-Ü0), `swift test` laut `messung-mu0.md` 421 Tests grün.
Entscheidungstor M-Ü0 (Nutzer 2026-11-16, „Grenzen anheben“): angeheftetes Board ≤ 1,5 % eines Kerns (30-s-Mittel) und ≤ 40 MB
(**Mittel** des Footprints über 1 h, Spitze ≤ 60 MB). Board geschlossen (ohne Neustart): ≤ 1 % CPU. Nicht Teil der Entscheidung, bekannte bestehende
Mängel (Konzept E8, `messung-mu0.md`): Blase offen 2,5 % / 37 MB, Speicher nach einmaligem Öffnen 35 MB – M-Ü1 behebt sie nicht und darf sie nicht
verschlechtern. Wird die Board-Grenze verfehlt: **zurück zum Nutzer, nicht still anheben**.
Risiko des Meilensteins: mittel (Fensterverhalten, Größenmechanik). Kein Geld, keine Rechte, keine Secrets: kein Pflicht-`zweitblick`;
empfohlen nach K4, K6, K8 und K10 (Fenster, Takt, Höhe, Neuzeichnen), siehe dort.

## Abweichungen vom Konzept (am Code geprüft, Entscheidung steht in den Karten)

1. **Zählung im Kopf passt nicht in eine Zeile.** Kopf heute 34 pt hoch, „AI agents“ links, Spaltenkopf „Memory“ (56 pt) rechts, nutzbar
   348 pt. „4 chats · 4 agents working · 1 waiting for you“ (11 pt) braucht ≈ 250 pt. **Entscheidung:** Kopf zweizeilig, 44 pt
   (Zeile 1 Titel + Knöpfe, Zeile 2 Zählung + „Memory“). Die Blase wird dadurch 10 pt höher.
2. **Codex/agy-Tätigkeit gibt es bei geschlossenem Dashboard nicht:** `activity` setzt nur `AgentSampler.annotate` (nur mit `keepReport`).
   Die Menüleisten-Zahl braucht sie aber immer. **Entscheidung:** `AgentSummary` bekommt `workingChats`, in `measure` aus den
   Prozessnamen berechnet (`AgentActivityRules.processActivity(names:)`, billig, kein Transkript).
3. **`ContentWindow.current` kennt nur `FloatingWindow.shared` und die Blase.** Mit einer zweiten Instanz rechnete
   `fitAgentListToScreen` den Deckel gegen das falsche Fenster. **Entscheidung:** Fenster als Parameter, nur das Fenster, das die Agenten zeigt, setzt den Deckel.
4. **Die Reserve wächst nur** (`AgentsReserve.grown`, Reset nur beim Öffnen). Ein Board, das stundenlang offen ist, schrumpfte nie.
   **Entscheidung:** K7 – Schrumpfen nach 60 s geringerem Bedarf oder nach Nutzeraktion, nur im Board; die Blase bleibt „nur wachsen“.
5. **„seit 6 min“ (§2a „Wann“) gibt es heute nicht.** Ohne Verlauf (M-Ü2) ist die einzige ehrliche Quelle der beobachtete Gruppenwechsel.
   **Entscheidung:** K9 – „for 6 min“ = seit dem beobachteten Eintritt in die Gruppe „working“/„waiting“; beim ersten Sehen unbekannt → keine Angabe.
6. **E7 „Aufklappen für jeden Claude-Chat“** begründet sich mit dem Verlaufsstreifen (M-Ü2). Ohne Streifen zeigte ein aufgeklappter Chat
   ohne laufende Agenten nichts. **Entscheidung:** In M-Ü1 bleibt `pruneExpanded` (nur Chats mit laufenden Agenten); die Erweiterung kommt mit M-Ü2.
7. **Fern-Codex/agy:** Format V1 hat je Fern-Agent kein Tätigkeitsfeld. Eine Fernzeile zählt als arbeitender Chat nur bei `status == "busy"`.
   `AgentStatus` kennt nur `busy`/`idle`; ein Fern-„waiting“ kommt heute nicht vor und wird in M-Ü1 nicht gezählt.
8. **Zeiger-Erkennung im Board:** `.onContinuousHover` feuert in einem nicht aktivierenden Panel eines inaktiven Programms nicht sicher.
   **Entscheidung:** Hover **und** ein lokaler Ereignis-Monitor (Maustaste, Scrollrad) auf das Board-Fenster.
9. **Kante, an der das Board hängt:** immer die **obere** (wie `FloatingWindow.fitToContent` heute). Unten verankerte Boards gibt es in M-Ü1 nicht.
   Eingerastet wird nur oben, links, rechts – **nie unten**: sonst ließe `ContentWindow.listCeiling` (Platz von der Oberkante bis zum Bildschirmrand)
   die Liste auf 3 Zeilen fallen.
10. **Klick auf ein Fern-Item bei offenem Board** (§9, eigentlich M-Ü3) fällt durch K5 automatisch richtig aus: `remoteClicked` setzt den Reiter
    und ruft `select(metric: .agents)`, das bei offenem Board das Board nach vorn holt.

## Vertrag (gilt für alle Karten; Namen genau so)

```swift
// K1 – Sources/Headroom/AgentsCount.swift (neu)
struct AgentsCount: Equatable { var chats: Int; var agents: Int; var waiting: Int; var text: String { get } }
enum AgentsCounting {
    static func isWorkingChat(_ chat: AgentChat) -> Bool                       // Dashboard offen (activity gesetzt)
    static func workingChats(_ report: AgentReport, names: [pid_t: String]) -> Int   // immer (Menüleiste)
    static func header(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow]) -> AgentsCount
}
// AgentSummary: neues Feld `let workingChats: Int`; init(report: AgentReport, processNames: [pid_t: String] = [:])

// K2 – Sources/Headroom/BoardPlacement.swift (neu)
struct BoardFrame: Equatable { var x: Double; var top: Double; var screen: UInt32? }   // obere linke Ecke, Bildschirmkennung
enum BoardPlacement {
    static let snapMargin: CGFloat = 12
    static let frameKey = "agentsBoardFrame", pinnedKey = "agentsBoardPinned"
    static func snapped(topLeft: NSPoint, size: NSSize, visible: NSRect) -> NSPoint
    static func restored(_ saved: BoardFrame?, size: NSSize, screens: [(id: UInt32, visible: NSRect)], fallback: NSPoint) -> NSPoint
    static func load(_ defaults: UserDefaults) -> BoardFrame?
    static func save(_ frame: BoardFrame, to defaults: UserDefaults)
    static func isPinned(_ defaults: UserDefaults) -> Bool
    static func setPinned(_ pinned: Bool, _ defaults: UserDefaults)
}

// K3 – Sources/Headroom/AgentSampler.swift (bei AgentCadence)
enum AgentCadence { case off, background, pinned, foreground }                 // pinned: interval 10, tolerance 2
    // neu: var readsTranscripts: Bool  (foreground, pinned)
    // neu: static func mode(itemShown: Bool, bubbleShowsAgents: Bool, board: BoardDemand, remoteDemand: Bool) -> AgentCadence
    // alt bleiben: mode(itemShown:dashboardOpen:), mode(itemShown:dashboardOpen:remoteDemand:)
enum BoardDemand: Equatable { case closed, hidden, shown, touched
    static let touchHold: TimeInterval = 30
    static func of(open: Bool, visible: Bool, touchedAt: Date?, now: Date) -> BoardDemand }
struct BoardVisibility: Equatable { private(set) var reasons: Set<String>; var isVisible: Bool { get }
    mutating func set(_ reason: String, hidden: Bool) }                          // Gründe: "occluded", "screen", "lock"
// RemoteMonitor: static let pinnedInterval: TimeInterval = 15
//                func setDemand(itemsShown: Bool, dashboardOpen: Bool, pinned: Bool = false)

// K4 – Sources/Headroom/FloatingWindow.swift
enum FloatingContent { case surface, agentsBoard }
// FloatingWindow: static let shared (surface), static let agentsBoard; func open(model:) (intern); func bringToFront()
//                 static func pinAgentsBoard(model: MonitorModel); static func unpinAgentsBoard()
enum AgentsSurface { case bubble, board }        // EnvironmentValues.agentsSurface, Default .bubble
// MonitorModel: private(set) var agentsBoardOpen; func agentsBoardOpened(); func agentsBoardClosed()
//               func fitAgentListToScreen(window: NSWindow? = ContentWindow.current, board: Bool = false)
// ContentWindow.listCeiling(currentListHeight:window:)  (window: NSWindow? = current; current liefert nie das Board)
// ContentWindow.ceiling(frame: NSRect, visible: NSRect, currentListHeight: Double) -> Double   // reiner Kern, testbar

// K5 – AgentsLayout: static let maxAllRowsBoard = 40; allRows(..., limit: Int = maxAllRows); visibleRows(..., limit: Int = maxAllRows)
// K6 – MonitorModel: func agentsBoardTouched(); func agentsBoardOcclusionChanged(visible: Bool)
// K7 – AgentsReserve: static func settled(current:needed:lowSince:now:userAction:pointerInside:) -> (reserve: AgentsReserve, lowSince: Date?); static let shrinkDelay: TimeInterval = 60
// K8 – AgentsLayout.keepExpanded(current:chats:groups:collapsed:) -> (expanded: Set<String>, collapsed: [String: AgentGroup])
//      AgentsLayout.allRows(..., expanded: Set<String> = [], limit:); visibleRows(tab:report:remoteStates:expanded: Set<String> = [], limit:)
//      MonitorModel: @Published var agentsKeepExpanded: Bool (UserDefaults "agentsKeepExpanded", Default false)
// K9 – AgentGroupMemory: private(set) var since: [String: Date]; groups(for:now:resumed: Bool = false); AgentsLayout.sinceText(minutes: Int?) -> String?
//      MonitorModel: @Published private(set) var agentSinceMinutes: [String: Int]
// K10 – Sources/Headroom/AgentsFeed.swift (neu): AgentsFeedState (Equatable), struct AgentsHeadValues (Equatable),
//       final class AgentsFeed: ObservableObject { private(set) var publishCount: Int }
//       MonitorModel: private var agentsHead: AgentsHeadValues (nur in applyAgents gesetzt)
```

## Reihenfolge

```
K1 ──┬──► K2 ──► K4 ──► K5 ──┐
     └──► K3 ────────────────┴──► K6 ──► K7 ──► K8 ──► K9 ──► K10 ──► K11
```
- **K1 zuerst** (Konzept §10: kleinster Schritt, ohne Board). K2 ∥ K3 (getrennte Dateien: K2 nur neue Dateien; K3 `AgentSampler.swift`,
  `RemoteMonitor.swift` und Tests). K4 nach K2, K5 nach K4, K6 nach K3 **und** K5. K7–K10 nacheinander (alle in `MonitorModel.swift`/`AgentsLayout.swift`/`AgentsView.swift`).
- **Rechenlast:** alle bauen im selben `.build`. Nie zwei `swift build`/`swift test` gleichzeitig; scheitert ein Build an einer Datei außerhalb
  der eigenen Karte (paralleler Kollege): nicht anfassen, 2 min warten, neu bauen, nach dem dritten Mal melden. K11 (`./build.sh` + 1 h Messung) läuft allein.
- **Zwischenstände:** nach jeder Karte `swift test` ganz grün. Nach K4 gibt es das Board im Code, aber noch keinen Knopf dafür (nur Start mit
  `agentsBoardPinned = true` öffnet es). Nach K5 ist das Board bedienbar, läuft aber im Blasen-Takt 3 s (Messen erst nach K6/K10).

## Regeln für alle Karten (aus `CLAUDE.md`/`docs/PROJECT-STATE.md` §3, gelten wörtlich)

- Oberflächentexte Englisch, Kommentare Deutsch wie im Bestand. Keine neue Abhängigkeit, kein Netzwerk-Code, kein `TimelineView`.
- **SwiftUI ändert nie selbst die Fenstergröße:** `sizingOptions = [.intrinsicContentSize]`, Größe nur über `watchContentSize` → `fitToContent`.
  Jeder Zustand, der die Höhe ändert, liegt im Modell **und** in der Beobachtungsliste des Fensters. Höhenänderungen nie mit `withAnimation`.
- Fenster wächst nie über den Bildschirm (Deckel `agentListCeiling`). Liste friert unter dem Zeiger ein (bestehend, nicht anfassen).
- Farben: Zustand = Ampel, Menge = Weiß abgestuft (`Nebula.ink`/`body`/`mute`), Warnung = ein Bernstein. Keine neue Farbe.
- E15: Transkripte nur lesen, wenn eine sichtbare Oberfläche Agenten zeigt (Blase oder sichtbares Board); verdeckt/gesperrt = wie zu.
- Nicht committen (macht der Chat). Nur die in der Karte genannten Dateien ändern. Snapshots ansehen:
  `HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home HEADROOM_SNAPSHOTS=/tmp/headroom-mu1 swift test --filter SnapshotTests`, PNGs mit Read öffnen.

---

## K1 – Zählung: Kopfzeile und Codex/agy in der Zahl

- **Ziel:** Dashboard-Kopf sagt „n chats · n agents working · n waiting for you“; die Menüleisten-Zahl zählt interaktive Codex/agy-Chats mit Prozess-Tätigkeit mit (E9).
  Warum: Codex/agy-**Läufe** (`codex-run:`/`agy-run:`) stecken heute schon über `runningAgents` in `subagentCount`; es fehlen nur die interaktiven
  Codex/agy-Chats (`status == nil`, `busyCount` zählt nur `.busy`), und der Kopf nennt keine Zahl.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentsCountTests`; Diff-Stichprobe `AgentsView.swift` (Kopf), Snapshot `agents-*.png` ansehen.
- **Dateien:** neu `Sources/Headroom/AgentsCount.swift`, neu `Tests/HeadroomTests/AgentsCountTests.swift`; geändert `Sources/Headroom/AgentSampler.swift`
  (`AgentSummary`, Ende von `measure`), `Sources/Headroom/MonitorModel.swift` (nur `applyAgents`: `AIWorking(chats: $0.workingChats, …)`),
  `Sources/Headroom/AgentsView.swift` (`AgentsDashboard.header`). Nicht anfassen: `MenuBarImages.swift` (Text „n agents“ und Tooltip bleiben, O1).
- **Vorbild:** `AgentsLayout.toolCounts` (reine Funktion über lokale + Fernzeilen), Tests wie `AgentsLayoutTests`.
- **Lesepaket:** Vertrag oben; `AgentSampler.swift` Z. 1–60 und `measure` (≈ Z. 149–228); `AgentClassifier.swift` `struct AgentReport` (≈ Z. 50–64);
  `AgentClassifier.swift` Z. 355–390 (Lauf- und Codex-Zeilen); `AgentTranscript.swift` `enum AgentActivityRules` bis `processActivity`; `AgentsLayout.swift` Z. 1–120, 199–260; `AgentsView.swift` Z. 172–323;
  `MonitorModel.swift` `applyAgents` (≈ Z. 1232–1252); `Tests/HeadroomTests/AgentsLayoutTests.swift` Z. 1–60.
- **Regeln der Zählung (fest):**
  - **Nie ein Chat:** `kind == .leftRunning` und Zeilen mit id-Präfix `"codex-run:"` oder `"agy-run:"` (`AgentClassifier`, Codex/agy-Läufe; ihre
    `runningAgents = runs.count` steckt schon in `subagentCount` – als Chat gezählt wäre es doppelt). Ihre `runningAgents` zählen weiter bei `agents`.
  - Lokal arbeitend im Kopf (`isWorkingChat`): Claude (`kind == .chat(.claude)`) nur bei `status == .busy`; Codex/agy (`kind == .chat(.codex|.agy)`) bei
    `status == .busy` oder (`status == nil` und `activity != nil`).
  - Menüleiste (`workingChats`): Claude nur `status == .busy`; Codex/agy bei `status == .busy` oder (`status == nil` und `processActivity(names: memberPIDs → names) != nil`).
    `measure` baut `names` aus den `processes` und übergibt sie an `AgentSummary(report:processNames:)`.
  - **Claude-Chat ohne Sitzung** (`status == nil`): zählt in Kopf **und** Menüleiste **nicht** als arbeitend (gleiche Regel an beiden Stellen, auch wenn `activity` gesetzt ist).
  - `agents` = Summe `runningAgents` lokal + `subagents ?? 0` fern. `waiting` = lokale Chats mit `groups[id] == .waiting` (nur lokal; `AgentStatus` kennt nur
    `busy`/`idle`, Fernzeilen liefern kein „waiting“ – keinen Fernpfad dafür bauen oder testen).
  - Fern arbeitend: `status == "busy"`. Kopf folgt dem Reiter: All = alle Abschnitte (Summe), This Mac = lokal, `<alias>` = dieser Rechner (Inhalt wie `tabContents`).
  - Text: `"1 chat"`/`"n chats"`, `" · 1 agent working"`/`" · n agents working"`, `" · n waiting for you"` nur bei n > 0. Beispiel: `4 chats · 4 agents working · 1 waiting for you`; `0 chats · 0 agents working`.
- **Aussehen (fest):** Kopf `VStack(alignment: .leading, spacing: 2)`, Rahmenhöhe **44** statt 34. Zeile 1 (Höhe 22): „AI agents“ 13 pt semibold `Nebula.ink`, `Spacer`
  (rechts später Knöpfe, K5/K8). Zeile 2 (Höhe 16): Zählung 11 pt `Nebula.body`, `lineLimit(1)`, `.truncationMode(.tail)`, `Spacer(minLength: 8)`, „Memory“ wie heute
  (11 pt `Nebula.mute`, Breite `AgentColumns.memory`, rechtsbündig). `.padding(.trailing, 6)` bleibt.
- **Testbefehl:** `swift test --filter AgentsCountTests`, danach `swift test`.
- **Testfälle (zuerst, rot):** `testClaudeBusyCountsAsChat`; `testCodexWithBuildProcessCountsInMenuBar` (names mit `swiftc`); `testCodexWithoutActivityDoesNotCount`;
  `testLeftRunningNeverCounts`; `testRunRowsNeverCountAsChat` (`codex-run:`/`agy-run:` mit `swiftc` in names und `activity` gesetzt → Kopf und Menüleiste 0 Chats,
  `agents` = ihre `runningAgents`); `testClaudeWithoutSessionSameInHeaderAndMenuBar` (`status == nil`, `activity` gesetzt → beide 0);
  `testAgentsSumIncludesRemoteSubagents`; `testWaitingFromLocalGroups`; `testTextSingularPlural` (1 chat/1 agent working);
  `testTextOmitsWaitingAtZero`; `testSummaryDefaultsKeepOldCount` (ohne names: Codex zählt 0, Claude busy zählt).
- **Fertig wenn:** `swift test` → `Executed … tests, with 0 failures`; Snapshot `testRenderAgentsDashboard` zeigt die zweite Kopfzeile ohne Abschneiden bei 3 Chats.
- **Grenzen/Verboten:** Menüleisten-Text, Tooltip, `AgentsLayout.signal` und Gruppen nicht ändern. Keine Transkript-Lesung für die Zählung.
  **Stoppsignal:** Wenn `measure` die Namen nur über eine zweite Prozessabfrage bekäme – nicht raten, melden.
- **Risiko:** niedrig. **Größe:** 5 Dateien, ≈ 25 Aufrufe.

## K2 – Board-Lage: reine Funktionen (Einrasten, Wiederherstellen, Merken)

- **Ziel:** E5 als testbare reine Funktionen, bevor ein Fenster sie benutzt. Warum: Lage über Neustart und fehlenden Monitor ist der Kern von „immer sichtbar“.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter BoardPlacementTests`; `BoardPlacement.swift` lesen (≤ 120 Zeilen).
- **Dateien:** neu `Sources/Headroom/BoardPlacement.swift`, neu `Tests/HeadroomTests/BoardPlacementTests.swift`. Sonst nichts.
- **Vorbild:** `RemoteHostList` (reine Funktionen über `UserDefaults`, strenges Lesen) und `Tests/HeadroomTests/RemoteHostListTests.swift`.
- **Lesepaket:** Vertrag oben; `Sources/Headroom/RemoteHostList.swift`; `Tests/HeadroomTests/RemoteHostListTests.swift` Z. 1–60.
- **Regeln (fest):** Koordinaten wie AppKit (y nach oben), gespeichert wird die **obere linke Ecke**.
  - `save`: Dictionary `["x": Double, "top": Double, "screen": Int]` (screen fehlt bei nil) unter `agentsBoardFrame`.
  - `load`: nur Dictionary mit endlichen Zahlen `x`, `top`, `|Wert| ≤ 100 000`; `screen` optional, 0…UInt32.max; sonst nil.
  - `restored`: Bildschirm mit gespeicherter Kennung, sonst der erste der Liste; ohne `saved` → `fallback` auf dem ersten Bildschirm, dessen
    sichtbare Fläche den Punkt enthält (sonst erster). Danach hineinschieben: `x` in `[minX, maxX − width]`, `top` in `[minY + height, maxY]`;
    ist das Fenster höher als die Fläche, `top = maxY`; breiter, `x = minX`.
  - `snapped`: liegt die linke, rechte oder obere Kante ≤ 12 pt neben der sichtbaren Kante, genau darauf; sonst unverändert. **Unten rastet nie ein**
    (Abweichung 9): eine untere Kante nahe `minY` bleibt, wo sie ist.
  - `isPinned`/`setPinned`: Bool unter `agentsBoardPinned`, Default false.
- **Testbefehl:** `swift test --filter BoardPlacementTests`.
- **Testfälle (zuerst):** `testSaveLoadRoundTrip`; `testLoadRejectsGarbage` (String, NaN, 1e9, fehlendes `top`); `testRestoreOnSavedScreen`;
  `testRestoreMissingScreenFallsBackToFirst`; `testRestorePushesInside` (Monitor kleiner geworden); `testRestoreTallerThanScreenSticksToTop`;
  `testSnapLeftAndTopWithin12`; `testNoSnapAt13`; `testSnapRightUsesWidth`; `testBottomEdgeDoesNotSnap` (untere Kante 5 pt über `minY` → Punkt unverändert);
  `testPinnedDefaultFalse`. Eigene `UserDefaults(suiteName:)` je Test, danach `removePersistentDomain`.
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** kein AppKit-Fenster, kein `NSScreen` im Code (Bildschirme kommen als Parameter). **Stoppsignal:** keine.
- **Risiko:** niedrig. **Größe:** 2 Dateien, ≈ 15 Aufrufe.

## K3 – Takt-Stufe „angeheftet“: reine Regeln und Fernabfrage

- **Ziel:** E8/§9 als Regeln: Stufe `pinned` (10 s, Toleranz 2 s), Berührung hält 30 s den Blasen-Takt, verdeckt/Bildschirm aus/gesperrt = wie zu;
  Fernabfrage angeheftet 15 s **mit** `--agents`. Warum: sonst liefe je Host alle 5 s ssh und das Board läge dauerhaft bei 3 s.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter BoardCadenceTests` und `--filter RemoteMonitorTests`; Diff-Stichprobe `RemoteMonitor.interval`.
- **Dateien:** geändert `Sources/Headroom/AgentSampler.swift` (nur `enum AgentCadence` und darunter neu `BoardDemand`, `BoardVisibility`),
  `Sources/Headroom/RemoteMonitor.swift` (`interval`, `wantsAgents`, `setDemand`, Konstante); neu `Tests/HeadroomTests/BoardCadenceTests.swift`;
  geändert `Tests/HeadroomTests/RemoteMonitorTests.swift` (neuer Test neben `testCadence`). Nicht anfassen: `MonitorModel.swift` (Verdrahtung = K6).
- **Vorbild:** `AgentCadence.mode(itemShown:dashboardOpen:remoteDemand:)` und `RemoteMonitorTests.testCadence`.
- **Lesepaket:** Vertrag oben; `AgentSampler.swift` Z. 19–51; `RemoteMonitor.swift` Z. 1–150; `RemoteMonitorTests.swift` Z. 1–90 und `testCadence`;
  `AgentSamplerTests.swift` `testCadence`.
- **Regeln (fest):** `mode(itemShown:bubbleShowsAgents:board:remoteDemand:)`: ohne Item → `remoteDemand ? .background : .off`; Blase zeigt Agenten oder
  `board == .touched` → `.foreground`; `board == .shown` → `.pinned`; sonst `.background`. `BoardDemand.of`: nicht offen → `.closed`; offen und nicht sichtbar →
  `.hidden`; `touchedAt` mit `0 ≤ now − touchedAt < 30` → `.touched`; sonst `.shown`. `readsTranscripts` nur `.foreground`/`.pinned`.
  Remote: `interval` nil wie heute, wenn `!(itemsShown || dashboardOpen || pinned)`; `dashboardOpen` → 5; `pinned` → 15; sonst 15 ohne Agenten. `wantsAgents = dashboardOpen || pinned`.
- **Testbefehl:** `swift test --filter BoardCadenceTests`, dann `swift test --filter RemoteMonitorTests`, dann `swift test`.
- **Testfälle (zuerst):** `testPinnedIntervalTenToleranceTwo`; `testBoardShownIsPinned`; `testTouchedIsForegroundFor30s` (29,9 s → foreground, 30 s → pinned);
  `testHiddenBoardIsBackground` (kein Transkript: `readsTranscripts == false`); `testBubbleWinsOverBoard`; `testNoItemNoBoardCadence`;
  `testFutureTouchIsNotTouched` (touchedAt in der Zukunft → shown); `testVisibilityReasons` (occluded + lock, ein Grund weg → weiter unsichtbar);
  Remote `testPinnedCadence` (pinned → 15 und `wantsAgents`; pinned+dashboard → 5; pausiert → nil). Alte Tests bleiben unverändert grün.
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** alte `mode`-Überladungen nicht entfernen; Pausen-Logik (`pauseReasons`) nicht ändern. **Stoppsignal:** Wenn ein `switch` über
  `AgentCadence` außerhalb dieser Dateien ohne `default` bricht – Stelle melden, nicht selbst in fremden Dateien ändern.
- **Risiko:** niedrig. **Größe:** 4 Dateien, ≈ 25 Aufrufe.

## K4 – Board-Fenster: zweite Instanz, Lage merken, Wiederöffnen

- **Ziel:** E4/E5: `FloatingWindow.agentsBoard` zeigt immer die Agenten (nicht `model.metric`), mit **derselben** Größenmechanik; Lage über Neustart.
  Warum: heute schaltet jeder Item-Klick das angeheftete Fenster um oder schließt es.
- **Ausführer:** `umsetzer` opus high (Fenstermechanik mit Absturzgeschichte, sieben Abstürze).
- **Abnahme:** `swift test`; Diff `FloatingWindow.swift` lesen: `sizingOptions`, `fitToContent`, `watchContentSize` unverändert im Prinzip; App starten mit
  `defaults write com.headroom.app agentsBoardPinned -bool true` → Board erscheint (Chat-Stichprobe am Gerät, optional).
- **Dateien:** geändert `Sources/Headroom/FloatingWindow.swift`, `Sources/Headroom/MonitorModel.swift` (Abschnitte `// MARK: Agenten` – `agentsBoardOpened/Closed`,
  `syncAgentsDashboard`, `fitAgentListToScreen` – und `showAIItem`-`didSet`), `Sources/Headroom/SharedViews.swift` (nur `enum ContentWindow`),
  `Sources/Headroom/HeadroomApp.swift` (nur der `DispatchQueue.main.async`-Block nach `controller.install()`). Nicht anfassen: `TransientPanel.swift`, `PopoverView.swift`, `AgentsView.swift`.
- **Vorbild:** `FloatingWindow` selbst (Mechanik nicht neu erfinden: `intrinsicContentSize`, `fitToContent` mit oberer linker Ecke, `repositioning`/`movedByUser`/`resizingContent`).
- **Lesepaket:** Vertrag oben; `FloatingWindow.swift` ganz (255); `SharedViews.swift` Z. 195–215; `MonitorModel.swift` Z. 385–400, 1075–1112, 1220–1270, 1312–1327;
  `HeadroomApp.swift` Z. 55–90; `BoardPlacement.swift` (K2); `TransientPanel.swift` Z. 385–400 (`KeyablePanel`).
- **Umsetzung (fest):**
  - `FloatingContent`; `private init(content:)`; `shared = .surface`, `agentsBoard = .agentsBoard`. Controller `NSHostingController<AnyView>`;
    Inhalt `.surface` → `FloatingRoot` (wie heute), `.agentsBoard` → neues `private struct AgentsBoardRoot` (hält `let model`, **kein** `@ObservedObject`):
    `AgentsView(model:explain:)` mit `explain` = leer (K5 ersetzt), `.environment(\.agentsSurface, .board)`, `.background(Nebula.void)`,
    `.environment(\.colorScheme, .dark)`, `.clipShape(BubbleShape(arrowX: nil))`, Rand-Overlay wie `FloatingRoot`. `AgentsSurface` + `EnvironmentKey` in dieser Datei.
  - Lage Board: `BoardPlacement.restored(load(.standard), size:, screens: NSScreen.screens → (NSScreenNumber, visibleFrame), fallback:)`, Fallback = heutiger Anker
    (Blase oben links, sonst unter dem Item). Nach Nutzerbewegung (`windowDidMove` mit gedrückter Taste): 0,3 s nach dem letzten Move, wenn
    `NSEvent.pressedMouseButtons == 0`: `snapped` anwenden (über `place`), dann `save` (obere linke Ecke + Bildschirmkennung). Nur für `.agentsBoard`.
  - Zählen: `.surface` wie heute `popoverOpened/Closed`; `.agentsBoard` → `model.agentsBoardOpened()/agentsBoardClosed()` (gleiche `counted`-Logik, kein `popoverOpened`).
  - Board-`open` schließt die Blase **nicht**. `bringToFront()` = `orderFrontRegardless()`.
  - Beobachtungsliste Board: `$agentReserve`, `$agentListCeiling`, `$agentsTab`, `$remoteHosts`, `$expandedAgentChats`. `fitToContent` Board ruft nur
    `MonitorModel.shared.fitAgentListToScreen(window: panel, board: true)`; Surface wie heute (Default-Parameter).
  - `pinAgentsBoard(model:)`: `agentsBoard.open(model:)` (falls zu), `BoardPlacement.setPinned(true, .standard)`, dann `TransientPanel.shared.close()`, und
    `FloatingWindow.shared.close()` wenn offen und `model.metric == .agents`. Reihenfolge so, damit der Fallback-Anker die Blase noch sieht. `unpinAgentsBoard()`: `setPinned(false)`, `close()`.
  - Modell: `agentsBoardOpen` setzen, `syncAgentsDashboard()`: sichtbar = `agentsDashboardVisible(...) || agentsBoardOpen`. `fitAgentListToScreen(window:board:)`: zusätzlich
    `guard board == agentsBoardOpen`; `ContentWindow.listCeiling(currentListHeight:window:)`. `showAIItem` aus → `FloatingWindow.unpinAgentsBoard()`.
  - Deckel gegen das richtige Fenster: `ContentWindow.current` bleibt `FloatingWindow.shared.window ?? TransientPanel.shared.window` und liefert **nie** das Board;
    das Board übergibt immer sein eigenes `panel`. Die Rechnung von `listCeiling` wandert unverändert in die reine `ceiling(frame:visible:currentListHeight:)`
    (`max(MonitorModel.minimumListHeight, frame.maxY − visible.minY − (frame.height − currentListHeight) − 8)`); `listCeiling` ruft sie mit `window.frame`/`screen.visibleFrame`.
  - Start: im vorhandenen async-Block nach `controller.install()`: `if model.showAIItem, BoardPlacement.isPinned(.standard) { FloatingWindow.agentsBoard.open(model: model) }`.
- **Testbefehl:** `swift test`.
- **Testfälle (zuerst):** neue reine statische Funktion `MonitorModel.agentsShown(bubble: Bool, boardOpen: Bool) -> Bool` (Kern von `syncAgentsDashboard`);
  Tests in `Tests/HeadroomTests/BoardPlacementTests.swift` (Datei aus K2, ergänzen; damit 5 Dateien): `testAgentsShownWithBoardOnly`, `testAgentsShownWithBubbleOnly`, `testNothingShown`;
  `testCeilingUsesGivenFrame` (zwei Rahmen verschiedener Oberkante auf derselben Fläche → verschiedene Deckel, Wert = Formel oben) und
  `testCeilingNeverBelowMinimum` (Fenster am unteren Rand → `minimumListHeight`).
  Abnahme-Diff: jeder Aufruf von `fitAgentListToScreen` mit `board: true` übergibt das Board-`panel`, keiner verlässt sich auf `ContentWindow.current`.
- **Fertig wenn:** `swift test` → `with 0 failures`; Release-Build `swift build -c release` ohne Warnung in den geänderten Dateien.
- **Grenzen/Verboten:** kein `.preferredContentSize`, kein Größensetzen aus SwiftUI, kein `ignoresMouseEvents`, keine Änderung an `fitToContent`-Logik für `.surface`.
  **Stoppsignal:** Wenn `NSHostingController<AnyView>` die Größenmessung ändert (Snapshot/Fenster springt) oder ein Layout-Rekursions-Absturz auftritt – nicht umbauen, melden.
- **Risiko:** mittel; empfohlen `zweitblick` auf den Diff (Fenster/Absturzpfad). **Größe:** 4 Dateien (+1 Test), ≈ 40 Aufrufe.

## K5 – Board bedienen: Pin/Schließen, Item-Klicks, Settings aus dem Board, Zeilengrenze

- **Ziel:** Pin-Knopf im Kopf (Blase → Board), Schließen im Board; Klick auf das AI-Item holt das Board nach vorn; andere Items öffnen ihre Blase, das Board bleibt;
  Settings/Erklärseite öffnen die Blase; `All` im Board bis 40 Zeilen (§9). Warum: E4/E6, Abnahmekriterium „Board bleibt bei Klick auf andere Items“.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentsVisibleRowsTests`; Snapshot `agents-board.png` ansehen; Diff `MenuBarController.select(metric:)`.
- **Dateien:** geändert `Sources/Headroom/AgentsView.swift` (`AgentsDashboard` Kopf/Fuß/Parameter, `AgentsView`), `Sources/Headroom/AgentsLayout.swift` (`allRows`, `visibleRows`),
  `Sources/Headroom/MenuBarController.swift` (`select(metric:)`, neue `func openBubbleFromBoard(page: Page)`), `Sources/Headroom/MonitorModel.swift`
  (nur `refreshAgentVisibleRows`: Limit nach `agentsBoardOpen`), `Tests/HeadroomTests/AgentsVisibleRowsTests.swift`; Snapshot-Fall in `Tests/HeadroomTests/SnapshotTests.swift`.
  Nicht anfassen: `FloatingWindow.swift` (nur benutzen).
- **Vorbild:** Pin-Knopf `NebulaView.swift` um Z. 1544–1565 (Symbolwahl, Größe), `AgentsDashboard.icon`.
- **Lesepaket:** Vertrag oben; `AgentsView.swift` Z. 172–323, 780–830; `AgentsLayout.swift` Z. 199–298; `MenuBarController.swift` Z. 640–790;
  `NebulaView.swift` Z. 1540–1570; `MonitorModel.swift` Z. 1631–1641; `AgentsVisibleRowsTests.swift`; `SnapshotTests.swift` Z. 78–100, 247–270, 296–346.
- **Aussehen (fest):** Zeile 1 des Kopfs rechts: Knopf 20×20, Symbol 12 pt `Nebula.body` – Blase `pin` (Hilfe „Keep on screen“), Board `xmark` (Hilfe „Close board“).
  Beide Knöpfe tragen dazu `.accessibilityLabel` mit genau diesem Text (K11 klickt „Close board“ per `osascript`).
  Fuß unverändert; im Board öffnen Zahnrad/Fragezeichen die Blase.
- **Umsetzung (fest):** `AgentsView` liest `@Environment(\.agentsSurface)` und reicht `surface`, `onPin` an `AgentsDashboard` (`surface: AgentsSurface = .bubble`, `onPin: () -> Void = {}`,
  `allRowsLimit`). Blase: `onPin = { FloatingWindow.pinAgentsBoard(model: model) }`; Board: `{ FloatingWindow.unpinAgentsBoard() }`. Board-Fuß:
  `AppDelegate.menuBar?.openBubbleFromBoard(page: .settings / .explanation)`. `openBubbleFromBoard`: ist eine Blase oder `FloatingWindow.shared` offen → nur `model.page = page`;
  sonst `model.metric == .agents` → `.ram`, dann `page` setzen und `TransientPanel.shared.open(model:from: dotsItem?.button, anchorScreenX: anchorScreenX(for: model.metric))`.
  `select(metric:)` als **erste** Prüfung (nach `adoptMenuBarArrangement()`): `metric == .agents && FloatingWindow.agentsBoard.isOpen` → `bringToFront()`, return.
  Limit: Board `AgentsLayout.maxAllRowsBoard` (40), Blase 8 – in `AgentsDashboard.combined`, `AgentsView.visibleRows`, `refreshAgentVisibleRows`.
- **Testbefehl:** `swift test --filter AgentsVisibleRowsTests`, dann `swift test`, dann Snapshots.
- **Testfälle (zuerst):** `testAllRowsLimitDefaultIsEight`; `testAllRowsBoardLimitForty` (45 Zeilen → 40 + more 5); `testVisibleRowsUsesLimit`.
  Snapshot neu `testRenderAgentsBoard` → `agents-board.png` (surface `.board`, 3 Chats, All mit mbp).
- **Fertig wenn:** `swift test` → `with 0 failures`; `agents-board.png` zeigt `xmark`, Blasen-Snapshot `pin`; Kopf 44 pt in beiden.
- **Grenzen/Verboten:** Verhalten für Watt/Temperatur/Batterie/Punkte-Items unverändert, außer dass das Board offen bleibt. Keine Logik in `FloatingWindow.swift`.
  **Stoppsignal:** Wenn `AppDelegate.menuBar` aus der Ansicht nicht erreichbar ist (Isolation/Zugriff) – melden.
- **Risiko:** mittel (Klickmatrix). **Größe:** 5 Dateien + Snapshot-Fall, ≈ 40 Aufrufe.

## K6 – Takt verdrahten: angeheftet, berührt, verdeckt, gesperrt

- **Ziel:** Die Regeln aus K3 im Modell: Board sichtbar → 10 s mit Transkript; berührt → 30 s Blasen-Takt; verdeckt/Bildschirm aus/gesperrt → wie zu (kein Transkript),
  letzter Bericht bleibt stehen; Fernabfrage 15 s mit `--agents`. Warum: Budget E8.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test`; Diff `updateAgentCadence`, `tickAgents`, `updateRemoteDemand` lesen.
- **Dateien:** geändert `Sources/Headroom/MonitorModel.swift` (`// MARK: Agenten`: `updateAgentCadence`, `tickAgents`, `agentsBoardOpened/Closed`; `// MARK: Fernrechner (M-N1)`:
  `updateRemoteDemand`), `Sources/Headroom/FloatingWindow.swift` (nur `.agentsBoard`: `windowDidChangeOcclusionState`, Hover/Ereignis-Monitor in `AgentsBoardRoot`/`open`/`close`).
  Ergänzt `Tests/HeadroomTests/BoardCadenceTests.swift` (aus K3, siehe Testfälle).
- **Vorbild:** `agentsDashboardOpened` (Muster „misst `updateAgentCadence` schon“), `RemoteMonitor.observe` (Pausengründe aus Workspace/Distributed Notifications).
- **Lesepaket:** Vertrag oben; `MonitorModel.swift` Z. 488–500, 1075–1252, 1631–1645; `AgentSampler.swift` Z. 19–80 (nach K3); `RemoteMonitor.swift` Z. 30–100;
  `FloatingWindow.swift` ganz (nach K4).
- **Umsetzung (fest):** Modell hält `boardVisibility = BoardVisibility()`, `boardTouchedAt: Date?` (beides **nicht** `@Published`). In `agentsBoardOpened` Beobachter registrieren
  (`screensDidSleep/Wake` → "screen", `com.apple.screenIsLocked/Unlocked` → "lock"), in `agentsBoardClosed` entfernen und `boardVisibility` zurücksetzen.
  `agentsBoardOcclusionChanged(visible:)` setzt "occluded". Jede Änderung → `agentsBoardVisibilityChanged()`: `let before = agentCadence; updateAgentCadence();`
  wenn `before == .background` und jetzt `.pinned`/`.foreground` → `tickAgents()` (bei `.off` misst `updateAgentCadence` selbst).
  `updateAgentCadence`: `board = BoardDemand.of(open: agentsBoardOpen, visible: boardVisibility.isVisible, touchedAt: boardTouchedAt, now: Date())`,
  `bubble = agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric:, page:)`; Modus aus der neuen `mode`-Funktion. `updateRemoteDemand`:
  `dashboardOpen: bubble || board == .touched`, `pinned: board == .shown`.
  `tickAgents`: `keepReport: agentCadence.readsTranscripts && showAIItem`; liest nicht und `agentsDashboardOpen` → `applyAgents(summary:, report: agentReport)` (alter Bericht bleibt).
  `agentsBoardTouched()`: < 1 s seit letzter Berührung → nichts; sonst `boardTouchedAt = now`, und wenn `agentCadence == .pinned` → `updateAgentCadence()`.
  Rückfall nach 30 s geschieht im nächsten `tickAgents` (ruft `updateAgentCadence`). Fenster: `.onContinuousHover { if case .active = $0 { model.agentsBoardTouched() } }`
  in `AgentsBoardRoot`, dazu `NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel])`, nur `event.window === panel`, Ereignis unverändert zurückgeben;
  beim Schließen entfernen. `windowDidChangeOcclusionState`: `model.agentsBoardOcclusionChanged(visible: panel.occlusionState.contains(.visible))`.
- **Testbefehl:** `swift test`.
- **Testfälle:** Die Regeln sind in K3 getestet. Hier zusätzlich als reine statische Funktion in `MonitorModel` und Test in `BoardCadenceTests` (Datei aus K3, ergänzen):
  `MonitorModel.heldReport(readsTranscripts: Bool, dashboardOpen: Bool, fresh: AgentReport?, held: AgentReport?) -> AgentReport?` –
  `testHiddenBoardKeepsLastReport`, `testClosedDropsReport`, `testReadingUsesFresh`.
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** Blasen-Takt 3 s und Hintergrund 15 s unverändert; `QueryState`-Fernbedarf unverändert; keine Timer zusätzlich zum Agenten-Timer.
  **Stoppsignal:** Wenn ein lokaler Ereignis-Monitor Klicks im Board verschluckt oder Quit/Aufklappen nicht mehr ankommen – melden.
- **Risiko:** mittel; empfohlen `zweitblick` auf den Diff (E15: kein Transkript bei verdecktem Board). **Größe:** 2–3 Dateien, ≈ 35 Aufrufe.

## K7 – Board-Höhe: wächst sofort, schrumpft nach 60 s oder Nutzeraktion

- **Ziel:** E4 „Höhe“: Im Board schrumpft die Reserve nach 60 s geringerem Bedarf oder nach Aufklappen/Zuklappen/Reiterwechsel; die obere Kante bleibt (K4).
  Warum: grow-only ließe ein Dauerfenster für immer hoch.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentsReserveTests`; Diff `growAgentReserve` (Zeiger-Prüfung vor `settled`).
- **Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (`struct AgentsReserve`), `Sources/Headroom/MonitorModel.swift` (`applyAgents`, `toggleAgentChat`, `agentsTab`-`didSet`,
  `growAgentReserve`); neu `Tests/HeadroomTests/AgentsReserveTests.swift`. Nicht anfassen: `FloatingWindow.swift` (nur `FloatingWindow.agentsBoard.window` lesen).
- **Vorbild:** `AgentsReserve.grown(to:)` und `AgentGroupMemory` (Zeit als Parameter).
- **Lesepaket:** Vertrag oben; `AgentsLayout.swift` Z. 1–70, 145–168; `MonitorModel.swift` Z. 470–480, 1183–1195, 1232–1252, 1672–1677.
- **Regeln (fest):** `settled`: `needed` in Zeilen **oder** `appsLine` größer → `grown`, `lowSince = nil`. Gleich → unverändert, `lowSince = nil`. Kleiner:
  `pointerInside` → **immer** `current` (nie unter dem Zeiger schrumpfen), `lowSince` = `userAction ? .distantPast : (lowSince ?? now)` – nach dem
  Verlassen schrumpft der nächste Aufruf dann sofort bzw. nach Ablauf der 60 s; sonst `userAction` → `needed`, nil; sonst `lowSince ?? now`;
  `now − lowSince ≥ 60` → `needed`, nil; sonst `current`. Zeiger: im Modell `FloatingWindow.agentsBoard.window?.frame.contains(NSEvent.mouseLocation) ?? false`
  zum Zeitpunkt des Aufrufs (nicht Hover – Abweichung 8). Ein Aufruf erfolgt in jedem Tick, also spätestens 10 s nach dem Verlassen. Modell: nur bei `agentsBoardOpen`;
  `needed = AgentsLayout.needed(visibleRows: agentVisibleRows, appsLine: <wie AgentsView.appsLine>)`. Nutzeraktion (Toggle, Reiter, K8-Schalter) setzt
  `reserveUserActionPending = true`; der nächste `growAgentReserve`-Aufruf der Ansicht wendet `settled(..., userAction: true)` an und löscht das Flag; spätestens der nächste Tick löscht es.
  Blase: unverändert nur `grown`.
- **Testbefehl:** `swift test --filter AgentsReserveTests`, dann `swift test`.
- **Testfälle (zuerst):** `testGrowsImmediately`; `testStaysForFiftyNineSeconds`; `testShrinksAtSixty`; `testUserActionShrinksAtOnce`; `testRiseResetsLowSince`; `testAppsLineCounts`;
  `testPointerInsideNeverShrinks` (90 s geringer Bedarf, Zeiger drin → `current`); `testUserActionUnderPointerShrinksAfterLeaving` (drin → `current`, danach draußen → `needed`);
  `testPointerInsideStillGrows`.
- **Fertig wenn:** `swift test` → `with 0 failures`.
- **Grenzen/Verboten:** keine Animation; `AgentsLayout.slots/listHeight` unverändert. **Stoppsignal:** Pendeln der Höhe im Snapshot/Test (Reserve wechselt je Tick) – melden.
- **Risiko:** niedrig–mittel. **Größe:** 3 Dateien, ≈ 25 Aufrufe.

## K8 – „Immer aufgeklappt“

- **Ziel:** E7: Schalter im Kopf (Blase und Board), `agentsKeepExpanded`; Chats der Gruppen „working“/„waiting“ mit laufenden Agenten sind aufgeklappt; von Hand zugeklappte
  bleiben zu, bis sie die Gruppe wechseln. Warum: Pflichtangaben „wer/Modell/Aufgabe“ der Agenten ohne Klicken.
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter KeepExpandedTests`; Snapshot mit Schalter an.
- **Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (neue `keepExpanded`), `Sources/Headroom/MonitorModel.swift` (Einstellung bei den anderen `@Published`-Einstellungen,
  `applyAgents`, `toggleAgentChat`), `Sources/Headroom/AgentsView.swift` (Kopf-Knopf, Parameter), `Sources/Headroom/FloatingWindow.swift` (nur `$agentsKeepExpanded` in die
  Board-Beobachtungsliste und in die der Fläche), neu `Tests/HeadroomTests/KeepExpandedTests.swift`. `TransientPanel.swift`: **gleiche eine Zeile** in seine Beobachtungsliste – damit 6 Dateien;
  zulässig, weil beide Änderungen je eine Zeile sind.
- **Vorbild:** `AgentsLayout.pruneExpanded`; Einstellung wie `agentsTab` (UserDefaults im `didSet`).
- **Lesepaket:** Vertrag oben; `AgentsLayout.swift` Z. 1–160, 225–298; `MonitorModel.swift` Z. 470–490, 560–570, 1183–1252, 1631–1641, 1672–1677;
  `AgentsView.swift` Z. 172–323, 395–450, 780–820;
  `FloatingWindow.swift` `watchContentSize`; `TransientPanel.swift` Suche nach `agentListCeiling` (Beobachtungsliste).
- **Regeln (fest):** `keepExpanded`: `collapsedNext = collapsed.filter { groups[$0.key] == $0.value }`; `auto = chats` mit Gruppe working/waiting und `runningAgents > 0`;
  `expanded = pruneExpanded((current ∪ auto) − collapsedNext.keys, chats)`. Modell hält `collapsedAgentChats: [String: AgentGroup]` (nicht published); bei Schalter an:
  Zuklappen eines aufgeklappten Chats → `collapsed[id] = Gruppe`; Aufklappen → Eintrag weg. In `applyAgents` nach den Gruppen anwenden (nur Schalter an). Schalter aus → `collapsed` leeren,
  `expanded` bleibt wie es ist. Umschalten zählt als Nutzeraktion (K7).
  - **Reiter All** (mit mbp der Standard-Reiter): `allRows(..., expanded:)` hängt hinter jeden **lokalen** aufgeklappten Chat dessen `.agent`/`.more`-Zeilen in derselben
    Form wie `AgentsLayout.rows` (gleiche Reihenfolge, gleiche `.more`-Regel); das Limit (8/40) zählt nur Chat- und Fernzeilen, Agentenzeilen kommen dazu.
    `visibleRows(..., expanded:)` zählt im Reiter All (auch im Zweig ohne Fernrechner) die Agentenzeilen mit; `needed(visibleRows:appsLine:)` bleibt und bekommt so
    die richtige Zahl. `AgentsView`: `AgentsDashboard.combined` übergibt `expanded`, die All-Ansicht (`allRows != nil`) erlaubt Aufklappen lokaler Chats
    (`allowsExpansion`/`expanded` nicht mehr an `allRows == nil` gebunden; Fernzeilen nie). Modell: `refreshAgentVisibleRows` und `AgentsView.visibleRows` übergeben `expandedAgentChats`.
  - **Kein Takt Verzug:** In `applyAgents` werden neue `expanded` **und** die passende Reserve im selben Durchlauf gesetzt: zuerst `keepExpanded` rechnen,
    daraus `agentVisibleRows = visibleRows(..., expanded: neu)` und `agentReserve` wachsen lassen (`grown`, bzw. im Board `settled` aus K7), **danach**
    `expandedAgentChats` zuweisen – alles synchron auf dem Hauptfaden vor dem Rücksprung, damit `fitToContent` beide Änderungen in einem Lauf sieht.
    Dasselbe beim Umschalten des Schalters.
- **Aussehen (fest):** Kopf Zeile 1 rechts, **links** vom Pin/`xmark`, Abstand 8: Symbol `rectangle.expand.vertical` 12 pt, 20×20; an `Nebula.ink`, aus `Nebula.mute`; Hilfe „Keep chats expanded“.
- **Testbefehl:** `swift test --filter KeepExpandedTests`, dann `swift test`.
- **Testfälle (zuerst):** `testWorkingWithAgentsExpands`; `testIdleStaysCollapsed`; `testLeftRunningNeverExpands`; `testManualCollapseHolds`; `testCollapseEndsOnGroupChange`;
  `testWithoutRunningAgentsNotExpanded` (Abweichung 6); `testSettingPersists` (UserDefaults-Suite); `testAllRowsIncludeExpandedAgents` (lokaler Chat mit 2 Agenten
  aufgeklappt → Chat, 2 Agentenzeilen, dann Fernzeilen); `testAllRowsLimitCountsOnlyChats` (8 Chats + 2 Agentenzeilen → 10 Zeilen, `more` 0);
  `testVisibleRowsAllCountsExpanded` (mit und ohne Fernrechner); `testRemoteRowsNeverExpand`; `testReserveGrowsInSameApplyAsKeepExpanded`
  (reine Hilfsfunktion des Layouts oder Modells, die `(expanded, reserve)` zusammen liefert: Reserve deckt die neuen Agentenzeilen schon im ersten Ergebnis).
- **Fertig wenn:** `swift test` → `with 0 failures`; Snapshot mit Schalter an zeigt Agentenzeilen unter dem arbeitenden Chat.
- **Grenzen/Verboten:** `pruneExpanded` nicht ändern. **Stoppsignal:** Höhe springt beim Umschalten (Fenster folgt nicht) – melden, nicht mit Animation kaschieren.
- **Risiko:** mittel (Höhe im Standard-Reiter All). **Größe:** 6 Dateien (zwei davon je 1 Zeile), ≈ 45 Aufrufe. Empfohlen `zweitblick` auf den Diff (Höhe/Reserve).

## K9 – „Wann“: seit wann ein Chat arbeitet oder wartet

- **Ziel:** §2a „Wann – jetzt“: Detailzeile endet bei working/waiting mit „for 6 min“. Warum: letzte fehlende Pflichtangabe „jetzt“ (Abweichung 5).
- **Ausführer:** `umsetzer` sonnet high.
- **Abnahme:** `swift test --filter AgentSinceTests`; Snapshot.
- **Dateien:** geändert `Sources/Headroom/AgentsLayout.swift` (`AgentGroupMemory`, `detail`, neue `sinceText`), `Sources/Headroom/MonitorModel.swift` (`applyAgents`: `agentSinceMinutes`),
  `Sources/Headroom/AgentsView.swift` (Parameter bis `AgentChatRow`), neu `Tests/HeadroomTests/AgentSinceTests.swift`, Snapshot-Fall in `SnapshotTests.swift` (Werte setzen).
- **Vorbild:** `AgentGroupMemory.groups(for:now:)`; `AgentsLayout.detail`.
- **Lesepaket:** Vertrag oben; `AgentsLayout.swift` Z. 1–140; `MonitorModel.swift` Z. 1232–1252 und `tickAgents`/`heldReport` (nach K6); `AgentsView.swift` Z. 387–480, 589–740; `SnapshotTests.swift` Z. 78–140.
- **Regeln (fest):** `since[id]` wird gesetzt, wenn ein **schon gesehener** Chat die Gruppe wechselt (`now`); beim ersten Sehen kein Eintrag; fehlende ids vergessen. Modell: Minuten
  `Int(now − since) / 60` nur für Gruppen working/waiting, `@Published` nur bei Änderung. `sinceText`: nil → nil; 0 → „for <1 min“; < 60 → „for n min“; sonst „for h h“ bzw. „for h h m min“.
  Anhängen an `detail` mit „ · “. Fern- und left-running-Zeilen: nie.
  - **Nach gehaltenem Bericht** (K6: Board verdeckt/gesperrt/Bildschirm aus, `heldReport` lieferte den alten Bericht): der Wechsel wurde nicht beobachtet.
    Modell merkt `agentReportHeld = true`, solange gehalten wird; der erste frische Bericht danach ruft `groups(for:now:resumed: true)`: Chats, deren Gruppe
    sich gegenüber dem gehaltenen Stand geändert hat, bekommen **keinen** `since`-Eintrag (bestehender wird gelöscht) – wie erstes Sehen, keine Angabe.
    Unveränderte behalten ihren Eintrag. Danach `agentReportHeld = false`.
- **Testbefehl:** `swift test --filter AgentSinceTests`, dann `swift test`.
- **Testfälle (zuerst):** `testFirstSightingHasNoSince`; `testGroupChangeSetsSince`; `testHoldDoesNotResetSince` (working-Hysterese 10 s); `testTextFormats` (0, 6, 60, 65 min);
  `testIdleShowsNothing`; `testChangeAfterHeldReportHasNoSince` (working → gehalten 20 min → waiting: kein „for <1 min“, `since` fehlt);
  `testUnchangedAfterHeldReportKeepsSince`.
- **Fertig wenn:** `swift test` → `with 0 failures`; Snapshot zeigt „… · for 6 min“ ohne Umbruch.
- **Grenzen/Verboten:** keine Uhr in der Ansicht (kein `Date()` im View-Body). **Stoppsignal:** keine.
- **Risiko:** niedrig. **Größe:** 5 Dateien, ≈ 25 Aufrufe.

## K10 – Neuzeichnen nur bei geänderten Daten

- **Ziel:** Die Agenten-Ansicht zeichnet nur neu, wenn sich etwas **Angezeigtes** ändert (messung-mu0: ≈ 160 ms je 10 s Neuzeichnen, auch ohne geänderte Zeilen);
  der 1-s-Takt der Kopfwerte („This Mac“) löst **kein** Neuzeichnen aus. Warum: größter Posten im Budget 1,5 %; Ziel ≤ 2 Neuzeichnungen je 10 s angeheftet (K11 belegt).
- **Ausführer:** `umsetzer` opus high (Beobachtungsfluss SwiftUI, leicht falsch zu machen: veraltete Anzeige).
- **Abnahme:** `swift test --filter AgentsFeedTests`; Diff `AgentsView` (kein `@ObservedObject var model` mehr), Diff `refreshAgentsFeed` (Kopfwerte nur aus `agentsHead`).
- **Dateien:** neu `Sources/Headroom/AgentsFeed.swift`, neu `Tests/HeadroomTests/AgentsFeedTests.swift`; geändert `Sources/Headroom/MonitorModel.swift` (`let agentsFeed`,
  `refreshAgentsFeed()`, Abo in `agentsDashboardOpened/Closed`), `Sources/Headroom/AgentsView.swift` (nur `struct AgentsView`). Nicht anfassen: `AgentsDashboard`, Snapshots-Code.
- **Vorbild:** `applyAgents` („nur bei Änderung setzen“); `FloatingWindow.watchContentSize` (Combine-Abo auf dem Hauptfaden).
- **Lesepaket:** Vertrag oben; `AgentsView.swift` Z. 780–880; `MonitorModel.swift` Z. 240–260, 1075–1112, 1232–1252, 1631–1641; `AgentsLayout.swift` Z. 186–196 (`memoryHeader`);
  `FloatingWindow.swift` `watchContentSize`; `Tests/HeadroomTests/SnapshotTests.swift` Z. 30–60, 247–270.
- **Umsetzung (fest):** `AgentsFeedState: Equatable` enthält alles, was `AgentsView` heute vom Modell liest: `head: AgentsHeadValues` (Kopf „This Mac“: `ramStep`, `computeStep`,
  `computePercent` **auf ganze Prozent gerundet**, `usedBytes` **auf 0,1 GiB gerundet** (wie `memoryHeader`), `totalBytes`, `watts`, `cores`), `report`, `reserve`, `groups`,
  `expanded`, `armedID`, `listCeiling`, `agentsTab`, `remoteHosts`, `remoteStates`, `keepExpanded`, `sinceMinutes`. `AgentsFeed.publish(_:)` setzt nur bei `!=` und zählt dann `publishCount += 1`.
  - **Kopfwerte nur im Agenten-Takt:** Das Modell hält `private var agentsHead: AgentsHeadValues`, gesetzt **nur** in `applyAgents` (Agenten-Takt: Blase 3 s, Board 10 s,
    berührt 3 s) und einmal in `agentsDashboardOpened`. `refreshAgentsFeed()` nimmt den Kopf **aus `agentsHead`**, nie live aus `ramStep`/`displayCPU` usw. Damit ergibt der
    1-s-`objectWillChange` (Sampler, displayCPU über 2 Takte) einen gleichen Zustand → kein `publish`. Kein eigenes Kopf-Observable (würde den Kopf jede Sekunde neu zeichnen).
  - Modell: in `agentsDashboardOpened` einmal `refreshAgentsFeed()` und `feedWatcher = objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshAgentsFeed() }`
    (**`DispatchQueue.main`, nicht `RunLoop.main`** – wie `FloatingWindow.watchContentSize`; RunLoop.main stockt im Tracking-Modus, z. B. beim Scrollen); in `agentsDashboardClosed` Abo weg.
  - Logzeile je `publish` für K11: `Logger(subsystem: "com.headroom.app", category: "feed").notice("publish")` (`import os`, keine neue Abhängigkeit).
  - `AgentsView`: `let model: MonitorModel` (nicht beobachtet), `@ObservedObject var feed: AgentsFeed`; `init(model:explain:)` setzt `feed = model.agentsFeed`; alle Werte aus `feed.state`,
    Aktionen weiter über `model`.
- **Testbefehl:** `swift test --filter AgentsFeedTests`, dann `swift test`, dann Snapshots (alle Agenten-PNGs unverändert gegenüber K9).
- **Testfälle (zuerst):** `testRoundingHidesJitter` (CPU 41,2 → 41,4 % und RAM ±20 MB → gleicher Zustand); `testVisibleChangePublishes` (Prozent 41 → 42);
  `testEqualStateDoesNotFire` (Zähler auf `objectWillChange` bleibt 0); `testReportChangePublishes`.
  **Über `AgentsView` mit Modelländerung** (nicht nur Snapshot von `AgentsDashboard`; Muster `SnapshotTests`: `MonitorModel.shared`, `NSHostingView(rootView: AgentsView(...))`,
  `agentsDashboardOpened()`, RunLoop kurz laufen lassen, am Ende `agentsDashboardClosed()`): `testViewFollowsTabAndExpandChange` (Reiter bzw. `expandedAgentChats` ändern →
  `feed.state` folgt, `publishCount` +1); `testOneSecondHeadValuesDoNotPublish` (nur CPU/RAM-Werte des Modells ändern, 3× → `publishCount` unverändert);
  `testHeadValuesFollowAgentTick` (danach `applyAgents`-Weg → Kopf im `feed.state` neu, genau ein `publish`). Ist `MonitorModel.shared` im Test dafür nicht steuerbar
  (Werte nur `private(set)` ohne Testweg) – Stoppsignal unten.
- **Fertig wenn:** `swift test` → `with 0 failures`; Snapshots ohne sichtbaren Unterschied.
- **Grenzen/Verboten:** keine Quantisierung der Zeilenwerte im Bericht (nur Kopfwerte); keine zweite Wahrheit für Höhe/Reserve. **Stoppsignal:** Wenn ein Wert in der Ansicht nach einer
  Änderung stehen bleibt (z. B. Quit-Scharfschaltung, Reiter) – nicht mit zusätzlichen `@ObservedObject` flicken, melden. Ebenso melden, wenn der Modell-Test
  nur über eine neue öffentliche Setter-API ginge.
- **Risiko:** mittel (veraltete Anzeige). **Größe:** 4 Dateien, ≈ 40 Aufrufe. Empfohlen `zweitblick` auf den Diff.

## K11 – Messkarte: 1 h angeheftet

- **Ziel:** Abnahme E8: 1 h Board angeheftet, sichtbar: CPU ≤ 1,5 % eines Kerns (30-s-Mittel), Footprint-**Mittel** ≤ 40 MB und Spitze ≤ 60 MB, Neuzeichnungen
  ≤ 2 je 10 s (K10); WindowServer-Delta; Neuzeichnen-Anteil per `sample`. Danach Board schließen **ohne Neustart** und 10 min geschlossen: CPU ≤ 1 %.
  Dazu die Gerätekriterien „Board bleibt bei Klick auf andere Items“ und „Lage übersteht Neustart“ per `osascript`. Ergebnis in `docs/architektur/messung-mu1.md`.
  Die Blase misst K11 **nicht**; ihr Stand (offen 2,5 % / 37 MB, nach Öffnen 35 MB) wird nur als bekannt aus `messung-mu0.md` genannt.
- **Ausführer:** `umsetzer` sonnet high (läuft allein, keine Builds parallel).
- **Abnahme:** `messung-mu1.md` lesen: Tabelle mit Zahlen je 10 min, Urteil je Grenze, beide Gerätekriterien mit Befehl und Ausgabe, Rohdaten-Ordner vorhanden.
- **Dateien:** neu `docs/architektur/messung-mu1.md`, neu `docs/architektur/messung-mu1/` (Rohdaten: `reihe.csv`, `footprint-*.txt`, `sample-*.txt`, `ws-*.txt`). Kein Quellcode.
- **Vorbild:** `docs/architektur/messung-mu0.md` und `messung-ma1e.md` (Methode: `ps -o time` über 90 s / 30-s-Fenster, `footprint`, `sample <pid> 10`, `top -l 31 -s 1` für WindowServer).
- **Lesepaket:** `docs/architektur/messung-mu0.md`, `docs/architektur/messung-ma1e.md`, `docs/architektur/messung-ml2.md`, `build.sh`.
- **Ablauf (fest):**
  1. `./build.sh` (Release). Alte Instanz `osascript -e 'quit app "Headroom"'`; `defaults write com.headroom.app agentsBoardPinned -bool true`; `open Headroom.app`, 10 s warten.
  2. **Klick-Prüfung** (Item 4 = AI): Fensterliste vorher `osascript -e 'tell application "System Events" to tell process "Headroom" to get {name, position, size} of every window'`;
     dann nacheinander `osascript -e 'tell application "System Events" to tell process "Headroom" to click menu bar item N of menu bar 2'` für N = 1, 2, 3 (je 2 s warten,
     danach Fensterliste erneut lesen, dann die Blase mit `osascript -e 'tell application "System Events" to key code 53'` schließen). Erfüllt, wenn das Board-Fenster
     (Position/Größe wie vorher) nach jedem Klick noch in der Liste steht. Dann N = 4: Fensterliste danach hat **genau so viele** Fenster wie vorher (keine Blase,
     keine zweite Kopie) und das Board an derselben Position.
  3. **Neustart-Prüfung:** Board per Hand-Ziehen ist nicht automatisierbar; daher: `defaults read com.headroom.app agentsBoardFrame` und Fensterposition lesen, `quit`, `open`,
     10 s warten, beides erneut lesen. Erfüllt, wenn `agentsBoardFrame` unverändert ist und die Fensterposition gleich (±1 pt). Fehlt `agentsBoardFrame` (nie verschoben),
     vorher einmal per `osascript … set position of window 1 to {200, 60}` setzen – erzeugt das keinen Eintrag, das als Einschränkung nennen, nicht nachbessern.
  4. **1 h angeheftet**, Board sichtbar (nicht verdecken). Mess-Skript im Hintergrund (Scratch-Ordner, `run_in_background`): je 10 min (t = 0…60) CPU-Mittel über 30 s und 90 s,
     `footprint`, Zahl arbeitender Chats (`headroom-query --agents` lokal, falls im Bundle/PATH vorhanden; sonst Spalte „unbekannt“ und als Einschränkung nennen),
     **Neuzeichnungen je 10 s** = `log show --predicate 'subsystem == "com.headroom.app" AND category == "feed"' --last 10m | grep -c publish` geteilt durch 60.
     Footprint zusätzlich jede Minute (für Mittel und Spitze). Bei t = 30 `sample <pid> 10` (SwiftUI/Core-Animation-ms je 10 s gegen 160 ms aus M-Ü0).
     WindowServer: 30 s Board sichtbar, 30 s Board verdeckt (anderes Fenster davor).
  5. **Geschlossen ohne Neustart:** Board schließen per `osascript -e 'tell application "System Events" to tell process "Headroom" to click (first button of entire contents of window 1 whose description is "Close board")'`
     (Label aus K5), prüfen, dass das Fenster weg ist, dann 10 min CPU (30-s-Fenster) und Footprint messen. Kein Neustart.
- **Fertig wenn:** `messung-mu1.md` enthält: Tabelle (Zeit, CPU 30 s, CPU 90 s, Footprint, Neuzeichnungen je 10 s, arbeitende Zeilen), Footprint-Mittel und -Spitze über 1 h,
  Sample-Anteile, WindowServer-Delta, geschlossen danach (ohne Neustart), Klick- und Neustart-Prüfung mit Befehl und Ausgabe, Absatz „Blase: bekannter Stand, nicht gemessen“;
  Urteil „erfüllt/verfehlt“ je Grenze (CPU 1,5 %, Mittel 40 MB, Spitze 60 MB, ≤ 2 Neuzeichnungen je 10 s, geschlossen 1 %); weniger als 3 arbeitende Zeilen werden als Einschränkung genannt.
- **Grenzen/Verboten:** keinen Code ändern, keine Grenze umdeuten. **Stoppsignal:** Wird eine Grenze verfehlt – Zahlen aufschreiben, **nicht** nachbessern, melden
  (Entscheidung beim Nutzer, E8). Fehlt die Bedienungshilfen-Berechtigung für `osascript` oder `sample`, findet `osascript` das Board-Fenster oder den Knopf
  „Close board“ nicht, oder liefert `log show` keine `publish`-Zeilen – nicht raten, melden.
- **Risiko:** niedrig (nur messen). **Größe:** 2 neue Dateien + Rohdaten, ≈ 40 Aufrufe, Laufzeit ≈ 85 min.

## Abnahme des Meilensteins (Konzept §10, Zeile M-Ü1)

| Kriterium | Karte |
|---|---|
| Board bleibt bei Klick auf andere Items | K5, K11 (`osascript`, Items 1–4) |
| Lage übersteht Neustart | K2, K4, K11 (`agentsBoardFrame` und Fensterlage vor/nach Neustart) |
| 1 h angeheftet ≤ 1,5 % / Footprint-Mittel ≤ 40 MB, Spitze ≤ 60 MB; danach zu ≤ 1 % ohne Neustart | K6, K10, K11 |
| Snapshots | K1, K5, K8, K9 |
| Pflichtangaben §2a „jetzt“: wer, Modell · Stufe, Aufgabe, wann, Last | Bestand + K9 |
| Neuzeichnen nur bei geänderten Daten, belegt | K10, K11 |
| Kopfzeile, Codex/agy in der Zahl | K1 |
| Blase offen 2,5 % / 37 MB, 35 MB nach Öffnen | nicht Teil (bekannter Stand, E8); K11 nennt ihn nur |

## Offen

Nichts offen. Entschieden (Hauptchat 2026-11-16): Fragen 1 und 4 bleiben wie geplant („so lassen“); 2 → K8 (All mit aufgeklappten Agentenzeilen, kein Takt Verzug);
3 → K9 (Wechsel nach gehaltenem Bericht = erstes Sehen); 5 → Abweichung 9 / K2 (Einrasten nie unten).
