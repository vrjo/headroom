import XCTest
import ChargeLimitCore
@testable import Headroom
@testable import HeadroomLimitHelper

private typealias Paths = ChargeLimitXPCConstants
private typealias Installer = ChargeLimitInstaller
private typealias Policy = ChargeLimitPeerPolicy

private func enabled(_ percent: Int) -> PreferenceSnapshot {
    .init(featureState: .int(1), limitValue: .int(percent))
}

private final class BatteryFixture: ChargeLimitPreferenceStore, OwnershipJournalStore,
                                    ChargeLimitNotificationPoster, @unchecked Sendable {
    var live = enabled(80)
    var observed: Int? = 80
    var broken = false
    var failPost = false
    var failLimitWrite = false
    var record: OwnershipJournalRecord?
    var writes: [String] = []
    var posts: [String] = []
    var saves = 0

    func readSnapshot() throws -> PreferenceSnapshot { live }
    func write(_ value: PreferenceValue, forKey key: String) throws {
        writes.append(key)
        switch key {
        case "MCLFeatureState": live = .init(featureState: value, limitValue: live.limitValue)
        case "mclLimitValue":
            if failLimitWrite { throw HelperFailure.systemError }
            live = .init(featureState: live.featureState, limitValue: value)
        default: XCTFail("Unexpected key \(key)")
        }
    }

    func load() throws -> OwnershipJournalRecord? { record }
    func save(_ record: OwnershipJournalRecord) throws { saves += 1; self.record = record }
    func clear() throws { saves += 1; record = nil }
    func post(_ name: String) throws {
        posts.append(name)
        if failPost { throw HelperFailure.systemError }
    }

    func service(supported: Bool = true) -> HelperService {
        HelperService(preferences: self, journal: self, notifier: self, supportsActivation: supported) { [self] in
            if broken { return PMSet.parse("malformed") }
            guard let observed else { return PMSet.parse("No battery level limits set") }
            return PMSet.parse("""
                Battery level limits: ({
                Terminated = 0; chargeSocLimitDrain = 1; chargeSocLimitIsEOC = 1;
                chargeSocLimitNoChargeToFull = 0; chargeSocLimitOwner = 0;
                chargeSocLimitReason = manualChargeLimit; chargeSocLimitSoc = \(observed);
                })
                """)
        }
    }
}

private struct Inspector: PeerCredentialInspector {
    let identity: Policy?
    func credentials(for connection: NSXPCConnection) throws -> Policy {
        guard let identity else { throw HelperFailure.invalidPeer }
        return identity
    }
}

final class ChargeLimitHelperTests: XCTestCase {
    private func directory() throws -> URL {
        let root = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(root) }
        let dir = URL(fileURLWithPath: String(cString: root))
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func peer(_ path: String, uid: uid_t = 501, id: String = Paths.bundleID,
                      team: String? = nil, hash: UInt8 = 1) -> Policy {
        Policy(uid: uid, bundleID: id, executablePath: path, teamID: team, cdHash: Data(repeating: hash, count: 20))
    }

    private func decoded(_ invoke: (@escaping (Data) -> Void) -> Void) throws -> ChargeLimitHelperReply {
        var received: Data?
        invoke { received = $0 }
        return try JSONDecoder().decode(ChargeLimitHelperReply.self, from: XCTUnwrap(received))
    }

    func testUnsupportedOSRejectsApplyButRecoversOwnedJournal() throws {
        let store = BatteryFixture()
        store.observed = 60
        XCTAssertEqual(store.service().applyLimit(percent: 60, generation: 1).state?.lifecycle, .active)
        let endpoint = HelperEndpoint(service: store.service(supported: false), lockDirectory: false) {}
        let writes = store.writes
        let saves = store.saves
        XCTAssertEqual(try decoded { endpoint.applyLimit(percent: 75, generation: 99, reply: $0) }.error, .unsupportedOS)
        XCTAssertEqual(store.writes, writes)
        XCTAssertEqual(store.saves, saves)
        XCTAssertEqual(try decoded(endpoint.readState).state?.targetPercent, 60)
        XCTAssertEqual(try decoded { endpoint.disable(generation: 2, reply: $0) }.state?.lifecycle, .restoring)
        store.observed = 80
        XCTAssertEqual(try decoded(endpoint.readState).state?.lifecycle, .idle)
        XCTAssertEqual(store.live, enabled(80))
        XCTAssertNil(store.record)
    }

    func testUnsupportedInstallerAllowsOnlyStandaloneRecovery() throws {
        let payload = Installer.Payload(source: "/bundle/HeadroomLimitHelper", binary: Data([42]),
                                        policy: peer("/bundle/Headroom"))
        var scripts = [String]()
        let installer = Installer(payload: { payload }, metadata: { path in
            path == Paths.journalPath ? .init(uid: 0, gid: 0, mode: S_IFREG | 0o600, links: 1) : nil
        }, runAdministrator: { scripts.append($0) }, supportsActivation: false)
        XCTAssertThrowsError(try installer.installOrUpdate())
        XCTAssertThrowsError(try installer.installOrUpdate(force: true))
        XCTAssertTrue(scripts.isEmpty)
        try installer.restoreExisting()
        let script = try XCTUnwrap(scripts.first)
        XCTAssertTrue(script.contains("--restore-and-exit"))
        XCTAssertTrue(script.contains(payload.digest(payload.binary)))
        XCTAssertFalse(script.contains("launchctl"))
        XCTAssertFalse(script.contains("install -d"))
    }

    func testFreshServiceAndExactSurface() throws {
        XCTAssertEqual(Paths.serviceLabel, "com.headroom.limithelper")
        XCTAssertEqual(Paths.binaryName, "HeadroomLimitHelper")
        let connection = Paths.connection()
        defer { connection.invalidate() }
        XCTAssertEqual(connection.serviceName, Paths.serviceLabel)
        XCTAssertNotEqual(connection.serviceName, "com.headroom.chargehelper")
        XCTAssertEqual(Paths.binaryPath, "/Library/PrivilegedHelperTools/com.headroom.limithelper")
        XCTAssertEqual(Paths.plistPath, "/Library/LaunchDaemons/com.headroom.limithelper.plist")
        var count: UInt32 = 0
        let methods = try XCTUnwrap(protocol_copyMethodDescriptionList(ChargeLimitXPC.self, true, true, &count))
        defer { free(methods) }
        XCTAssertEqual(count, 3)
        XCTAssertEqual(Set((0..<Int(count)).map { methods[$0].name }), [
            #selector(ChargeLimitXPC.readState(reply:)),
            #selector(ChargeLimitXPC.applyLimit(percent:generation:reply:)),
            #selector(ChargeLimitXPC.disable(generation:reply:))
        ])
        XCTAssertNil(protocol_copyMethodDescriptionList(ChargeLimitXPC.self, false, true, &count))
    }

    func testXPCValidationAndOrderingAcrossConnections() throws {
        let store = BatteryFixture()
        let service = store.service()
        let first = HelperEndpoint(service: service, lockDirectory: false) {}
        let second = HelperEndpoint(service: service, lockDirectory: false) {}
        for percent in [49, 81, 0, 100, Int.min, Int.max] {
            let result = try decoded { first.applyLimit(percent: percent, generation: 99, reply: $0) }
            XCTAssertEqual(result.error, .invalidPercent)
        }
        XCTAssertEqual(store.saves, 0)
        XCTAssertTrue(store.writes.isEmpty)
        XCTAssertTrue(store.posts.isEmpty)
        let result = try decoded { first.applyLimit(percent: 50, generation: 3, reply: $0) }
        XCTAssertEqual(result.state?.generation, 3)
        let saved = store.saves
        XCTAssertEqual(try decoded { second.disable(generation: 3, reply: $0) }.error, .staleGeneration)
        XCTAssertEqual(try decoded { second.applyLimit(percent: 80, generation: 2, reply: $0) }.error, .staleGeneration)
        XCTAssertEqual(store.saves, saved)
        XCTAssertEqual(store.writes.count, 2)
        XCTAssertEqual(store.live, enabled(50))
        XCTAssertEqual(try decoded(second.readState).state, result.state)
        XCTAssertEqual(try decoded { second.disable(generation: 4, reply: $0) }.state?.lifecycle, .idle)
        XCTAssertEqual(service.applyLimit(percent: 60, generation: 4).error, .staleGeneration)
    }

    func testPendingUntilObservedAcrossRestartAndRestoreToApple80() throws {
        let store = BatteryFixture()
        XCTAssertEqual(ChargeLimitPreferences.domain, "com.apple.smartcharging.topoffprotection")
        let pending = store.service().applyLimit(percent: 60, generation: 1)
        XCTAssertNil(pending.error)
        XCTAssertEqual(pending.state?.lifecycle, .applying)
        XCTAssertEqual(pending.state?.pendingConfirmation, true)
        XCTAssertEqual(pending.state?.battLimit.effectiveManualLimitSoc, 80)
        XCTAssertEqual(store.record?.originalBaseline, enabled(80))
        XCTAssertEqual(store.live, enabled(60))
        let service = store.service()
        for _ in 0..<60 {
            XCTAssertEqual(service.readState().state?.pendingConfirmation, true)
        }
        store.broken = true
        XCTAssertEqual(service.readState().state?.pendingConfirmation, true)
        store.broken = false
        store.observed = 60
        XCTAssertEqual(service.readState().state?.lifecycle, .active)
        XCTAssertEqual(store.record?.lastAppliedByHeadroom, enabled(60))
        XCTAssertEqual(store.record?.state, .active)
        XCTAssertEqual(store.writes, ["MCLFeatureState", "mclLimitValue"])
        XCTAssertEqual(store.posts, ["com.apple.smartcharging.defaultschanged"])
        store.observed = 75
        XCTAssertEqual(service.applyLimit(percent: 75, generation: 2).state?.lifecycle, .active)
        XCTAssertEqual(store.record?.originalBaseline, enabled(80))
        XCTAssertEqual(service.disable(generation: 3).state?.lifecycle, .restoring)
        XCTAssertEqual(store.live, enabled(80))
        XCTAssertEqual(store.record?.originalBaseline, enabled(80))
        store.observed = 80
        XCTAssertEqual(service.readState().state?.lifecycle, .idle)
        XCTAssertNil(store.record)
        XCTAssertEqual(store.writes, Array(repeating: ["MCLFeatureState", "mclLimitValue"], count: 3).flatMap { $0 })
        XCTAssertEqual(store.posts, Array(repeating: "com.apple.smartcharging.defaultschanged", count: 3))
    }

    func testDisableReleasesLimitAndRequiresValidObservation() {
        for original in [PreferenceSnapshot(featureState: .absent, limitValue: .absent),
                         .init(featureState: .int(0), limitValue: .int(80))] {
            let store = BatteryFixture()
            store.live = original
            store.observed = 60
            let service = store.service()
            XCTAssertEqual(service.applyLimit(percent: 60, generation: 1).state?.lifecycle, .active)
            XCTAssertEqual(store.record?.originalBaseline, original)
            XCTAssertEqual(service.disable(generation: 2).state?.pendingConfirmation, true)
            XCTAssertEqual(store.live, .init(featureState: .int(0), limitValue: .int(100)))
            store.broken = true
            XCTAssertEqual(service.readState().state?.lifecycle, .restoring)
            XCTAssertNotNil(store.record)
            store.broken = false
            store.observed = original.featureState == .absent ? nil : 100
            XCTAssertEqual(service.readState().state?.lifecycle, .idle)
            XCTAssertNil(store.record)
            XCTAssertEqual(store.posts.count, 2)
        }
        XCTAssertTrue(PMSet.parse("").isMalformed)
        XCTAssertTrue(PMSet.parse("No battery level limits set?").isMalformed)
    }

    func testRestartBetweenUnrestrictedRestoreWrites() {
        let store = BatteryFixture()
        store.live = .init(featureState: .absent, limitValue: .absent)
        store.observed = 60
        let service = store.service()
        XCTAssertEqual(service.applyLimit(percent: 60, generation: 1).state?.lifecycle, .active)
        XCTAssertEqual(service.disable(generation: 2).state?.lifecycle, .restoring)

        // Recreate the crash using the persisted restore intent and only the first write.
        store.live = .init(featureState: .int(0), limitValue: .int(60))
        store.observed = nil
        let restarted = store.service()
        let pending = restarted.readState()
        XCTAssertNil(pending.error)
        XCTAssertEqual(pending.state?.lifecycle, .restoring)
        XCTAssertEqual(pending.state?.pendingConfirmation, true)
        XCTAssertEqual(pending.state?.externalOverrideDetected, false)
        XCTAssertEqual(store.live, .init(featureState: .int(0), limitValue: .int(60)))

        let restored = restarted.disable(generation: 3)
        XCTAssertNil(restored.error)
        XCTAssertEqual(restored.state?.lifecycle, .idle)
        XCTAssertEqual(store.live, .init(featureState: .int(0), limitValue: .int(100)))
        XCTAssertNil(store.record)
    }

    func testInterruptedWriteRetainsAbsentBaselineForRecovery() {
        let absent = PreferenceSnapshot(featureState: .absent, limitValue: .absent)
        for failDuringApply in [false, true] {
            let store = BatteryFixture()
            store.live = absent
            store.observed = 60
            store.failLimitWrite = failDuringApply
            let service = store.service()
            let result = service.applyLimit(percent: 60, generation: 1)
            if failDuringApply {
                XCTAssertNotNil(result.error)
                XCTAssertEqual(store.record?.state, .applying)
            } else {
                XCTAssertNil(result.error)
                store.failLimitWrite = true
                XCTAssertNotNil(service.disable(generation: 2).error)
                XCTAssertEqual(store.record?.state, .restoreFailed)
            }
            XCTAssertEqual(store.record?.originalBaseline, absent)
            store.failLimitWrite = false
            store.observed = nil
            XCTAssertEqual(store.service().disable(generation: 3).state?.lifecycle, .idle)
            XCTAssertEqual(store.live, .init(featureState: .int(0), limitValue: .int(100)))
            XCTAssertNil(store.record)
        }
    }

    func testRestoreFailureRetryAndExternalDivergence() {
        let store = BatteryFixture()
        let service = store.service()
        store.observed = 60
        _ = service.applyLimit(percent: 60, generation: 1)
        store.failPost = true
        XCTAssertNotNil(service.disable(generation: 2).error)
        XCTAssertEqual(store.record?.state, .restoreFailed)
        store.failPost = false
        store.observed = 80
        XCTAssertEqual(service.disable(generation: 3).state?.lifecycle, .idle)
        _ = service.applyLimit(percent: 55, generation: 4)
        store.observed = 55
        XCTAssertEqual(service.readState().state?.lifecycle, .active)
        store.live = enabled(80)
        XCTAssertEqual(service.readState().state?.externalOverrideDetected, true)
        XCTAssertEqual(service.applyLimit(percent: 70, generation: 5).error, .externalDivergence)
        let count = store.writes.count
        XCTAssertEqual(service.disable(generation: 6).state?.lifecycle, .idle)
        XCTAssertEqual(store.writes.count, count)
    }
}

extension ChargeLimitHelperTests {
    func testPeerPolicyAndRejectionsCannotReachService() throws {
        let dir = try directory()
        let client = dir.appendingPathComponent("Headroom")
        let config = dir.appendingPathComponent("policy")
        try Data("fixture".utf8).write(to: client)
        let path = client.path
        let authorized = peer(path)
        let file = PrivateFile(path: config.path, owner: geteuid())
        let connection = Paths.connection()
        defer { connection.invalidate() }
        func configure(_ policy: Policy) throws {
            try JSONEncoder().encode(policy).write(to: config)
            XCTAssertEqual(chmod(config.path, 0o600), 0)
        }
        func auth(_ identity: Policy?) -> PeerAuth {
            PeerAuth(inspector: Inspector(identity: identity), policyFile: file)
        }
        let store = BatteryFixture()
        func reject(_ identity: Policy?) throws {
            let security = auth(identity)
            XCTAssertThrowsError(try security.authenticate(connection))
            let endpoint = HelperEndpoint(service: store.service(), lockDirectory: false) {
                _ = try security.authenticate(connection)
            }
            XCTAssertEqual(try decoded { endpoint.applyLimit(percent: 60, generation: 1, reply: $0) }.error, .unauthorized)
            XCTAssertEqual(try decoded { endpoint.disable(generation: 2, reply: $0) }.error, .unauthorized)
            XCTAssertEqual(try decoded(endpoint.readState).error, .unauthorized)
            XCTAssertTrue(store.writes.isEmpty)
            XCTAssertEqual(store.saves, 0)
            XCTAssertTrue(store.posts.isEmpty)
        }

        try configure(authorized)
        XCTAssertEqual(try auth(authorized).authenticate(connection), authorized)
        XCTAssertNoThrow(try auth(peer(path, uid: 0)).authenticate(connection))
        try reject(nil) // Security framework rejected the signature
        try reject(peer(path, uid: 502))
        try reject(peer(path, id: "com.other.app"))
        try reject(peer(path, hash: 2))
        try reject(peer(path, uid: 0, hash: 2))
        try reject(peer(config.path))
        try reject(peer(path, team: "OTHER"))
        let signed = peer(path, team: "HEADROOM")
        try configure(signed)
        XCTAssertNoThrow(try auth(signed).authenticate(connection))
        try reject(peer(path, team: "OTHER"))
        try reject(peer(path, team: "HEADROOM", hash: 3))
        try reject(authorized)
        try configure(authorized)
        XCTAssertEqual(chmod(config.path, 0o644), 0)
        try reject(authorized)
        try configure(authorized)
        let wrongOwner = PrivateFile(path: config.path, owner: geteuid() + 1)
        XCTAssertThrowsError(try wrongOwner.read())
        let actual = dir.appendingPathComponent("real")
        try FileManager.default.moveItem(at: client, to: actual)
        try FileManager.default.createSymbolicLink(at: client, withDestinationURL: actual)
        try reject(authorized)
        try FileManager.default.removeItem(at: client)
        try FileManager.default.moveItem(at: actual, to: client)
        try FileManager.default.moveItem(at: config, to: actual)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: actual)
        try reject(authorized)
        let listener = HelperListener(auth: auth(authorized))
        XCTAssertFalse(listener.listener(.anonymous(), shouldAcceptNewConnection: connection))
        XCTAssertNil(connection.exportedObject)
    }

    func testJournalUsesPrivateAtomicReplacementAndRejectsLinks() throws {
        let dir = try directory()
        let url = dir.appendingPathComponent("journal")
        let journal = FileJournal(file: PrivateFile(path: url.path, owner: geteuid()))
        let record = OwnershipJournalRecord(originalBaseline: enabled(80), state: .applying)
        try journal.save(record)
        XCTAssertEqual(try journal.load(), record)
        var before = stat(), after = stat()
        XCTAssertEqual(lstat(url.path, &before), 0)
        XCTAssertEqual(before.st_mode, S_IFREG | 0o600)
        try journal.clear()
        XCTAssertNil(try journal.load())
        XCTAssertEqual(lstat(url.path, &after), 0)
        XCTAssertEqual(after.st_mode, S_IFREG | 0o600)
        XCTAssertNotEqual(before.st_ino, after.st_ino)
        XCTAssertEqual(chmod(url.path, 0o644), 0)
        XCTAssertThrowsError(try journal.load())
        XCTAssertThrowsError(try journal.save(record))
        XCTAssertEqual(chmod(url.path, 0o600), 0)
        let victim = dir.appendingPathComponent("victim")
        try FileManager.default.moveItem(at: url, to: victim)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: victim)
        XCTAssertThrowsError(try journal.load())
        XCTAssertThrowsError(try journal.save(record))
        XCTAssertThrowsError(try journal.clear())
        let store = BatteryFixture()
        let service = HelperService(preferences: store, journal: journal, notifier: store, supportsActivation: true, snapshot: { .init() })
        XCTAssertNotNil(service.applyLimit(percent: 60, generation: 1).error)
        XCTAssertTrue(store.writes.isEmpty)
        XCTAssertEqual(try String(contentsOf: victim, encoding: .utf8), "null")
        let alias = dir.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: dir)
        XCTAssertThrowsError(try PrivateFile(path: alias.path + "/victim", owner: geteuid()).read())
    }

    func testPassiveStatusChecksModesIdentityAndVersionWithoutAdmin() throws {
        let payload = Installer.Payload(source: "/bundle/HeadroomLimitHelper", binary: Data([1, 2]),
                                        policy: peer("/bundle/Headroom"))
        var modes: [String: mode_t] = [
            Paths.binaryPath: S_IFREG | 0o755, Paths.plistPath: S_IFREG | 0o644,
            Paths.authPath: S_IFREG | 0o600, Paths.journalPath: S_IFREG | 0o600,
            Paths.supportDirectory: S_IFDIR | 0o755
        ]
        var uid: uid_t = 0, gid: gid_t = 0
        var installed = [Paths.binaryPath: payload.binary, Paths.plistPath: try payload.plist()]
        var scripts = [String]()
        let installer = Installer(payload: { payload }, metadata: { path in
            modes[path].map { .init(uid: uid, gid: gid, mode: $0, links: 1) }
        }, contents: { try XCTUnwrap(installed[$0]) }, runAdministrator: { scripts.append($0) }, supportsActivation: true)
        XCTAssertEqual(installer.checkStatus(), .ready)
        for (path, mode) in modes {
            modes[path] = mode ^ 0o002
            XCTAssertEqual(installer.checkStatus(), .needsUpdate)
            modes[path] = S_IFLNK | 0o755
            XCTAssertEqual(installer.checkStatus(), .needsUpdate)
            modes[path] = mode
        }
        uid = 501
        XCTAssertEqual(installer.checkStatus(), .needsUpdate)
        uid = 0
        gid = 20
        XCTAssertEqual(installer.checkStatus(), .needsUpdate)
        gid = 0
        installed[Paths.binaryPath] = Data([0])
        XCTAssertEqual(installer.checkStatus(), .needsUpdate)
        installed[Paths.binaryPath] = payload.binary
        installed[Paths.plistPath] = try Installer.Payload(source: payload.source, binary: payload.binary,
                                                          policy: peer("/bundle/Headroom", hash: 9)).plist()
        XCTAssertEqual(installer.checkStatus(), .needsUpdate)
        modes.removeValue(forKey: Paths.binaryPath)
        XCTAssertEqual(installer.checkStatus(), .needsUpdate)
        modes.removeValue(forKey: Paths.journalPath)
        XCTAssertEqual(installer.checkStatus(), .missing)
        XCTAssertTrue(scripts.isEmpty)
        try installer.installOrUpdate()
        try installer.uninstall()
        XCTAssertEqual(scripts.count, 2)
    }

    func testPlistAndInstallerPlans() throws {
        let payload = Installer.Payload(source: "/App's Folder/HeadroomLimitHelper", binary: Data([42]),
                                        policy: peer("/bundle/Headroom"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: payload.plist(),
            options: [], format: nil) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, Paths.serviceLabel)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [Paths.binaryPath])
        XCTAssertEqual(plist["MachServices"] as? [String: Bool], [Paths.serviceLabel: true])
        XCTAssertNil(plist["KeepAlive"])
        XCTAssertNil(plist["RunAtLoad"])
        let install = try Installer.installPlan(payload)
        for command in [
            "-o root -g wheel -m 0755 \"$stage/helper\" \"$binary\"",
            "-o root -g wheel -m 0644 \"$stage/plist\" \"$plist\"",
            "-o root -g wheel -m 0600 \"$stage/policy\" \"$policy\"",
            "-o root -g wheel -m 0600 \"$stage/empty\" \"$journal\"",
            "-d -o root -g wheel -m 0755 \"$support\"", "if [ ! -e \"$journal\" ]",
            "launchctl bootout", "launchctl bootstrap system", "launchctl enable",
            payload.digest(payload.binary), try payload.policyData().base64EncodedString()
        ] { XCTAssertTrue(install.contains(command), command) }
        let remove = Installer.uninstallPlan()
        let force = Installer.uninstallPlan(force: true)
        XCTAssertTrue(remove.contains("set -eu"))
        XCTAssertFalse(remove.contains("--restore-and-exit || true"))
        XCTAssertTrue(force.contains("--restore-and-exit || true"))
        let restore = try XCTUnwrap(remove.range(of: "--restore-and-exit"))
        let unload = try XCTUnwrap(remove.range(of: "launchctl bootout"))
        let delete = try XCTUnwrap(remove.range(of: "/bin/rm -f"))
        XCTAssertLessThan(restore.upperBound, unload.lowerBound)
        XCTAssertLessThan(unload.upperBound, delete.lowerBound)
        for script in [install, remove, force, Installer.restorePlan(payload)] {
            XCTAssertFalse(script.contains("com.headroom.chargehelper"))
            let parser = Process()
            parser.executableURL = URL(fileURLWithPath: "/bin/sh")
            parser.arguments = ["-n", "-c", script]
            try parser.run()
            parser.waitUntilExit()
            XCTAssertEqual(parser.terminationStatus, 0)
        }
    }
}
