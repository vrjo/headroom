enum DotClickRouter {
    enum Action: Equatable {
        case close
        case showMain(Metric)
    }

    static func action(for dot: StatusDot, isOpen: Bool, page: Page, current: Metric,
                       cpu: Double, gpu: Double, gpuAvailable: Bool) -> Action {
        // Erst die offene Gruppe prüfen. Die Last kann seit dem Öffnen gewechselt haben.
        if isOpen && page == .main && dot.tabs.contains(current) { return .close }
        switch dot {
        case .ram: return .showMain(.ram)
        case .cpu: return .showMain(gpuAvailable && gpu > cpu ? .gpu : .cpu)
        }
    }
}
