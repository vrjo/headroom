import Foundation
import HeadroomQueryCore

// Gerüst aus K1b, Inhalt in K3 (M-C1). Keine Logik: die Tests in QueryServerTests sind rot, bis K3 sie erfüllt.
final class QueryServer {
    enum StartResult: Equatable {
        case serving, pathTooLong, unsafeDirectory, pathOccupied, otherServerRunning, failed(Int32)
    }

    static let backlog: Int32 = 16

    init(socketPath: String,
         ownUID: uid_t = getuid(),
         peerUID: @escaping (Int32) -> uid_t? = QueryServer.peerUID(of:),
         now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970) },
         respond: @escaping (QueryRequest) -> Data) {
    }

    func start() -> StartResult { return .failed(0) }

    func stop() {}

    static func peerUID(of descriptor: Int32) -> uid_t? { return nil }
}
