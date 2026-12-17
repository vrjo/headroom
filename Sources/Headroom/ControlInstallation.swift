import Foundation
import Security
import CryptoKit
import ControlShared

enum ControlInstallation {
    private static let paths = ControlPaths.self

    static var installed: Bool {
        exists(paths.plist) || exists(paths.binary)
    }

    static var pending: Bool { pending(marker: paths.marker) }

    static func pending(marker: (Int) -> String) -> Bool {
        paths.pending(at: marker(0)) || paths.pending(at: marker(1))
    }

    private static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Liest die Identität des laufenden Prozesses, nicht die einer inzwischen
    /// eventuell ausgetauschten App auf der Platte.
    private static func identity() -> (String, String)? {
        var code: SecCode?
        var executable: SecStaticCode?
        var raw: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
              let info = raw as? [String: Any],
              info[kSecCodeInfoIdentifier as String] as? String == "com.headroom.app",
              let hash = info[kSecCodeInfoUnique as String] as? Data,
              let signed = info[kSecCodeInfoPList as String] as? [String: Any],
              let expected = signed["HeadroomControlSHA256"] as? String else { return nil }
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        var requirement: SecRequirement?
        guard let rule = paths.requirement(hex),
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return nil }
        return (hex, expected)
    }

    private static func payload() -> String? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/HeadroomControlDaemon")
        guard let (hash, expected) = identity(), let bytes = try? Data(contentsOf: url),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected
        else { return nil }
        return installScript(bytes, hash: hash, uid: getuid())
    }

    /// Ausschließlich geprüfte Bytes, Hex-Ziffern und eine UID gelangen in
    /// das Skript. Root liest nie einen nutzerbeschreibbaren Quellpfad.
    static func installScript(_ bytes: Data, hash: String, uid: uid_t) -> String? {
        guard ControlPaths.requirement(hash) != nil, uid != 0, (1...500_000).contains(bytes.count) else { return nil }
        let plist: [String: Any] = [
            "Label": paths.label, "ProgramArguments": [paths.binary, hash, String(uid)],
            "MachServices": [paths.label: true], "RunAtLoad": true, "KeepAlive": true,
            "ThrottleInterval": 5
        ]
        guard let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        else { return nil }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return preflight + "\n" + """
            printf '%s' '\(bytes.base64EncodedString())' | /usr/bin/base64 -D > "$lock/helper"
            printf '%s' '\(xml.base64EncodedString())' | /usr/bin/base64 -D > "$lock/job"
            actual=$(/usr/bin/openssl dgst -sha256 -r "$lock/helper")
            test "${actual%% *}" = '\(digest)'
            /usr/bin/codesign --verify --strict "$lock/helper"
            /usr/bin/plutil -lint "$lock/job" >/dev/null
            /bin/chmod 755 "$lock/helper"
            /bin/chmod 644 "$lock/job"
            unload
            /bin/mv -f "$lock/helper" '\(paths.binary)'
            /bin/mv -f "$lock/job" '\(paths.plist)'
            /bin/launchctl bootstrap system '\(paths.plist)'
            """
    }

    static var removeScript: String {
        preflight + "\n" + """
            unload
            /bin/rm -f '\(paths.plist)' '\(paths.binary)'
            """
    }

    private static var preflight: String {
        """
        set -eu
        umask 077
        PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export PATH
        secure_dir() {
            test -d "$1" && test ! -L "$1" || exit 1
            case "$(/usr/bin/stat -f '%u:%Sp' "$1")" in
                0:drwxr-xr-x|0:drwxr-xr-t) ;;
                *) exit 1 ;;
            esac
            test "$(/bin/ls -lde "$1" | /usr/bin/wc -l)" -eq 1
        }
        secure_dir /Library
        secure_dir /Library/LaunchDaemons
        secure_dir /Library/PrivilegedHelperTools
        dir='\(paths.directory)'
        lock='\(paths.installing)'
        if test ! -d "$dir"; then /bin/mkdir -m 755 "$dir"; fi
        secure_dir "$dir"
        /bin/mkdir "$lock"
        trap '/bin/rm -f "$lock/helper" "$lock/job"; /bin/rmdir "$lock"' EXIT
        for file in '\(paths.plist)' '\(paths.binary)'; do
            test ! -L "$file"
            test ! -e "$file" || test -f "$file" || exit 1
        done
        idle() {
            test ! -L '\(paths.marker(0))' || exit 1
            test ! -e '\(paths.marker(0))' || exit 1
            test ! -L '\(paths.marker(1))' || exit 1
            test ! -e '\(paths.marker(1))' || exit 1
        }
        unload() {
            idle
            if /bin/launchctl print system/\(paths.label) >/dev/null 2>&1; then
                /bin/launchctl bootout system/\(paths.label)
            fi
            idle
        }
        """
    }

    static func authorize(install: Bool) async -> String {
        await Task.detached {
            guard !pending else { return "Restore automatic cooling first." }
            guard let script = install ? payload() : removeScript else {
                return "Could not verify the bundled helper. Rebuild Headroom."
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "on run args\ndo shell script (item 1 of args) with administrator privileges\nend run", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 { return "" }
            } catch {}
            return "Helper change cancelled or failed."
        }.value
    }
}
