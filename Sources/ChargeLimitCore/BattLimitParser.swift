import Foundation

public struct BattLimitRecord: Sendable, Equatable, Codable {
    public let terminated: Bool
    public let drain: Bool
    public let isEOC: Bool
    public let noChargeToFull: Bool
    public let owner: Int
    public let reason: String
    public let soc: Int

    public init(terminated: Bool, drain: Bool, isEOC: Bool, noChargeToFull: Bool,
                owner: Int, reason: String, soc: Int) {
        self.terminated = terminated
        self.drain = drain
        self.isEOC = isEOC
        self.noChargeToFull = noChargeToFull
        self.owner = owner
        self.reason = reason
        self.soc = soc
    }
}

public struct BattLimitSnapshot: Sendable, Equatable, Codable {
    public let records: [BattLimitRecord]
    public let parseError: String?

    public init(records: [BattLimitRecord] = [], parseError: String? = nil) {
        self.records = records
        self.parseError = parseError
    }

    public var isMalformed: Bool { parseError != nil }
    public var activeManualRecords: [BattLimitRecord] {
        records.filter { !$0.terminated && $0.reason == "manualChargeLimit" }
    }

    // Retain every owner for diagnostics. Only distinct active set points matter.
    private var limits: Set<Int> { Set(activeManualRecords.map(\.soc)) }
    public var hasConflict: Bool { limits.count > 1 }
    public var effectiveManualLimitSoc: Int? {
        let values = limits
        return !isMalformed && values.count == 1 ? values.first : nil
    }
    public var drainEnabled: Bool { activeManualRecords.contains(where: \.drain) }
}

public enum BattLimitParser {
    public static func parse(_ output: String) -> BattLimitSnapshot {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == "No battery level limits" { return .init() }

        // pmset emits a flat OpenStep array. Consume the entire input, rejecting
        // nested containers, duplicate keys and partial records even after valid ones.
        let scanner = Scanner(string: text)
        scanner.caseSensitive = true
        _ = scanner.scanString("Battery level limits:")
        guard scanner.scanString("(") != nil else {
            return .init(parseError: "Expected battery limit list")
        }

        var records: [BattLimitRecord] = []
        while scanner.scanString(")") == nil {
            guard let record = readRecord(scanner) else {
                return .init(parseError: "Invalid battery limit record at index \(records.count)")
            }
            records.append(record)
            if scanner.scanString(",") == nil {
                guard scanner.scanString(")") != nil else {
                    return .init(parseError: "Unclosed battery limit list")
                }
                break
            }
        }
        guard scanner.isAtEnd else { return .init(parseError: "Unexpected text after battery limits") }
        return .init(records: records)
    }

    private static let bareToken = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.$/+-"
    )

    private static func token(_ scanner: Scanner) -> String? {
        guard scanner.scanString("\"") != nil else { return scanner.scanCharacters(from: bareToken) }
        scanner.charactersToBeSkipped = nil
        defer { scanner.charactersToBeSkipped = .whitespacesAndNewlines }
        guard let value = scanner.scanUpToString("\""), scanner.scanString("\"") != nil else {
            return nil
        }
        return value
    }

    private static func readRecord(_ scanner: Scanner) -> BattLimitRecord? {
        guard scanner.scanString("{") != nil else { return nil }
        var fields: [String: String] = [:]
        while scanner.scanString("}") == nil {
            guard let key = token(scanner), fields[key] == nil,
                  scanner.scanString("=") != nil, let value = token(scanner),
                  scanner.scanString(";") != nil else { return nil }
            fields[key] = value
        }

        func flag(_ key: String) -> Bool? {
            switch fields[key] {
            case "0": return false
            case "1": return true
            default: return nil
            }
        }
        guard let terminated = flag("Terminated"),
              let drain = flag("chargeSocLimitDrain"),
              let isEOC = flag("chargeSocLimitIsEOC"),
              let noChargeToFull = flag("chargeSocLimitNoChargeToFull"),
              let owner = fields["chargeSocLimitOwner"].flatMap(Int.init), owner >= 0,
              let reason = fields["chargeSocLimitReason"],
              !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let soc = fields["chargeSocLimitSoc"].flatMap(Int.init), (0...100).contains(soc)
        else { return nil }

        return BattLimitRecord(terminated: terminated, drain: drain, isEOC: isEOC,
                               noChargeToFull: noChargeToFull, owner: owner, reason: reason, soc: soc)
    }
}
