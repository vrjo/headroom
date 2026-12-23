import ChargeLimitCore
import CryptoKit
import Foundation
import Security

private typealias Paths = ChargeLimitXPCConstants

struct ChargeLimitInstaller {
    enum Status { case missing, needsUpdate, ready }

    struct Metadata {
        let uid: uid_t
        let gid: gid_t
        let mode: mode_t
        let links: Int

        static func inspect(_ path: String) -> Self? {
            var s = stat()
            guard lstat(path, &s) == 0 else { return nil }
            return Self(uid: s.st_uid, gid: s.st_gid, mode: s.st_mode, links: Int(s.st_nlink))
        }

        func matches(_ expected: mode_t) -> Bool {
            uid == 0 && gid == 0 && mode == expected && (expected & S_IFMT == S_IFDIR || links == 1)
        }
    }

    struct Payload {
        let source: String
        let binary: Data
        let policy: ChargeLimitPeerPolicy

        static func bundled() throws -> Self {
            var code: SecCode?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
                throw CocoaError(.fileReadNoPermission)
            }
            let identity = try ChargeLimitPeerPolicy.inspect(code, uid: getuid())
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/" + Paths.binaryName)
            guard ChargeLimitPeerPolicy.isCanonicalFile(url.path) else { throw CocoaError(.fileReadNoPermission) }
            let binary = try Data(contentsOf: url)
            var app: SecStaticCode?
            let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)
            guard SecCodeCopyStaticCode(code, [], &app) == errSecSuccess, let app,
                  SecStaticCodeCheckValidity(app, flags, nil) == errSecSuccess
            else { throw CocoaError(.fileReadNoPermission) }
            return Self(source: url.path, binary: binary, policy: identity)
        }

        func policyData() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(policy)
        }

        func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        func plist() throws -> Data {
            // The unprivileged app can compare this fingerprint on upgrades
            // without opening the root-only authentication policy.
            let fields: [String: Any] = [
                "Label": Paths.serviceLabel, "ProgramArguments": [Paths.binaryPath],
                "MachServices": [Paths.serviceLabel: true], "UserName": "root",
                "Comment": "Headroom " + digest(try policyData())
            ]
            return try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
        }
    }

    var payload: () throws -> Payload = Payload.bundled
    var metadata: (String) -> Metadata? = Metadata.inspect
    var contents: (String) throws -> Data = { try Data(contentsOf: URL(fileURLWithPath: $0)) }
    var runAdministrator: (String) throws -> Void = execute
    var supportsActivation = ChargeLimitPolicy.supportsActivation

    func checkStatus() -> Status {
        guard let binary = metadata(Paths.binaryPath) else {
            // A partial uninstall can leave an owned journal behind.
            return metadata(Paths.journalPath) == nil ? .missing : .needsUpdate
        }
        guard binary.matches(S_IFREG | 0o755),
              metadata(Paths.plistPath)?.matches(S_IFREG | 0o644) == true,
              metadata(Paths.supportDirectory)?.matches(S_IFDIR | 0o755) == true,
              metadata(Paths.authPath)?.matches(S_IFREG | 0o600) == true,
              metadata(Paths.journalPath)?.matches(S_IFREG | 0o600) == true
        else { return .needsUpdate }
        do {
            let expected = try payload()
            guard try contents(Paths.binaryPath) == expected.binary,
                  try contents(Paths.plistPath) == expected.plist() else { return .needsUpdate }
            return .ready
        } catch { return .needsUpdate }
    }

    // Only call these two entry points from explicit user actions.
    func installOrUpdate(force: Bool = false) throws {
        // A system LaunchDaemon survives reboot and starts on demand. A stopped
        // process (or an installation completed by another window) needs no prompt,
        // unless force is requested to re-register a missing LaunchDaemon.
        guard force || checkStatus() != .ready else { return }
        guard supportsActivation else { throw CocoaError(.featureUnsupported) }
        try runAdministrator(try Self.installPlan(payload()))
    }

    // After an app update the old daemon may reject the new signing identity.
    // Run only the signed restore command, without installing or registering a service.
    func restoreExisting() throws {
        guard metadata(Paths.journalPath)?.matches(S_IFREG | 0o600) == true else {
            throw CocoaError(.fileReadNoPermission)
        }
        try runAdministrator(try Self.restorePlan(payload()))
    }

    func uninstall(force: Bool = false) throws { try runAdministrator(Self.uninstallPlan(force: force)) }

    private static func execute(_ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
            on run argv
                do shell script (item 1 of argv) with administrator privileges
            end run
            """, script]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }

    private static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static let preamble = """
        set -eu
        umask 077
        binary=\(quote(Paths.binaryPath))
        plist=\(quote(Paths.plistPath))
        support=\(quote(Paths.supportDirectory))
        policy=\(quote(Paths.authPath))
        journal=\(quote(Paths.journalPath))
        service=system/\(Paths.serviceLabel)
        for dir in /Library '/Library/Application Support' /Library/LaunchDaemons /Library/PrivilegedHelperTools "$support"; do
            [ ! -L "$dir" ] || exit 1
            if [ -e "$dir" ]; then
                [ -d "$dir" ] && [ "$(/usr/bin/stat -f '%u:%OLp' "$dir")" = 0:755 ] || exit 1
            fi
        done
        for file in "$binary" "$plist" "$policy" "$journal"; do
            [ ! -L "$file" ] || exit 1
            if [ -e "$file" ]; then
                [ -f "$file" ] && [ "$(/usr/bin/stat -f '%u:%g:%l' "$file")" = 0:0:1 ] || exit 1
            fi
        done
        """

    private static let unload = """
        if /bin/launchctl print "$service" >/dev/null 2>&1; then
            /bin/launchctl bootout "$service"
        fi
        """

    private static func stageHelper(_ payload: Payload) -> String {
        """
            stage=$(/usr/bin/mktemp -d "$support/.install.XXXXXXXX")
            trap '/bin/rm -rf "$stage"' EXIT
            source=\(quote(payload.source))
            [ -f "$source" ] && [ ! -L "$source" ] || exit 1
            /usr/bin/install -o root -g wheel -m 0755 "$source" "$stage/helper"
            hash=$(/usr/bin/shasum -a 256 < "$stage/helper")
            [ "${hash%% *}" = "\(payload.digest(payload.binary))" ] || exit 1
            /usr/bin/codesign --verify --strict "$stage/helper"
        """
    }

    static func restorePlan(_ payload: Payload) -> String {
        """
            \(preamble)
            [ -f "$journal" ] && [ "$(/usr/bin/stat -f '%OLp' "$journal")" = 600 ] || exit 1
            \(stageHelper(payload))
            "$stage/helper" --restore-and-exit
        """
    }

    static func installPlan(_ payload: Payload) throws -> String {
        let policy = try payload.policyData().base64EncodedString()
        let plist = try payload.plist().base64EncodedString()
        return """
            \(preamble)
            [ -d /Library/PrivilegedHelperTools ] || /usr/bin/install -d -o root -g wheel -m 0755 /Library/PrivilegedHelperTools
            /usr/bin/install -d -o root -g wheel -m 0755 "$support"
            \(stageHelper(payload))
            printf %s '\(policy)' | /usr/bin/base64 -D > "$stage/policy"
            printf %s '\(plist)' | /usr/bin/base64 -D > "$stage/plist"
            /usr/bin/plutil -lint "$stage/plist"
            \(unload)
            /usr/bin/install -o root -g wheel -m 0755 "$stage/helper" "$binary"
            /usr/bin/install -o root -g wheel -m 0644 "$stage/plist" "$plist"
            /usr/bin/install -o root -g wheel -m 0600 "$stage/policy" "$policy"
            if [ ! -e "$journal" ]; then
                printf null > "$stage/empty"
                /usr/bin/install -o root -g wheel -m 0600 "$stage/empty" "$journal"
            else
                /bin/chmod 0600 "$journal"
            fi
            /bin/launchctl enable "$service"
            /bin/launchctl bootstrap system "$plist"
            """
    }

    static func uninstallPlan(force: Bool = false) -> String {
        """
        \(preamble)
        # Revoke access before taking the restore lock. On failure allow retries.
        stage=$(/usr/bin/mktemp -d "$support/.uninstall.XXXXXXXX")
        trap 'if [ -f "$stage/policy" ]; then /bin/mv "$stage/policy" "$policy"; fi; /bin/rmdir "$stage"' EXIT
        if [ -f "$policy" ]; then /bin/mv "$policy" "$stage/policy"; fi
        if [ -f "$binary" ] && [ "$(/usr/bin/stat -f '%OLp' "$binary")" = 755 ]; then
            "$binary" --restore-and-exit\(force ? " || true" : "")
        else
            \(force ? ":" : "exit 1")
        fi
        \(unload)
        /bin/rm -f "$plist" "$binary" "$journal" "$stage/policy"
        """
    }
}
