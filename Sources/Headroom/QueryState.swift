import Foundation
import HeadroomQueryCore

// Gerüst aus K1c, Inhalt in K4 (M-C1). Keine Logik: die Tests in QueryStateTests sind rot, bis K4 sie erfüllt.
final class QueryState {
    init(host: String = QueryState.localHostName(), clock: @escaping () -> Date = Date.init) {
    }

    static func localHostName() -> String { return "" }

    func setDemandHandler(_ handler: @escaping () -> Void) {}

    func update(system: QuerySystem?) {}

    func update(agents: [QueryAgent]?, apps: [QueryApp]?) {}

    var hasAgents: Bool { return false }

    func agentsDemanded(now: Date) -> Bool { return false }

    func response(for request: QueryRequest) -> Data { return Data() }

    static func system(sample: MemorySample, cpu: CPUSampler.Reading, cores: Int) -> QuerySystem {
        return QuerySystem(cpuPct: nil, cores: 0, ramUsed: 0, ramTotal: 0, pressure: 0, swapUsed: 0, watts: nil)
    }

    static func agents(report: AgentReport) -> (agents: [QueryAgent], apps: [QueryApp]) {
        return ([], [])
    }
}
