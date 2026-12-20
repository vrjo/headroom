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
