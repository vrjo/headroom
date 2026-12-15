import Foundation
import IOKit
import ControlShared

/// Ein Eintrag je Lüfter. Das Verzeichnis und alle Eltern sind nur von root
/// beschreibbar. Auch ein getöteter Daemon hinterlässt die Rückgabepflicht.
struct DiskJournal: Journal {
    func pending(_ fan: Fan) -> Bool {
        var info = stat()
        return lstat(ControlPaths.marker(fan.rawValue), &info) == 0 || errno != ENOENT
    }

    func claim(_ fan: Fan) -> Bool {
        let path = ControlPaths.marker(fan.rawValue)
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Installation sperrt erst, prüft dann beide Einträge. Damit kann
        // sie zwischen Freigabe und Hardwarezugriff nicht dazwischenkommen.
        guard fsync(fd) == 0,
              access(ControlPaths.installing, F_OK) != 0, errno == ENOENT else {
            clear(fan)
            return false
        }
        return true
    }

    // Genau ein Byte kennzeichnet ein begonnenes, aber noch nicht
    // verifiziertes Umschalten. Der Inhalt selbst wird nie interpretiert.
    func setSwitching(_ switching: Bool, for fan: Fan) -> Bool {
        let fd = open(ControlPaths.marker(fan.rawValue), O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return ftruncate(fd, switching ? 1 : 0) == 0 && fsync(fd) == 0
    }

    func switching(_ fan: Fan) -> Bool {
        var info = stat()
        return lstat(ControlPaths.marker(fan.rawValue), &info) == 0 && info.st_size == 1
    }

    func clear(_ fan: Fan) { _ = unlink(ControlPaths.marker(fan.rawValue)) }
}

/// Die einzigen möglichen Schreibwerte sind 0/1 für F[01]md und das
/// nachgelesene Hardware-Maximum des geprüften Modells für F[01]Tg.
final class FanSMC: Fans {
    private var connection: io_connect_t = 0

    deinit { disconnect() }

    private func disconnect() {
        if connection != 0 { IOServiceClose(connection); connection = 0 }
    }

    private func connect() -> Bool {
        if connection != 0 { return true }
        var model = [CChar](repeating: 0, count: 64)
        var length = model.count
        guard sysctlbyname("hw.model", &model, &length, nil, 0) == 0,
              String(cString: model) == "Mac17,9" else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
            connection = 0
            return false
        }
        return true
    }

    func supported() -> Bool {
        guard byte("FNum") == 2 else { return false }
        return Fan.allCases.allSatisfy { fan in
            float("F\(fan.rawValue)Mx") == Boost.maximum && speed(fan) != nil && target(fan) != nil
        }
    }

    func mode(_ fan: Fan) -> UInt8? { byte("F\(fan.rawValue)md") }
    func speed(_ fan: Fan) -> Float? { float("F\(fan.rawValue)Ac") }
    func target(_ fan: Fan) -> Float? { float("F\(fan.rawValue)Tg") }

    func setMaximum(_ fan: Fan) -> Bool {
        guard float("F\(fan.rawValue)Mx") == Boost.maximum else { return false }
        return accessKey("F\(fan.rawValue)Tg", size: 4, value: Boost.maximum.bitPattern) != nil
    }

    func setManual(_ manual: Bool, for fan: Fan) -> Bool {
        accessKey("F\(fan.rawValue)md", size: 1, value: manual ? 1 : 0) != nil
    }

    private func byte(_ key: String) -> UInt8? {
        accessKey(key, size: 1).map { $0[48] }
    }

    private func float(_ key: String) -> Float? {
        guard let output = accessKey(key, size: 4) else { return nil }
        let value = output.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float.self) }
        return (0...20000).contains(value) ? value : nil
    }

    private func accessKey(_ key: String, size: UInt32, value: UInt32? = nil) -> [UInt8]? {
        guard connect() else { return nil }
        let fourCC: (String) -> UInt32 = { $0.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes { $0.storeBytes(of: fourCC(key), as: UInt32.self) }
        func call(_ selector: UInt8) -> [UInt8]? {
            input[42] = selector
            var output = [UInt8](repeating: 0, count: 80)
            var length = 80
            let result = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &length)
            guard result == kIOReturnSuccess, length == 80, output[40] == 0 else {
                disconnect()
                return nil
            }
            return output
        }
        guard let info = call(9),
              info.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }) == size,
              info.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) })
                == fourCC(size == 4 ? "flt " : "ui8 "),
              value == nil || info[36] & 0x40 != 0 else { return nil }
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            if let value { $0.storeBytes(of: value, toByteOffset: 48, as: UInt32.self) }
        }
        return call(value == nil ? 5 : 6)
    }
}
