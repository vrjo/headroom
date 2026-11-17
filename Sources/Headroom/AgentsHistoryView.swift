import SwiftUI

// M-Ü2 K8: Streifen „Letzte 60 min“, Achse + Summe und beendete Agentenzeilen.
// Reine Gestaltung: Zahlen und Texte kommen aus `HistoryRules`/`HistoryText`/`AgentsLayout`;
// gezeichnet wird bei geänderten Eingaben und Hover, ohne Animation und ohne Zeitgeber.

/// Töne der Modelle im Streifen und in den Agent-Bahnen – die einzige Farbausnahme neben der Ampel.
///
/// Begründung (gerechnet in CIE-Lab, auch mit Simulation von Protan-, Deutan- und Tritan-Sehen):
/// - **Helligkeit gestaffelt**, damit Rot-Grün-Schwäche nichts verliert: relative Leuchtdichte
///   fable ≈ 0,85 · sonnet ≈ 0,54 · opus ≈ 0,32 · other ≈ 0,16 · haiku ≈ 0,09. Jede Stufe ist rund 1,6- bis 2-mal
///   so hell wie die nächste; die Farbtöne (Lavendel, Himmelblau, Magenta, Grau, Indigo) liegen zusätzlich
///   auf der Blau-Gelb-/Violett-Achse, die bei Protan/Deutan erhalten bleibt.
/// - Auf `Nebula.void` hat jeder Ton einen Abstand ΔE ≥ 43 (Grau am wenigsten, dafür ist es „other“).
/// - **Nicht** die Ampelfarben der Punkte (Grün/Gelb/Rot): kein Ton liegt in der Nähe (kleinster ΔE zu Rot: Magenta ≈ 52).
/// - Codex- und agy-Läufe stehen in ihrer Werkzeugfarbe im Streifen (Konzept M-Ü2b [B11]); Claude-Orange bleibt draußen.
///   ΔE-Werte: `messung-mu2b.md`, Abschnitt K6 Farbprüfung.
/// - **Nicht** der Warn-Bernstein `Nebula.alert`: kein Gelb/Orange im Satz (kleinster ΔE ≈ 74).
/// - Die Stufe bleibt ohne Farbe lesbar: Balkenhöhe (Legende „effort“), genau in der Unterzeile, den Agentenzeilen und unter der Maus.
enum HistoryPalette {
    static let fable = Color(red: 0xF2 / 255, green: 0xEA / 255, blue: 0xFF / 255)
    static let sonnet = Color(red: 0x56 / 255, green: 0xD2 / 255, blue: 0xEC / 255)
    static let opus = Color(red: 0xEE / 255, green: 0x66 / 255, blue: 0xC8 / 255)
    static let haiku = Color(red: 0x4B / 255, green: 0x3F / 255, blue: 0xC4 / 255)
    /// Unbekannte Modelle und Läufe ohne Modell.
    static let other = Color(red: 0x68 / 255, green: 0x6E / 255, blue: 0x7A / 255)

    static func color(_ model: ModelAlias?) -> Color {
        switch model {
        case .fable: return fable
        case .opus: return opus
        case .sonnet: return sonnet
        case .haiku: return haiku
        case .other, nil: return other
        }
    }

    /// Ton eines Punkts, einer Bahn oder eines Legendeneintrags: Modellton oder Werkzeugfarbe.
    static func color(_ tone: DotTone) -> Color {
        switch tone {
        case .model(let model): return color(model)
        case .tool(let tool): return AgentToolColor.color(for: .chat(tool)) ?? Nebula.body
        }
    }
}

enum HistoryGeometry {
    static let top: CGFloat = 2
    static let band: CGFloat = 12
    static let gap: CGFloat = 3
    static let laneHeight: CGFloat = 8
    static let laneGap: CGFloat = 3
    static let hatchStep: CGFloat = 4

    static var bandBottom: CGFloat { top + band }

    static func height(laneCount: Int) -> CGFloat {
        laneTop(laneCount) + laneHeight
    }

    static func laneTop(_ number: Int) -> CGFloat {
        bandBottom + gap + CGFloat(number - 1) * (laneHeight + laneGap)
    }

    /// Balkenhöhe der Bahn 0 je Stufe; ohne Stufe wie medium.
    static func barHeight(_ effort: Effort?) -> CGFloat {
        switch effort {
        case .low: return 4
        case .medium, nil: return 6
        case .high: return 8
        case .xhigh: return 10
        case .max: return 12
        }
    }

    /// Dicke der Agent-Bahnen je Stufe; ohne Stufe wie medium.
    static func laneThickness(_ effort: Effort?) -> CGFloat {
        switch effort {
        case .low: return 4
        case .medium, nil: return 5
        case .high: return 6
        case .xhigh, .max: return 8
        }
    }

    static func opacity(_ state: PhaseState) -> Double {
        switch state {
        case .working, .delegated: return 1
        case .waiting: return 0.3
        case .paused, .stale, .notLoaded: return 0
        }
    }

    static func x(_ time: TimeInterval, now: TimeInterval, width: CGFloat) -> CGFloat {
        let fraction = (time - (now - HistoryBuilder.window)) / HistoryBuilder.window
        return CGFloat(min(max(fraction, 0), 1)) * width
    }
}

/// Zeile „Streifen“: Bahn 0 (Hauptchat) und bis zu acht Agent-Bahnen in einem `Canvas`.
struct AgentsTimelineRow: View, Equatable {
    let history: ChatHistory?
    let live: LiveState
    let agentsRunning: Bool
    let now: TimeInterval?
    let indent: CGFloat
    /// Werkzeug der eigenständigen Zeile: ab `.codex` stehen die `.working`-Phasen in der Werkzeugfarbe.
    var tool: AgentTool = .claude

    var hover: HistoryHover? = nil
    var onHover: (HistoryHover?) -> Void = { _ in }

    // Der Rückruf trägt keinen Zeicheninhalt und bleibt beim Vergleich außen vor.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.history == rhs.history && lhs.live == rhs.live
            && lhs.agentsRunning == rhs.agentsRunning && lhs.now == rhs.now
            && lhs.indent == rhs.indent && lhs.hover == rhs.hover && lhs.tool == rhs.tool
    }

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                Self.draw(&context, size: size, history: history, live: live, agentsRunning: agentsRunning, now: now,
                          hover: hover, tool: tool)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    guard let history, let now else { onHover(nil); return }
                    onHover(AgentsLayout.historyHit(x: point.x, y: point.y, width: geometry.size.width,
                        phases: HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now),
                        lanes: history.lanes, now: now))
                case .ended:
                    onHover(nil)
                }
            }
        }
        .padding(.leading, indent)
        .padding(.trailing, 6)
        .frame(height: HistoryGeometry.height(laneCount: history?.laneCount ?? HistoryLanes.minimumCount))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity in the last 60 minutes")
        .onDisappear { onHover(nil) }
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, history: ChatHistory?,
                             live: LiveState, agentsRunning: Bool, now: TimeInterval?, hover: HistoryHover?,
                             tool: AgentTool) {
        var lines = Path()
        for fraction in [0.25, 0.5, 0.75] {
            let x = (size.width * fraction).rounded() + 0.5
            lines.move(to: CGPoint(x: x, y: 0))
            lines.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(lines, with: .color(Nebula.hair), lineWidth: 1)
        guard let history, let now else { return }

        let phases = HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now)
        for phase in phases {
            drawPhase(&context, phase, now: now, width: size.width, tool: tool,
                      selected: hover?.agentID == nil && hover?.phase == phase)
        }
        let laneCount = history.laneCount
        for lane in history.lanes where (1...laneCount).contains(lane.lane) {
            drawLane(&context, lane, now: now, width: size.width, selected: hover?.agentID == lane.agentID)
        }
        if history.hiddenAgents > 0 {
            let laneY = HistoryGeometry.laneTop(laneCount) + HistoryGeometry.laneHeight / 2
            let text = context.resolve(Text("+\(history.hiddenAgents)").font(.system(size: 9)).foregroundColor(Nebula.mute))
            let y = min(laneY, size.height - text.measure(in: size).height / 2)
            context.draw(text, at: CGPoint(x: size.width, y: y), anchor: .trailing)
        }
    }

    private static func drawPhase(_ context: inout GraphicsContext, _ phase: Phase, now: TimeInterval, width: CGFloat,
                                  tool: AgentTool, selected: Bool) {
        let left = HistoryGeometry.x(phase.start, now: now, width: width)
        let right = HistoryGeometry.x(phase.end, now: now, width: width)
        let span = max(right - left, 0.5)
        defer {
            if selected {
                let height: CGFloat
                switch phase.state {
                case .working, .delegated, .waiting: height = HistoryGeometry.barHeight(phase.effort)
                case .paused, .stale, .notLoaded: height = HistoryGeometry.band
                }
                let bar = CGRect(x: left, y: HistoryGeometry.bandBottom - height, width: span, height: height)
                context.stroke(Path(bar.insetBy(dx: 0.5, dy: 0.5)), with: .color(Nebula.ink), lineWidth: 1)
            }
        }
        switch phase.state {
        case .paused:
            return
        case .stale, .notLoaded:
            hatch(&context, CGRect(x: left, y: HistoryGeometry.top, width: span, height: HistoryGeometry.band))
        case .working, .delegated, .waiting:
            let height = HistoryGeometry.barHeight(phase.effort)
            let bar = CGRect(x: left, y: HistoryGeometry.bandBottom - height, width: span, height: height)
            let tone = tool != .claude && phase.state == .working
                ? HistoryPalette.color(.tool(tool)) : HistoryPalette.color(phase.model)
            context.fill(Path(bar), with: .color(tone.opacity(HistoryGeometry.opacity(phase.state))))
        }
    }

    private static func drawLane(_ context: inout GraphicsContext, _ lane: AgentLane, now: TimeInterval, width: CGFloat, selected: Bool) {
        let tone = HistoryPalette.color(lane.tone)
        let top = HistoryGeometry.laneTop(lane.lane)
        func outline(_ bar: CGRect) {
            guard selected else { return }
            context.stroke(Path(roundedRect: bar.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 0.5),
                           with: .color(Nebula.ink), lineWidth: 1)
        }
        // Nur Claude-Bahnen bekommen ohne eigene Stücke einen durchgehenden Block.
        for segment in AgentsLayout.laneBlocks(lane, now: now) {
            let left = HistoryGeometry.x(segment.start, now: now, width: width)
            let right = HistoryGeometry.x(segment.end ?? lane.end ?? now, now: now, width: width)
            guard right > left else { continue }
            let span = max(right - left, 1)
            switch segment.state {
            case .working:
                let thickness = HistoryGeometry.laneThickness(segment.effort)
                let bar = CGRect(x: left, y: top + (HistoryGeometry.laneHeight - thickness) / 2, width: span, height: thickness)
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(tone))
                outline(bar)
            case .waiting:
                let thickness = HistoryGeometry.laneThickness(nil)
                let bar = CGRect(x: left, y: top + (HistoryGeometry.laneHeight - thickness) / 2, width: span, height: thickness)
                context.fill(Path(roundedRect: bar, cornerRadius: 1),
                             with: .color(tone.opacity(HistoryGeometry.opacity(.waiting))))
                outline(bar)
            case .stale:
                // Wie `drawPhase` `.stale`: volle Höhe des Platzes (dort das Band, hier die Bahn), Schraffur im Ton der Bahn.
                let bar = CGRect(x: left, y: top, width: span, height: HistoryGeometry.laneHeight)
                hatch(&context, bar, color: tone)
                outline(bar)
            }
        }
    }

    /// Dünne Diagonalen in `Nebula.mute`, 4 pt Abstand, auf dem Raster der ganzen Zeile (Nachbarn laufen durch).
    private static func hatch(_ context: inout GraphicsContext, _ rect: CGRect, color: Color = Nebula.mute) {
        var clipped = context
        clipped.clip(to: Path(rect))
        let step = HistoryGeometry.hatchStep
        var path = Path()
        var x = ((rect.minX - rect.height) / step).rounded(.down) * step
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += step
        }
        clipped.stroke(path, with: .color(color), lineWidth: 0.75)
    }
}

/// Zeile „Achse + Summe“: Teilstriche mit Uhrzeit rechts, darunter eine Zeile Minuten je Modell.
struct AgentsSummaryRow: View, Equatable {
    let history: ChatHistory?
    let live: LiveState
    let agentsRunning: Bool
    let now: TimeInterval?
    let indent: CGFloat

    var hover: HistoryHover? = nil
    var agent: SubagentInfo? = nil
    var hoverPrompt: String? = nil
    var zone: TimeZone = .current

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.history == rhs.history && lhs.live == rhs.live
            && lhs.agentsRunning == rhs.agentsRunning && lhs.now == rhs.now
            && lhs.indent == rhs.indent && lhs.hover == rhs.hover
            && lhs.agent == rhs.agent && lhs.hoverPrompt == rhs.hoverPrompt
            && lhs.zone == rhs.zone
    }

    private var hoveredLane: AgentLane? {
        guard let id = hover?.agentID else { return nil }
        return history?.lanes.first { $0.agentID == id }
    }

    /// Zeile 1 und Zeile 2 des Lauf-Hovers aus `HistoryText.runHover`.
    private var runHoverLines: [String]? {
        guard let lane = hoveredLane, lane.tool != .claude, let now else { return nil }
        return HistoryText.runHover(lane, agent: agent, now: now)
    }

    private var hoverHeader: String? {
        if let lines = runHoverLines { return lines[0] }
        if let lane = hoveredLane, let now {
            return HistoryText.agentLaneHeader(name: agent?.type ?? "Agent", model: lane.model?.display,
                                               effort: lane.effort?.rawValue, seconds: (lane.end ?? now) - lane.start)
        }
        guard hover?.agentID == nil, let phase = hover?.phase else { return nil }
        return "Main chat · " + HistoryText.phaseHeader(phase, zone: zone)
    }

    private var historySummary: HistorySummary? {
        guard let history, let now else { return nil }
        let phases = HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now)
        return HistoryRules.summary(phases)
    }

    private var summary: String? {
        historySummary.map(HistoryText.summaryLine)
    }

    /// Hover-Text, wenn die Maus einen Abschnitt oder eine Bahn trifft; sonst nil ([D3]: dann gilt die Summe).
    private var hoverText: String? {
        if let lines = runHoverLines { return lines[1].isEmpty ? nil : lines[1] }
        if hover?.agentID != nil { return agent?.description }
        return hover != nil ? hoverPrompt : nil
    }

    /// Zeile 2: Hover-Text, sonst die Summe in drei Fassungen ([D3], erste, die passt), sonst „Reading…“.
    @ViewBuilder
    private var secondLine: some View {
        if let hoverText {
            Text(hoverText)
        } else if let history, !history.runTotals.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(HistoryText.runSummaryLines(history.runTotals).enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
            }
        } else if let historySummary {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(HistoryText.summaryLines(historySummary).enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
            }
        } else {
            Text("Reading the last hour…")
        }
    }

    /// Rechter Rand der Achse: mit Verlauf und „jetzt“ die Uhrzeit, sonst nur „now“.
    private var nowLabel: String {
        guard history != nil, let now else { return "now" }
        return "now (\(HistoryText.clock(now, zone: zone)))"
    }

    var body: some View {
        let nowLabel = nowLabel
        VStack(alignment: .leading, spacing: 0) {
            if let hoverHeader {
                Text(hoverHeader)
                    .font(.system(size: 10))
                    .foregroundStyle(Nebula.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 14)
            } else {
                Canvas { context, size in
                    Self.drawAxis(&context, size: size, nowLabel: nowLabel)
                }
                .frame(height: 14)
                .accessibilityHidden(true)
            }
            secondLine
                .font(.system(size: 10))
                .foregroundStyle(summary == nil ? Nebula.mute : Nebula.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: 14, maxHeight: 14, alignment: .leading)
        }
        .padding(.leading, indent)
        .padding(.trailing, 6)
        .frame(height: CGFloat(AgentsLayout.rowHeight), alignment: .top)
    }

    private static func drawAxis(_ context: inout GraphicsContext, size: CGSize, nowLabel: String) {
        func draw(_ words: String, x: CGFloat, anchor: UnitPoint) {
            let text = Text(words).font(.system(size: 9).monospacedDigit()).foregroundColor(Nebula.mute)
            context.draw(context.resolve(text), at: CGPoint(x: x, y: size.height / 2), anchor: anchor)
        }
        draw("-60", x: 0, anchor: .leading)
        draw("-45", x: size.width * 0.25, anchor: .center)
        draw("-30", x: size.width * 0.5, anchor: .center)
        draw("-15", x: size.width * 0.75, anchor: .center)
        draw(nowLabel, x: size.width, anchor: .trailing)
    }
}

/// Beendeter Agent unter einem aufgeklappten Hauptchat: wie `AgentSubRow`, aber Ring statt Punkt und gedimmt.
struct AgentPastRow: View {
    let agent: SubagentInfo
    let lane: AgentLane?
    var now: TimeInterval? = nil
    var highlighted = false

    var body: some View {
        HStack(spacing: AgentColumns.gap) {
            Circle()
                .strokeBorder(HistoryPalette.color(AgentsLayout.agentDot(agent, lane: lane)).opacity(0.6), lineWidth: 1)
                .frame(width: 7, height: 7)
                .frame(width: AgentColumns.status, height: CGFloat(AgentsLayout.rowHeight))
            VStack(alignment: .leading, spacing: 2) {
                let title = AgentsLayout.agentTitle(agent)
                (Text(title.name).foregroundStyle(Nebula.body)
                    + Text(" " + title.rest).foregroundStyle(Nebula.mute))
                    .font(.system(size: 12))
                Text(AgentsLayout.pastAgentDetail(agent, lane: lane, now: now))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Nebula.mute)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, AgentColumns.indent)
        .padding(.trailing, 6)
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        .background(Rectangle().fill(Color.white.opacity(highlighted ? 0.04 : 0)))
    }
}
