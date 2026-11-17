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
/// - **Nicht** `AgentToolColor.claude/codex/agy` (Orange, Grün, Blau): Magenta, Himmelblau und Indigo sind
///   deutlich davon getrennt (kleinster ΔE ≈ 35 bei Indigo zu agy-Blau, aber um den Faktor ~2,7 dunkler).
/// - **Nicht** der Warn-Bernstein `Nebula.alert`: kein Gelb/Orange im Satz (kleinster ΔE ≈ 74).
/// - Die Stufe bleibt ohne Farbe lesbar: Balkenhöhe und Beschriftung „Opus high“ tragen sie allein.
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

    /// Schriftfarbe mit gutem Kontrast auf dem Ton: dunkel auf den hellen, hell auf Indigo und Grau.
    static func label(on model: ModelAlias?) -> Color {
        switch model {
        case .fable, .opus, .sonnet: return Nebula.void
        case .haiku, .other, nil: return Nebula.ink
        }
    }
}

/// Feste Maße der Zeile „Streifen“ (K8, Fest). Zusammen höchstens 40 pt: 2 + 12 + 3 + 3·4 + 2·2 = 33.
private enum HistoryGeometry {
    static let top: CGFloat = 2
    static let band: CGFloat = 12
    static let gap: CGFloat = 3
    static let laneHeight: CGFloat = 4
    static let laneGap: CGFloat = 2
    static let labelWidth: CGFloat = 64
    static let hatchStep: CGFloat = 4

    static var bandBottom: CGFloat { top + band }
    static var lanesTop: CGFloat { bandBottom + gap }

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
        case .low, .medium, nil: return 2
        case .high: return 3
        case .xhigh, .max: return 4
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

/// Zeile „Streifen“: Bahn 0 (Hauptchat) und bis zu drei Agent-Bahnen in einem `Canvas`.
struct AgentsTimelineRow: View, Equatable {
    let history: ChatHistory?
    let live: LiveState
    let agentsRunning: Bool
    let now: TimeInterval?
    let indent: CGFloat

    var hover: HistoryHover? = nil
    var onHover: (HistoryHover?) -> Void = { _ in }

    // Der Rückruf trägt keinen Zeicheninhalt und bleibt beim Vergleich außen vor.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.history == rhs.history && lhs.live == rhs.live
            && lhs.agentsRunning == rhs.agentsRunning && lhs.now == rhs.now
            && lhs.indent == rhs.indent && lhs.hover == rhs.hover
    }

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                Self.draw(&context, size: size, history: history, live: live, agentsRunning: agentsRunning, now: now, hover: hover)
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
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity in the last 60 minutes")
        .onDisappear { onHover(nil) }
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, history: ChatHistory?,
                             live: LiveState, agentsRunning: Bool, now: TimeInterval?, hover: HistoryHover?) {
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
            drawPhase(&context, phase, now: now, width: size.width, selected: hover?.agentID == nil && hover?.phase == phase)
        }
        for lane in history.lanes where (1...3).contains(lane.lane) {
            drawLane(&context, lane, now: now, width: size.width, selected: hover?.agentID == lane.agentID)
        }
        if history.hiddenAgents > 0 {
            let laneY = HistoryGeometry.lanesTop + 2 * (HistoryGeometry.laneHeight + HistoryGeometry.laneGap)
                + HistoryGeometry.laneHeight / 2
            let text = Text("+\(history.hiddenAgents)").font(.system(size: 9)).foregroundColor(Nebula.mute)
            context.draw(context.resolve(text), at: CGPoint(x: size.width, y: laneY), anchor: .trailing)
        }
    }

    private static func drawPhase(_ context: inout GraphicsContext, _ phase: Phase, now: TimeInterval, width: CGFloat, selected: Bool) {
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
            let tone = HistoryPalette.color(phase.model)
            context.fill(Path(bar), with: .color(tone.opacity(HistoryGeometry.opacity(phase.state))))
            if span >= HistoryGeometry.labelWidth {
                label(&context, phase, bar: bar)
            }
        }
    }

    /// „Opus high“ im Abschnitt. Ab 8 pt Balkenhöhe steht die Schrift im Balken (Kontrastfarbe);
    /// darunter ist im 12-pt-Band darüber Platz, dort steht sie auf dem dunklen Grund in `Nebula.body`
    /// (ein dunkler Ton wie Indigo wäre dort kaum lesbar; der Platz über dem Balken ordnet sie zu).
    private static func label(_ context: inout GraphicsContext, _ phase: Phase, bar: CGRect) {
        let words = [(phase.model ?? .other).display, phase.effort?.rawValue].compactMap { $0 }.joined(separator: " ")
        let inside = bar.height >= 8
        let color: Color
        let centre: CGFloat
        if inside {
            color = phase.state == .waiting ? Nebula.ink : HistoryPalette.label(on: phase.model)
            centre = bar.midY
        } else {
            color = Nebula.body
            centre = max(bar.minY - 4.5, 3.5)
        }
        var clipped = context
        clipped.clip(to: Path(CGRect(x: bar.minX, y: 0, width: bar.width, height: HistoryGeometry.bandBottom + 3)))
        let text = Text(words).font(.system(size: 8, weight: .semibold)).foregroundColor(color)
        clipped.draw(clipped.resolve(text), at: CGPoint(x: bar.minX + 3, y: centre), anchor: .leading)
    }

    private static func drawLane(_ context: inout GraphicsContext, _ lane: AgentLane, now: TimeInterval, width: CGFloat, selected: Bool) {
        let left = HistoryGeometry.x(lane.start, now: now, width: width)
        let right = HistoryGeometry.x(lane.end ?? now, now: now, width: width)
        guard right > left else { return }
        let thickness = HistoryGeometry.laneThickness(lane.effort)
        let top = HistoryGeometry.lanesTop + CGFloat(lane.lane - 1) * (HistoryGeometry.laneHeight + HistoryGeometry.laneGap)
        let bar = CGRect(x: left, y: top + (HistoryGeometry.laneHeight - thickness) / 2,
                         width: max(right - left, 1), height: thickness)
        context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(HistoryPalette.color(lane.model)))
        if selected {
            context.stroke(Path(roundedRect: bar.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 0.5),
                           with: .color(Nebula.ink), lineWidth: 1)
        }
    }

    /// Dünne Diagonalen in `Nebula.mute`, 4 pt Abstand, auf dem Raster der ganzen Zeile (Nachbarn laufen durch).
    private static func hatch(_ context: inout GraphicsContext, _ rect: CGRect) {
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
        clipped.stroke(path, with: .color(Nebula.mute), lineWidth: 0.75)
    }
}

/// Zeile „Achse + Summe“: Teilstriche mit Uhrzeit rechts, darunter eine Zeile Minuten je Modell und Stufe.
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

    private var hoverHeader: String? {
        guard let hover, let phase = hover.phase else { return nil }
        return (hover.agentID == nil ? "Main chat" : (agent?.type ?? "Agent"))
            + " · " + HistoryText.phaseHeader(phase, zone: zone)
    }

    private var historySummary: HistorySummary? {
        guard let history, let now else { return nil }
        let phases = HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now)
        return HistoryRules.summary(phases)
    }

    private var summary: String? {
        historySummary.map(HistoryText.summaryLine)
    }

    /// Summenzeile als Legende: vor jedem Modell-Segment ein Punkt in der Modellfarbe, sonst reiner Text.
    private var summaryLegend: Text? {
        guard let historySummary else { return nil }
        let segments = HistoryText.summarySegments(historySummary)
        guard !segments.isEmpty else { return Text("No activity in the last hour").foregroundStyle(Nebula.body) }
        var line = Text("")
        for (index, segment) in segments.enumerated() {
            if index > 0 { line = line + Text(" · ").foregroundStyle(Nebula.body) }
            if let model = segment.model {
                line = line + Text("● ").foregroundStyle(HistoryPalette.color(model))
            }
            line = line + Text(segment.text).foregroundStyle(Nebula.body)
        }
        return line
    }

    private var lowerLine: Text {
        if hover?.agentID != nil { return Text(agent?.description ?? summary ?? "") }
        if hover != nil { return Text(hoverPrompt ?? summary ?? "Reading the last hour…") }
        return summaryLegend ?? Text("Reading the last hour…")
    }

    /// Reiner Text der unteren Zeile für VoiceOver, ohne Farbpunkte.
    private var lowerLinePlain: String {
        if hover?.agentID != nil { return agent?.description ?? summary ?? "" }
        if hover != nil { return hoverPrompt ?? summary ?? "Reading the last hour…" }
        return summary ?? "Reading the last hour…"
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
            lowerLine
                .font(.system(size: 10))
                .foregroundStyle(summary == nil ? Nebula.mute : Nebula.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel(lowerLinePlain)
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
                .strokeBorder(Nebula.mute, lineWidth: 1)
                .frame(width: 7, height: 7)
                .frame(width: AgentColumns.status, height: CGFloat(AgentsLayout.rowHeight))
            VStack(alignment: .leading, spacing: 2) {
                (Text(agent.type).foregroundStyle(Nebula.body)
                    + Text(" " + agent.description).foregroundStyle(Nebula.mute))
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
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(highlighted ? 0.06 : 0.02)))
    }
}
