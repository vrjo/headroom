import ChargeLimitCore
import Foundation
import Security

enum HelperFailure: Error {
    case unsafeFile, invalidPeer, unsupportedPreferences, pending, systemError
}

/// Only a verified private directory may contain policy and journal files.
/// O_NOFOLLOW_ANY covers intermediate path components as well as the leaf.
struct PrivateFile: Sendable {
    let path: String
    var owner: uid_t = 0

    func directory() throws -> Int32 {
        let parent = (path as NSString).deletingLastPathComponent
        let fd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        var s = stat()
        guard fd >= 0, fstat(fd, &s) == 0, s.st_uid == owner, s.st_mode & 0o022 == 0,
              owner != 0 || s.st_gid == 0 else {
            if fd >= 0 { close(fd) }
            throw HelperFailure.unsafeFile
        }
        return fd
    }

    func read() throws -> Data {
        let dir = try directory()
        defer { close(dir) }
        let fd = openat(dir, (path as NSString).lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw HelperFailure.unsafeFile }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
              s.st_uid == owner, owner != 0 || s.st_gid == 0, s.st_nlink == 1,
              s.st_mode & 0o7777 == 0o600, s.st_size <= 65536,
              let data = try file.readToEnd(), data.count == s.st_size
        else { throw HelperFailure.unsafeFile }
        return data
    }
}

protocol PeerCredentialInspector {
    func credentials(for connection: NSXPCConnection) throws -> ChargeLimitPeerPolicy
}

struct SystemPeerInspector: PeerCredentialInspector {
    func credentials(for connection: NSXPCConnection) throws -> ChargeLimitPeerPolicy {
        // Foundation implements this struct-valued getter but omits it from
        // the Swift interface. Fail closed if unavailable. Never fall back to PID.
        let selector = NSSelectorFromString("auditToken")
        guard connection.responds(to: selector), let method = connection.method(for: selector)
        else { throw HelperFailure.invalidPeer }
        typealias Getter = @convention(c) (NSXPCConnection, Selector) -> audit_token_t
        var token = unsafeBitCast(method, to: Getter.self)(connection, selector)
        let uid = audit_token_to_euid(token)
        guard uid == connection.effectiveUserIdentifier else { throw HelperFailure.invalidPeer }
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: &token) { Data($0) }]
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess,
              let code else { throw HelperFailure.invalidPeer }
        return try ChargeLimitPeerPolicy.inspect(code, uid: uid)
    }
}

struct PeerAuth {
    var inspector: any PeerCredentialInspector = SystemPeerInspector()
    var policyFile = PrivateFile(path: ChargeLimitXPCConstants.authPath)

    func authenticate(_ connection: NSXPCConnection) throws -> ChargeLimitPeerPolicy {
        let policy = try JSONDecoder().decode(ChargeLimitPeerPolicy.self, from: policyFile.read())
        let peer = try inspector.credentials(for: connection)
        guard peer.uid == 0 || peer.uid == policy.uid,
              policy.bundleID == ChargeLimitXPCConstants.bundleID, peer.bundleID == policy.bundleID,
              peer.teamID == policy.teamID, policy.teamID != "",
              peer.executablePath == policy.executablePath,
              ChargeLimitPeerPolicy.isCanonicalFile(peer.executablePath),
              policy.cdHash.count == 20, peer.cdHash == policy.cdHash
        else { throw HelperFailure.invalidPeer }
        return peer
    }
}
