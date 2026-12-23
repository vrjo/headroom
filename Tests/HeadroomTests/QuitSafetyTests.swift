import XCTest
@testable import Headroom

@MainActor
final class QuitSafetyTests: XCTestCase {
    private func makeProtection(
        own: String = "com.headroom.app",
        shieldedPIDs: Set<pid_t> = [],
        protectedBundleIDs: Set<String> = []
    ) -> CloseEverything.ProtectionContext {
        .init(ownIdentifier: own, shieldedPIDs: shieldedPIDs, protectedBundleIDs: protectedBundleIDs)
    }

    private func makeCandidate(
        pid: pid_t = 5000,
        bundleIdentifier: String? = "com.example.App",
        bundlePath: String? = "/Applications/Example.app",
        activationPolicy: NSApplication.ActivationPolicy = .regular,
        responsiblePID: pid_t? = nil,
        isTerminated: Bool = false
    ) -> CloseEverything.Candidate {
        .init(
            pid: pid,
            identity: ProcessIdentity(pid: pid, startedAtMicroseconds: 123_456),
            bundleIdentifier: bundleIdentifier,
            bundlePath: bundlePath,
            activationPolicy: activationPolicy,
            responsiblePID: responsiblePID,
            isTerminated: isTerminated
        )
    }

    func testNotificationQuitRechecksLiveGroupProtectionAndVisibility() throws {
        try withIsolatedMonitor { model, _ in
            let protected = model.protectedGroups
            defer { model.protectedGroups = protected }
            let identity = ProcessIdentity(pid: 200_001, startedAtMicroseconds: 1)
            func entry(_ id: ProcessIdentity, killable: Bool = true) -> ProcessEntry {
                ProcessEntry(identity: id, name: "Test", path: "", footprint: 0, cpuPercent: 0,
                             uid: getuid(), ppid: 1, killable: killable)
            }
            var group = AppGroup(id: "vendor", name: "Test", processes: [entry(identity)], memberIDs: ["app"])
            model.protectedGroups = []
            model.finishProcessScan([group], at: Date())
            XCTAssertEqual(model.notificationTarget(for: identity)?.identity, identity)
            model.protectedGroups = ["app"]
            XCTAssertNil(model.notificationTarget(for: identity))
            model.protectedGroups = ["vendor"]
            XCTAssertNil(model.notificationTarget(for: identity))
            model.protectedGroups = []
            group.isSystem = true
            model.finishProcessScan([group], at: Date())
            XCTAssertNil(model.notificationTarget(for: identity))
            model.showEverything = true
            model.finishProcessScan([group], at: Date())
            XCTAssertNotNil(model.notificationTarget(for: identity))
            model.finishProcessScan(nil, at: Date())
            XCTAssertNil(model.notificationTarget(for: identity))
            group.processes = [entry(identity, killable: false), entry(.init(pid: 200_002, startedAtMicroseconds: 1))]
            model.finishProcessScan([group], at: Date())
            XCTAssertNil(model.notificationTarget(for: identity))
            group.processes = [entry(.init(pid: identity.pid, startedAtMicroseconds: 2))]
            model.finishProcessScan([group], at: Date())
            XCTAssertNil(model.notificationTarget(for: identity))
            model.finishProcessScan([], at: Date())
            XCTAssertNil(model.notificationTarget(for: identity))
        }
    }

    func testForceConfirmationExpiresMonotonicallyForProcessAndGroup() {
        let start = ContinuousClock.now
        let first = ProcessIdentity(pid: 5000, startedAtMicroseconds: 1)
        let second = ProcessIdentity(pid: 5001, startedAtMicroseconds: 2)
        let recycled = ProcessIdentity(pid: first.pid, startedAtMicroseconds: 3)
        for targets in [Set([first]), Set([first, second])] {
            let confirmation = QuitConfirmation(identities: targets, armedAt: start)
            let current = targets.union([recycled]).subtracting([first])
            func resolve(_ intent: QuitIntent, after seconds: Double) -> Set<ProcessIdentity>? {
                intent.forceTargets(current: current, confirmation: confirmation,
                                    now: start.advanced(by: .seconds(seconds)))
            }
            XCTAssertNil(resolve(.graceful, after: 1))
            XCTAssertEqual(resolve(.confirmedForce, after: 29.999), targets.subtracting([first]))
            XCTAssertNil(resolve(.confirmedForce, after: 30))
            XCTAssertNil(resolve(.confirmedForce, after: 31))
            XCTAssertNil(resolve(.confirmedForce, after: -1))
            XCTAssertNil(QuitIntent.confirmedForce.forceTargets(current: current, confirmation: nil))
            XCTAssertEqual(resolve(.explicitForce, after: 31), current)
        }
    }

    func testQuitAllIntersectsReviewedIdentitiesAtBothStages() throws {
        let app = makeCandidate()
        let other = makeCandidate(pid: 5001, bundleIdentifier: "com.example.Other")
        let later = makeCandidate(pid: 5002)
        let recycled = CloseEverything.Candidate(pid: app.pid,
            identity: .init(pid: app.pid, startedAtMicroseconds: 999),
            bundleIdentifier: app.bundleIdentifier, bundlePath: app.bundlePath,
            activationPolicy: .regular, responsiblePID: nil, isTerminated: false)
        func eligible(_ candidates: [CloseEverything.Candidate], _ protection: CloseEverything.ProtectionContext,
                      _ reviewed: CloseEverything.Snapshot? = nil) -> CloseEverything.Snapshot {
            Set(candidates.compactMap { CloseEverything.eligibleTarget($0, protection: protection, reviewed: reviewed) })
        }
        let reviewed = eligible([app, other], makeProtection())
        XCTAssertEqual(reviewed.count, 2)
        let sent = eligible([app, other, later], makeProtection(shieldedPIDs: [other.pid]), reviewed)
        XCTAssertEqual(sent, eligible([app], makeProtection()))
        XCTAssertEqual(eligible([app, other, later], makeProtection(), sent), sent)
        XCTAssertTrue(eligible([recycled, other, later], makeProtection(), sent).isEmpty)
        XCTAssertTrue(eligible([makeCandidate(activationPolicy: .prohibited)], makeProtection(), sent).isEmpty)
        XCTAssertTrue(eligible([makeCandidate(bundleIdentifier: "changed")], makeProtection(), sent).isEmpty)
        XCTAssertTrue(eligible([app], makeProtection(protectedBundleIDs: ["com.example.App"]), sent).isEmpty)
        XCTAssertEqual(reviewed.count, 2)
    }

    func testQuitAllSnapshotIsHeldUntilDismissal() throws {
        try withIsolatedMonitor { model, _ in
            model.finishProcessScan([], at: Date())
            model.confirmingQuitAll = true
            let reviewed = try XCTUnwrap(model.quitAllSnapshot)
            model.confirmingQuitAll = true
            XCTAssertEqual(model.quitAllSnapshot, reviewed)
            model.confirmingQuitAll = false
            XCTAssertNil(model.quitAllSnapshot)
            model.confirmingQuitAll = true
            model.finishProcessScan(nil, at: Date())
            XCTAssertNil(model.quitAllSnapshot)
            model.finishProcessScan([], at: Date())
        }
    }

    func testSystemAndOwnIdentifiersAreNeverTargeted() {
        let protection = makeProtection()
        let shieldedIDs = [
            "com.headroom.app",
            "com.apple.finder",
            "com.apple.dock",
            "com.apple.dock.extra",
            "com.apple.dock.customwidget",
            "com.apple.loginwindow",
            "com.apple.systemuiserver",
            "com.apple.controlcenter",
            "com.apple.notificationcenterui",
            "com.apple.WindowManager"
        ]
        for id in shieldedIDs {
            let candidate = makeCandidate(bundleIdentifier: id)
            XCTAssertFalse(CloseEverything.isEligible(candidate, protection: protection), "Expected \(id) to be protected")
        }
    }

    func testHelperXPCAndSystemComponentsAreExcluded() {
        let protection = makeProtection()

        // Prohibited background daemon
        XCTAssertFalse(CloseEverything.isEligible(makeCandidate(activationPolicy: .prohibited), protection: protection))
        // Helper with distinct responsible PID
        XCTAssertFalse(CloseEverything.isEligible(makeCandidate(pid: 5000, responsiblePID: 4000), protection: protection))
        // Accessory under /System/ or XPCServices
        XCTAssertFalse(CloseEverything.isEligible(
            makeCandidate(bundlePath: "/System/Library/CoreServices/Agent.app", activationPolicy: .accessory),
            protection: protection
        ))
        XCTAssertFalse(CloseEverything.isEligible(
            makeCandidate(bundlePath: "/Applications/Foo.app/Contents/XPCServices/Helper.xpc", activationPolicy: .accessory),
            protection: protection
        ))
        // Regular user app is eligible
        XCTAssertTrue(CloseEverything.isEligible(makeCandidate(), protection: protection))
    }

    func testFreshRevalidationBlocksEscalationWhenProtectedDuringGraceWindow() {
        let identity = ProcessIdentity(pid: 5000, startedAtMicroseconds: 999_000)
        let initial = makeProtection()

        // Initially eligible to escalate if alive and identity matches.
        XCTAssertTrue(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: identity,
            isTerminated: false,
            freshProtection: initial,
            isIdentityCurrent: { $0 == identity }
        ))

        // User protects by PID during the 6s grace window -> MUST NOT force-terminate.
        let protectedByPID = makeProtection(shieldedPIDs: [5000])
        XCTAssertFalse(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: identity,
            isTerminated: false,
            freshProtection: protectedByPID,
            isIdentityCurrent: { $0 == identity }
        ))

        // User protects by bundle ID during the 6s grace window -> MUST NOT force-terminate.
        let protectedByBundle = makeProtection(protectedBundleIDs: ["com.example.App"])
        XCTAssertFalse(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: identity,
            isTerminated: false,
            freshProtection: protectedByBundle,
            isIdentityCurrent: { $0 == identity }
        ))
    }

    func testFreshRevalidationBlocksEscalationOnRecycledPIDOrMissingIdentity() {
        let identity = ProcessIdentity(pid: 5000, startedAtMicroseconds: 999_000)
        let protection = makeProtection()

        // Recycled PID (identity no longer current) -> MUST NOT force-terminate.
        XCTAssertFalse(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: identity,
            isTerminated: false,
            freshProtection: protection,
            isIdentityCurrent: { _ in false }
        ))

        // Missing captured identity -> MUST NOT force-terminate.
        XCTAssertFalse(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: nil,
            isTerminated: false,
            freshProtection: protection,
            isIdentityCurrent: { _ in true }
        ))

        // Already terminated -> MUST NOT force-terminate.
        XCTAssertFalse(CloseEverything.shouldEscalate(
            pid: 5000,
            bundleIdentifier: "com.example.App",
            capturedIdentity: identity,
            isTerminated: true,
            freshProtection: protection,
            isIdentityCurrent: { _ in true }
        ))
    }

    func testCurrentIdentityLookupMatchesSelfAndRejectsStaleStartTime() throws {
        let ownPID = getpid()
        let live = try XCTUnwrap(CloseEverything.currentIdentity(for: ownPID))
        XCTAssertEqual(live.pid, ownPID)
        XCTAssertTrue(live.isCurrent(expectedUID: getuid()))

        let stale = ProcessIdentity(pid: ownPID, startedAtMicroseconds: live.startedAtMicroseconds - 1)
        XCTAssertFalse(stale.isCurrent(expectedUID: getuid()))
        XCTAssertNil(CloseEverything.currentIdentity(for: 1))
    }
}
