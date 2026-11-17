import Darwin

public enum OpenFiles {
    public static let maxDescriptors = 4096

    /// Pfade der Vnode-fds in fd-Reihenfolge; nil bei Listenfehlern, leer ohne Treffer.
    public static func vnodePaths(pid: pid_t) -> [String]? {
        errno = 0
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        let sizeError = errno
        guard needed > 0 else { return sizeError == 0 ? [] : nil }

        let stride = MemoryLayout<proc_fdinfo>.stride
        let capacity = min(maxDescriptors, Int(needed) / stride)
        guard capacity > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let (received, listError) = descriptors.withUnsafeMutableBytes { buffer -> (Int32, Int32) in
            errno = 0
            let count = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
            let error = errno
            return (count, error)
        }
        guard received > 0 else { return listError == 0 ? [] : nil }

        let count = min(capacity, Int(received) / stride)
        var paths: [String] = []
        for descriptor in descriptors.prefix(count).sorted(by: { $0.proc_fd < $1.proc_fd }) {
            guard descriptor.proc_fdtype == PROX_FDTYPE_VNODE else { continue }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.stride)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else {
                continue
            }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { bytes -> String? in
                let bounded = bytes.prefix(Int(MAXPATHLEN))
                guard let end = bounded.firstIndex(of: 0) else { return nil }
                return String(bytes: bounded.prefix(end), encoding: .utf8)
            }
            if let path { paths.append(path) }
        }
        return paths
    }
}
