import Foundation
import IOKit

/// AGX publishes user clients as children, not as independently matched services.
/// AppUsage is per queue. The creator string is never used as an app identity.
struct GPUActivitySampler {
    struct Queue: Equatable {
        let api: String
        let accumulatedNS: UInt64
        let submittedNS: UInt64
    }

    struct Client: Equatable {
        let registryID: UInt64
        let pid: pid_t
        let queues: [Queue]
    }

    static func decode(registryID: UInt64, creator: String, usage: Any) -> Client? {
        guard registryID != 0, creator.hasPrefix("pid "),
              let comma = creator.firstIndex(of: ","),
              let pid = pid_t(creator[creator.index(creator.startIndex, offsetBy: 4)..<comma]),
              pid > 0, let rows = usage as? [[String: Any]], !rows.isEmpty else { return nil }

        func counter(_ value: Any?) -> UInt64? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
            return UInt64(exactly: number)
        }

        var queues: [Queue] = []
        for row in rows {
            guard let api = row["API"] as? String, !api.isEmpty,
                  let time = counter(row["accumulatedGPUTime"]),
                  let submitted = counter(row["lastSubmittedTime"]),
                  submitted > 0 || time == 0 else { return nil }
            queues.append(Queue(api: api, accumulatedNS: time, submittedNS: submitted))
        }
        return Client(registryID: registryID, pid: pid, queues: queues)
    }

    func read() -> [Client] {
        var devices: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &devices) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(devices) }
        var result: [Client] = []
        while case let device = IOIteratorNext(devices), device != 0 {
            defer { IOObjectRelease(device) }
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(device, kIOServicePlane, UInt32(kIORegistryIterateRecursively),
                                                &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let entry = IOIteratorNext(children), entry != 0 {
                defer { IOObjectRelease(entry) }
                var id: UInt64 = 0
                guard IOObjectConformsTo(entry, "AGXDeviceUserClient") != 0,
                      IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
                      let creator = IORegistryEntryCreateCFProperty(entry, "IOUserClientCreator" as CFString,
                                                                   nil, 0)?.takeRetainedValue() as? String,
                      let usage = IORegistryEntryCreateCFProperty(entry, "AppUsage" as CFString,
                                                                 nil, 0)?.takeRetainedValue(),
                      let client = Self.decode(registryID: id, creator: creator, usage: usage) else { continue }
                result.append(client)
            }
        }
        return result
    }
}
