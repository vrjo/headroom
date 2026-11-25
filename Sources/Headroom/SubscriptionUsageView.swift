import CoreFoundation
import Foundation
import SwiftUI

private func quotaPercent(_ value: Double?) -> String {
    guard let value else { return "—" }
    if value > 0 && value < 1 { return "<1%" }
    if value > 99 && value < 100 { return ">99%" }
    return (value / 100).formatted(.percent.precision(.fractionLength(0)))
}

actor UsageFiles {
    static let shared = UsageFiles()
    private let directory: URL
    private static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Headroom/Subscriptions", isDirectory: true)
    private static let controllerDatabase = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/LLM/Solo Codex/.solo/routing.sqlite")
    private let clock = ContinuousClock()
    private var lastRefresh: ContinuousClock.Instant?
    private var refreshing = false
    private var preferencesURL: URL { directory.appendingPathComponent("preferences.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory
    }

    func readCache() -> UsageCache {
        let url = directory.appendingPathComponent("usage.json")
        return (try? JSONDecoder().decode(UsageCache.self, from: Data(contentsOf: url))) ?? UsageCache()
    }

    private func readPreferences() throws -> [String: Any] {
        do {
            let data = try Data(contentsOf: preferencesURL)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return object
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
    }

    private func numericValue(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private func readGroup(_ group: RoutingRateGroup, from preferences: [String: Any]) -> [UsageProvider: Int] {
        let stored = preferences[group.rawValue] as? [String: Any] ?? [:]
        let legacy = preferences[group.rawValue] == nil ? preferences["weights"] as? [String: Any] : nil
        return Dictionary(uniqueKeysWithValues: UsageProvider.allCases.map { provider in
            if let legacy {
                return (provider, RoutingRates.legacyRate(numericValue(legacy[provider.rawValue])))
            }
            if let value = numericValue(stored[provider.rawValue]),
               (0...100).contains(value), value.rounded() == value {
                return (provider, Int(value))
            }
            return (provider, group.defaultRate(for: provider))
        })
    }

    func readRates() throws -> RoutingRates {
        let preferences = try readPreferences()
        var rates = RoutingRates()
        for group in RoutingRateGroup.allCases {
            rates.values[group] = readGroup(group, from: preferences)
        }
        return rates
    }

    func saveRate(_ value: Int, for provider: UsageProvider, in group: RoutingRateGroup) throws {
        try Task.checkCancellation()
        var preferences = try readPreferences()
        var rates = readGroup(group, from: preferences)
        rates[provider] = min(100, max(0, value))
        var stored = preferences[group.rawValue] as? [String: Any] ?? [:]
        for (provider, rate) in rates {
            stored[provider.rawValue] = rate
        }
        preferences[group.rawValue] = stored
        try savePreferences(preferences)
    }

    func readPolicy() throws -> ExecutionPolicy {
        var preferences = try readPreferences()
        let policy = try ExecutionPolicy(preferences: preferences)
        // Persist the normalized v1 values; only the executionPolicy key is touched.
        if !policy.isPersisted(in: preferences[ExecutionPolicy.key]) {
            var stored = preferences[ExecutionPolicy.key] as? [String: Any] ?? [:]
            for (key, value) in policy.object { stored[key] = value }
            preferences[ExecutionPolicy.key] = stored
            try savePreferences(preferences)
        }
        return policy
    }

    func savePolicyShare(_ value: Int, for share: ExecutionPolicy.Share) throws {
        try Task.checkCancellation()
        var preferences = try readPreferences()
        var policy = try ExecutionPolicy(preferences: preferences)
        policy[share] = value
        var stored = preferences[ExecutionPolicy.key] as? [String: Any] ?? [:]
        for (key, value) in policy.object { stored[key] = value }
        preferences[ExecutionPolicy.key] = stored
        try savePreferences(preferences)
    }

    private func savePreferences(_ preferences: [String: Any]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: preferences).write(to: preferencesURL, options: .atomic)
    }

    func readQuotaBlocks() -> [QuotaBlock]? {
        QuotaBlock.read(from: Self.controllerDatabase)
    }

    func readRuntimeSummary() -> SoloRuntimeSummary {
        SoloActivity.runtimeSummary(in: directory.deletingLastPathComponent().appendingPathComponent("SoloHistory"))
    }

    func refreshIfDue() async {
        guard !Task.isCancelled, !refreshing,
              lastRefresh.map({ $0.duration(to: clock.now) >= .seconds(120) }) ?? true else { return }
        lastRefresh = clock.now
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/subscription_usage.py")
        guard FileManager.default.isReadableFile(atPath: helper.path) else { return }
        refreshing = true
        defer { refreshing = false }
        await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [helper.path]
            process.terminationHandler = { _ in completion.resume() }
            do { try process.run() } catch { completion.resume() }
        }
    }
}

@MainActor
struct SubscriptionUsageView: View {
    var heightLimit: CGFloat
    @Environment(\.font) private var font
    @State private var expanded: Bool
    @State private var content: SubscriptionUsageContent
    private let live: Bool

    init(heightLimit: CGFloat = .greatestFiniteMagnitude) {
        self.heightLimit = heightLimit
        self.live = true
        _expanded = State(initialValue: false)
        _content = State(initialValue: SubscriptionUsageContent())
    }

    init(heightLimit: CGFloat = .greatestFiniteMagnitude, expanded: Bool, cache: UsageCache,
         weights: [String: Double], now: Date) {
        let policy = (try? ExecutionPolicy(preferences: ["weights": weights])) ?? .defaults
        self.init(heightLimit: heightLimit, expanded: expanded, cache: cache, policy: policy, now: now)
    }

    init(heightLimit: CGFloat = .greatestFiniteMagnitude, expanded: Bool, cache: UsageCache,
         policy: ExecutionPolicy, now: Date, runtime: SoloRuntimeSummary = SoloRuntimeSummary()) {
        self.heightLimit = heightLimit
        self.live = false
        _expanded = State(initialValue: expanded)
        _content = State(initialValue: SubscriptionUsageContent(cache: cache, policy: policy, fixedDate: now,
                                                               runtime: runtime))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            let now = content.fixedDate ?? timeline.date
            VStack(alignment: .leading, spacing: 7) {
                Button { expanded.toggle() } label: {
                    HStack(alignment: .top, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                Text("Woche übrig").foregroundStyle(.secondary)
                                quotaSummary(UsageProvider.allCases, at: now)
                            }
                            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
                                GridRow {
                                    Text("Woche übrig").foregroundStyle(.secondary)
                                    quotaSummary([.codex], at: now)
                                }
                                GridRow {
                                    quotaSummary([.claude], at: now)
                                    quotaSummary([.gemini], at: now)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Woche übrig").foregroundStyle(.secondary)
                                quotaSummary(UsageProvider.allCases, at: now)
                            }
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                    }
                    .fontWeight(.medium)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Setup und Wochenverbrauch ausblenden" : "Setup und Wochenverbrauch anzeigen")

                if expanded {
                    content.details(at: now, heightLimit: heightLimit)
                }
            }
            .font(font ?? .caption)
        }
        .task {
            guard live else { return }
            await content.loadPolicy()
        }
        .task {
            guard live else { return }
            await content.reloadCache()
        }
        .task(id: expanded) {
            guard live, expanded else { return }
            await content.reloadSetupData()
        }
    }

    private func quotaSummary(_ providers: [UsageProvider], at now: Date) -> some View {
        ForEach(providers, id: \.self) { provider in
            let week = content.cache.week(for: provider, at: now)
            let stale = week.status == .stale && week.used != nil
            let remaining = quotaPercent(week.used.map { 100 - $0 })
            Text("\(provider.title) \(remaining)\(stale ? "*" : "")")
                .monospacedDigit()
                .help(stale ? "Zuletzt bekanntes Wochenkontingent" : "Verbleibendes Wochenkontingent")
        }
    }
}

@MainActor
@Observable
private final class SubscriptionUsageContent {
    var cache: UsageCache
    var policy: ExecutionPolicy
    var runtime: SoloRuntimeSummary
    var blocks: [QuotaBlock]?
    private var failedSaves: Set<ExecutionPolicy.Share> = []
    private var loadFailed = false
    private var loaded = false
    let fixedDate: Date?
    @ObservationIgnored private var pendingSaves: [ExecutionPolicy.Share: Task<Void, Never>] = [:]

    init(cache: UsageCache = UsageCache(), policy: ExecutionPolicy = .defaults, fixedDate: Date? = nil,
         runtime: SoloRuntimeSummary = SoloRuntimeSummary()) {
        self.cache = cache
        self.policy = policy
        self.fixedDate = fixedDate
        self.runtime = runtime
        loaded = fixedDate != nil
        blocks = fixedDate == nil ? nil : []
    }

    func loadPolicy() async {
        do {
            policy = try await UsageFiles.shared.readPolicy()
            loaded = true
            loadFailed = false
        } catch { loadFailed = true }
    }

    func reloadSetupData() async {
        while !Task.isCancelled {
            if let freshBlocks = await UsageFiles.shared.readQuotaBlocks() { blocks = freshBlocks }
            runtime = await UsageFiles.shared.readRuntimeSummary()
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
    }

    func reloadCache() async {
        while !Task.isCancelled {
            let snapshot = await UsageFiles.shared.readCache()
            guard !Task.isCancelled else { return }
            cache = snapshot
            await UsageFiles.shared.refreshIfDue()
            let refreshed = await UsageFiles.shared.readCache()
            guard !Task.isCancelled else { return }
            cache = refreshed
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
        }
    }

    private func share(_ key: ExecutionPolicy.Share) -> Binding<Int> {
        Binding(get: { self.policy[key] }, set: { input in
            self.policy[key] = input
            guard self.fixedDate == nil else { return }
            // Persist the normalized value, not the raw input.
            let normalized = self.policy[key]
            self.pendingSaves[key]?.cancel()
            self.pendingSaves[key] = Task {
                do {
                    try await UsageFiles.shared.savePolicyShare(normalized, for: key)
                    self.failedSaves.remove(key)
                } catch is CancellationError {
                    return
                } catch {
                    self.failedSaves.insert(key)
                }
                if !Task.isCancelled { self.pendingSaves[key] = nil }
            }
        })
    }

    private var opusSlider: Binding<Double> {
        Binding(get: { Double(self.policy[.mediumOpus]) }, set: {
            self.share(.mediumOpus).wrappedValue = Int($0.rounded())
        })
    }

    private var neonMode: Binding<ExecutionPolicy.NeonReviewMode> {
        Binding(get: { self.policy.neonMode }, set: {
            self.share(.neonReview).wrappedValue = $0.rawValue
        })
    }

    func details(at now: Date, heightLimit: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                setup
                Divider()
                routingPreview(at: now)
                Divider()
                runtimeSummary
                Divider()
                weeklyUsage(at: now)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.top)
        .frame(maxHeight: max(0, heightLimit))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func weeklyUsage(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Wochenverbrauch").fontWeight(.semibold)
                Spacer()
                Text("Verbraucht / Soll heute").foregroundStyle(.secondary)
            }
            ForEach(UsageProvider.allCases, id: \.self) { [self] provider in
                weekRow(cache.week(for: provider, at: now), provider: provider)
            }
        }
    }

    private func weekRow(_ week: WeeklyUsage, provider: UsageProvider) -> some View {
        let model: UsageModel = switch provider {
        case .codex: .sol
        case .claude: .sonnet
        case .gemini: .neon
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Text(provider.title).fontWeight(.semibold)
                    .fixedSize()
                GeometryReader { bar in
                    let width = bar.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.secondary.opacity(0.18))
                        if let used = week.used {
                            Capsule().fill(model.color.opacity(week.status == .current ? 1 : 0.5))
                                .frame(width: width * used / 100)
                        }
                        if let target = week.targetNow {
                            Capsule().fill(.primary)
                                .frame(width: 2, height: 10)
                                .offset(x: max(0, (width - 2) * target / 100))
                        }
                    }
                    .frame(height: 6)
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 11)
                .accessibilityHidden(true)
                Text("\(quotaPercent(week.used)) / \(quotaPercent(week.targetNow))")
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityLabel("Verbraucht \(quotaPercent(week.used)), Soll heute \(quotaPercent(week.targetNow))")
            }
            weekStatus(week)
                .foregroundStyle(week.forecastWarns ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func weekStatus(_ week: WeeklyUsage) -> some View {
        let label: String
        var earlyLabel: String?
        let reset = week.reset.map(localDate)
        switch week.forecast {
        case .remaining(let remaining):
            label = "\(quotaPercent(remaining)) übrig bei Reset · \(reset ?? "—")"
        case .depleted(let date):
            label = "Vorauss. leer vor Reset · \(localDate(date))"
            if let reset = week.reset {
                earlyLabel = "Vorauss. leer · \(localDate(date)) · \(leadTime(reset.timeIntervalSince(date))) vor Reset"
            }
        case .alreadyEmpty(let date):
            label = "Leer seit \(localDate(date))"
            if let reset = week.reset {
                earlyLabel = "\(label) · \(leadTime(reset.timeIntervalSince(date))) vor Reset"
            }
        case .tooEarly:
            label = "Zu früh für Prognose · Reset \(reset ?? "—")"
        case nil:
            switch week.status {
            case .missing: label = reset.map { "Verbrauch unbekannt · Reset \($0)" } ?? "Wochendaten nicht verfügbar"
            case .resetUnknown: label = "Reset-Zeit unbekannt"
            case .resetPassed: label = "Reset vorbei · Warte auf Messung"
            case .awaitingSample: label = "Warte auf Messung dieser Woche"
            case .stale: label = reset.map { "Veraltete Messung · Reset \($0)" } ?? "Veraltete Messung · Reset-Zeit unbekannt"
            case .current: label = "Prognose nicht verfügbar"
            }
        }
        return ViewThatFits(in: .horizontal) {
            if let earlyLabel {
                Text(earlyLabel).fixedSize(horizontal: true, vertical: false)
            }
            Text(label)
        }
        .help(earlyLabel ?? label)
    }

    private func localDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func leadTime(_ interval: TimeInterval) -> String {
        let minutes = Int(interval / 60)
        guard minutes > 0 else { return "<1 min" }
        let units = DateComponentsFormatter()
        units.unitsStyle = .abbreviated
        units.allowedUnits = minutes >= 60 ? [.day, .hour, .minute] : [.minute]
        units.maximumUnitCount = 2
        return units.string(from: interval) ?? "<1 min"
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("KI-Agenten-Setup · Codex Solo")
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text("Steuert die Job-Verteilung in Codex Desktop. Claude-Code-Hauptchats wählen ihre Agenten selbst.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            fixedRoutine
            mediumSlider
            neonPicker
            if loadFailed {
                Button("Setup erneut laden") { Task { await self.loadPolicy() } }
                    .controlSize(.small)
            }
            if !failedSaves.isEmpty {
                Button("Setup erneut speichern") {
                    for key in self.failedSaves { self.share(key).wrappedValue = self.policy[key] }
                }
                .controlSize(.small)
            }
        }
    }

    // Mechanical routine is fixed to Sol Low 100%: plain text, no control.
    private var fixedRoutine: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Routine-Aufgaben").foregroundStyle(.secondary)
            Text("Sol Low · 100%").monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var mediumSlider: some View {
        let opus = policy[.mediumOpus]
        let opusText = Text("Opus Medium · \(opus)%").monospacedDigit()
        let solText = Text("Sol Medium · \(100 - opus)%").monospacedDigit().foregroundStyle(.secondary)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Qualifiziert Mittel").foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    opusText
                    Spacer(minLength: 0)
                    solText
                }
                VStack(alignment: .leading, spacing: 0) {
                    opusText
                    solText
                }
            }
            .accessibilityHidden(true)
            Slider(value: opusSlider, in: 0...100, step: 1) {
                Text("Opus-Anteil für Qualifiziert Mittel")
            }
            .labelsHidden()
            .controlSize(.small)
            .disabled(!loaded)
            .accessibilityLabel("Opus-Anteil für Qualifiziert Mittel")
            .accessibilityValue("Opus Medium \(opus) Prozent, Sol Medium \(100 - opus) Prozent")
        }
    }

    private var neonPicker: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Neon-Medium-Reviews").foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Picker("Neon-Medium-Reviews", selection: neonMode) {
                ForEach(ExecutionPolicy.NeonReviewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!loaded)
            .accessibilityLabel("Neon-Medium-Reviews")
        }
    }

    private func routingPreview(at now: Date) -> some View {
        let routing = ExecutionPreview(policy: policy, cache: cache, blocks: blocks ?? [], now: now)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Verteilungs-Vorschau").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            ForEach(ExecutionPreview.Build.allCases) { build in
                self.previewRow(build.title, shares: routing.builders(for: build))
            }
            Divider()
            Text("Unabhängiges Review nach Codex-Solo-Build")
                .fontWeight(.medium)
                .fixedSize(horizontal: false, vertical: true)
            previewRow("Codex", shares: routing.reviewers(after: [.codex]))
            previewRow("Claude-Worker", shares: routing.reviewers(after: [.claude]))
            previewRow("Codex + Claude", shares: routing.reviewers(after: [.codex, .claude]))
            Text("Zeitkritische Rückläufe nutzen zuerst den verfügbaren Haupt-Reviewer.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let status = routingStatus(routing) {
                Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func previewRow(_ title: String, shares: [UsageModel: Double]) -> some View {
        let percentages = SubscriptionRouting.percentages(shares)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { previewLabels(percentages) }.fixedSize()
                VStack(alignment: .leading, spacing: 2) { previewLabels(percentages) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func previewLabels(_ percentages: [UsageModel: Int]) -> some View {
        let models = UsageModel.allCases.filter { percentages[$0] != nil }
            .sorted { percentages[$0, default: 0] > percentages[$1, default: 0] }
        return ForEach(models) { model in
            if model.provider == nil {
                Text(model.title).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                self.modelLabel(model, share: percentages[model, default: 0])
            }
        }
    }

    private func routingStatus(_ routing: ExecutionPreview) -> String? {
        let blocked = UsageProvider.allCases.filter { routing.capacities[$0] == .blocked }.map(\.title)
        let unknown = UsageProvider.allCases.filter { routing.capacities[$0] == .unknown }.map(\.title)
        let buildDisabled = UsageProvider.allCases.filter { $0 != .gemini && policy.buildDisabled.contains($0) }.map(\.title)
        let reviewDisabled = UsageProvider.allCases.filter { policy.reviewDisabled.contains($0) }.map(\.title)
        let labels = [
            blocked.isEmpty ? nil : "Kontingent erschöpft · " + blocked.joined(separator: ", "),
            unknown.isEmpty ? nil : "Kontingent unbekannt · " + unknown.joined(separator: ", "),
            buildDisabled.isEmpty ? nil : "Build deaktiviert · " + buildDisabled.joined(separator: ", "),
            reviewDisabled.isEmpty ? nil : "Review deaktiviert · " + reviewDisabled.joined(separator: ", "),
            blocks == nil ? "Controller-Sperren nicht verfügbar" : nil
        ].compactMap { $0 }
        return labels.isEmpty ? nil : labels.joined(separator: "  •  ")
    }

    private var runtimeSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Solo-Laufzeiten").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            if let window = runtime.window {
                Text("\(localDate(window.lowerBound)) – \(localDate(window.upperBound)) · erfasste Abschlüsse")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                    GridRow {
                        Text("Modell / Stufe")
                        Text("Rolle")
                        Text("Median").gridColumnAlignment(.trailing)
                        Text("Läufe").gridColumnAlignment(.trailing)
                    }
                    .foregroundStyle(.secondary)
                    ForEach(runtime.rows) { row in
                        GridRow {
                            Text(row.modelAndEffort).fixedSize(horizontal: false, vertical: true)
                            Text(row.id.role.title)
                            Text(self.runtimeDuration(row.median)).monospacedDigit()
                            Text(row.count.formatted()).monospacedDigit()
                        }
                    }
                }
            } else {
                Text("Keine abgeschlossenen Läufe im lokalen Solo-Verlauf.").foregroundStyle(.secondary)
            }
        }
    }

    private func runtimeDuration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds.rounded()) ?? "—"
    }

    private func modelLabel(_ model: UsageModel, share: Int) -> some View {
        let title = Text(model.title).font(.system(size: 12, weight: .medium))
        let percent = Text(share == 0 ? "<1%" : "\(share)%").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Circle().fill(model.color).frame(width: 6, height: 6).accessibilityHidden(true)
                title
                percent
            }
            .fixedSize()
            Text("\(title) \(percent)").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension UsageModel {
    var color: Color {
        switch self {
        case .sol, .solLow: HistoryPalette.sol
        case .astraHigh, .astraMedium: HistoryPalette.astra
        case .sonnet: HistoryPalette.sonnet
        case .opus, .opusMedium: HistoryPalette.opus
        case .neon: HistoryPalette.color(.tool(.agy))
        case .unscheduled, .noIndependentReview: HistoryPalette.other
        }
    }
}


private extension WeeklyUsage {
    var forecastWarns: Bool {
        switch forecast {
        case .alreadyEmpty, .depleted: true
        default: false
        }
    }
}
