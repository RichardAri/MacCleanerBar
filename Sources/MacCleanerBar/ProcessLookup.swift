import Darwin
import Foundation

/// Read-only questions about running processes.
enum ProcessLookup {
    /// Start time of a process in microseconds. Two different processes never
    /// share a PID and a start time, so this is a safe identity check before
    /// sending a signal.
    static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, pointer, size)
        }
        guard result == size else { return nil }
        return UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec)
    }

    static func executablePath(_ pid: pid_t) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE is 4 * MAXPATHLEN, but the macro is not
        // visible to Swift.
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count) * Int32(MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        return Array(pids.prefix(Int(filled)))
    }

    /// Executable path -> PID for every process this user can see.
    static func processesByPath() -> [String: pid_t] {
        var result: [String: pid_t] = [:]
        for pid in allPIDs() where pid > 0 {
            guard let path = executablePath(pid) else { continue }
            if result[path] == nil {
                result[path] = pid
            }
        }
        return result
    }

    /// PID of the process that runs the given executable path.
    static func pid(forExecutable path: String, in table: [String: pid_t]) -> pid_t? {
        if let pid = table[path] { return pid }
        let resolved = (path as NSString).resolvingSymlinksInPath
        if resolved != path, let pid = table[resolved] { return pid }
        for (executable, pid) in table where (executable as NSString).resolvingSymlinksInPath == resolved {
            return pid
        }
        return nil
    }

    /// PID of the app whose bundle is at the given path.
    static func pid(forAppBundle path: String, in table: [String: pid_t]) -> pid_t? {
        var clean = path
        if clean.hasSuffix("/") { clean.removeLast() }
        let prefix = clean + "/Contents/MacOS/"
        if let match = table.keys.first(where: { $0.hasPrefix(prefix) }) {
            return table[match]
        }
        return nil
    }
}
