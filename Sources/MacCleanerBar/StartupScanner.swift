import AppKit
import Darwin
import Foundation

/// Reads third-party startup entries from launchd and from the modern
/// background-item database. It never changes anything.
final class StartupScanner {
    private var timebase = mach_timebase_info_data_t()
    /// CPU time of each process at the last scan. Pruned on every scan.
    private var previousCPU: [pid_t: (wall: UInt64, cpu: UInt64)] = [:]
    private let coreCount = max(1, ProcessInfo.processInfo.processorCount)

    private var disabledCache: [String: (values: [String: Bool], date: Date)] = [:]
    private let disabledCacheLifetime: TimeInterval = 10

    private var backgroundCache: [BackgroundItemsParser.Record]?
    private var backgroundCacheDate: Date?
    private let backgroundCacheLifetime: TimeInterval = 600

    init() {
        mach_timebase_info(&timebase)
    }

    enum LoginItemsState {
        case loaded
        case needsPermission
        case failed
    }

    struct ScanResult {
        let items: [StartupItem]
        let loginItemsState: LoginItemsState
    }

    // MARK: - Public

    func scan() -> ScanResult {
        let now = mach_absolute_time()
        let processes = ProcessLookup.processesByPath()
        let guiPids = readGUIPids()
        let guiDisabled = readDisabled(domain: "gui/\(getuid())")
        let systemDisabled = readDisabled(domain: "system")

        var items: [StartupItem] = []
        var knownLabels = Set<String>()
        var knownPaths = Set<String>()

        for (directory, kind, domain) in plistDirectories() {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
            for file in files.sorted() where file.hasSuffix(".plist") {
                let path = (directory as NSString).appendingPathComponent(file)
                guard let data = FileManager.default.contents(atPath: path),
                      let plist = (try? PropertyListSerialization.propertyList(
                          from: data, options: [], format: nil)) as? [String: Any],
                      let rawLabel = plist["Label"] as? String
                else { continue }

                let label = rawLabel.trimmingCharacters(in: .whitespaces)
                guard !label.isEmpty, !label.lowercased().hasPrefix("com.apple.") else { continue }

                knownLabels.insert(label)
                knownPaths.insert(path)

                let program = Self.programPath(plist)
                let pid = domain == .gui
                    ? guiPids[label]
                    : program.flatMap { ProcessLookup.pid(forExecutable: $0, in: processes) }
                let disabled = (domain == .gui ? guiDisabled : systemDisabled)[label] == false
                let developer = StartupItem.developer(for: label)
                var item = StartupItem(
                    id: "\(domain.rawValue):\(label)",
                    label: label,
                    name: label,
                    developer: developer,
                    kind: kind,
                    domain: domain,
                    plistPath: path,
                    programPath: program,
                    runAtLoad: (plist["RunAtLoad"] as? Bool) ?? false,
                    keepAlive: plist["KeepAlive"] != nil,
                    isEnabled: !disabled,
                    pid: pid,
                    pidStartTime: nil,
                    memoryBytes: 0,
                    cpuPercent: 0,
                    explanation: StartupItem.explain(label: label, developer: developer, kind: kind)
                )
                if let pid {
                    let sample = sampleProcess(pid, now: now)
                    item.memoryBytes = sample.memory
                    item.cpuPercent = sample.cpu
                    item.pidStartTime = sample.startTime
                }
                items.append(item)
            }
        }

        var seenBackgroundLabels = Set<String>()
        var loginItemsState = LoginItemsState.needsPermission
        var background: [BackgroundItemsParser.Record] = []
        if canReadBackgroundStore() {
            if let cached = backgroundCache,
               let cachedAt = backgroundCacheDate,
               Date().timeIntervalSince(cachedAt) < backgroundCacheLifetime {
                background = cached
                loginItemsState = .loaded
            } else {
                let result = readBackgroundItems()
                if result.ok {
                    backgroundCache = result.records
                    backgroundCacheDate = Date()
                    background = result.records
                    loginItemsState = .loaded
                } else {
                    loginItemsState = .failed
                }
            }
        }
        for record in background {
            if let path = record.path, knownPaths.contains(path) { continue }
            let label = record.cleanIdentifier
            if knownLabels.contains(label) { continue }
            if seenBackgroundLabels.contains(label) { continue }
            seenBackgroundLabels.insert(label)
            if label.lowercased().hasPrefix("com.apple.") { continue }
            if record.developer.lowercased() == "apple" { continue }
            guard let path = record.path else { continue }
            if path.hasPrefix("/System/") { continue }

            let kind: StartupKind = record.type.contains("daemon") ? .daemon : .loginItem
            let pid = record.appPath.flatMap { ProcessLookup.pid(forAppBundle: $0, in: processes) }
            var item = StartupItem(
                id: "btm:\(label)",
                label: label,
                name: record.name.isEmpty ? label : record.name,
                developer: record.developer.isEmpty ? StartupItem.developer(for: label) : record.developer,
                kind: kind,
                domain: .system,
                plistPath: nil,
                programPath: path,
                runAtLoad: true,
                keepAlive: false,
                isEnabled: record.enabled,
                pid: pid,
                pidStartTime: nil,
                memoryBytes: 0,
                cpuPercent: 0,
                explanation: StartupItem.explain(label: label, developer: record.developer, kind: kind)
            )
            if let pid {
                let sample = sampleProcess(pid, now: now)
                item.memoryBytes = sample.memory
                item.cpuPercent = sample.cpu
                item.pidStartTime = sample.startTime
            }
            items.append(item)
        }

        // Drop CPU history for processes that are gone, so a reused PID
        // starts from a clean first reading.
        let livePIDs = Set(items.compactMap { $0.pid })
        previousCPU = previousCPU.filter { livePIDs.contains($0.key) }

        let sorted = items.sorted { lhs, rhs in
            if lhs.kind.sortIndex != rhs.kind.sortIndex {
                return lhs.kind.sortIndex < rhs.kind.sortIndex
            }
            if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return ScanResult(items: sorted, loginItemsState: loginItemsState)
    }

    /// The BTM store is readable only with Full Disk Access. Opening it is
    /// silent: no prompt, just "operation not permitted". Without the
    /// permission we never start sfltool, so macOS cannot ask for a password.
    private func canReadBackgroundStore() -> Bool {
        let directory = "/var/db/com.apple.backgroundtaskmanagement"
        if let files = try? FileManager.default.contentsOfDirectory(atPath: directory),
           files.contains(where: { $0.hasSuffix(".btm") }) {
            return true
        }
        for version in 16...22 {
            let path = "\(directory)/BackgroundItems-v\(version).btm"
            if let handle = FileHandle(forReadingAtPath: path) {
                try? handle.close()
                return true
            }
        }
        return false
    }

    // MARK: - launchd reading

    private func plistDirectories() -> [(String, StartupKind, ItemDomain)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            ("\(home)/Library/LaunchAgents", .userAgent, .gui),
            ("/Library/LaunchAgents", .systemAgent, .gui),
            ("/Library/LaunchDaemons", .daemon, .system)
        ]
    }

    /// `launchctl list` is shared by every plist folder and by the refresh
    /// timer. One call every two seconds is enough for a list that the user
    /// only reads.
    private var guiPidsCache: (values: [String: pid_t], date: Date)?
    private static let guiPidsCacheLifetime: TimeInterval = 2

    private func readGUIPids() -> [String: pid_t] {
        if let cached = guiPidsCache,
           Date().timeIntervalSince(cached.date) < Self.guiPidsCacheLifetime {
            return cached.values
        }
        let values = LaunchctlParser.list(Shell.run("/bin/launchctl", ["list"]).output)
        guiPidsCache = (values, Date())
        return values
    }

    /// Returns label -> enabled. A missing label means enabled.
    /// The answer is cached for a few seconds: three folders ask for it at
    /// the same moment and the answer does not change that fast.
    private func readDisabled(domain: String) -> [String: Bool] {
        if let cached = disabledCache[domain],
           Date().timeIntervalSince(cached.date) < disabledCacheLifetime {
            return cached.values
        }
        let output = Shell.run("/bin/launchctl", ["print-disabled", domain]).output
        let values = LaunchctlParser.disabledServices(output)
        disabledCache[domain] = (values, Date())
        return values
    }

    private static func programPath(_ plist: [String: Any]) -> String? {
        if let program = plist["Program"] as? String { return program }
        if let arguments = plist["ProgramArguments"] as? [String], let first = arguments.first {
            return first
        }
        return nil
    }

    // MARK: - Background items (login items)

    private func readBackgroundItems() -> (records: [BackgroundItemsParser.Record], ok: Bool) {
        let result = Shell.run("/usr/bin/sfltool", ["dumpbtm"], timeout: 5)
        guard result.ok, result.output.contains("Records for UID") else { return ([], false) }
        return (BackgroundItemsParser.records(result.output), true)
    }

    // MARK: - Process cost

    /// Memory in bytes, CPU as a share of all cores (0...100), and start time.
    private func sampleProcess(_ pid: pid_t, now: UInt64) -> (memory: UInt64, cpu: Double, startTime: UInt64?) {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer -> Int32 in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, pointer, size)
        }
        guard status == size else { return (0, 0, ProcessLookup.startTime(pid)) }

        let memory = info.pti_resident_size
        let cpuTime = info.pti_total_user + info.pti_total_system
        var percent = 0.0
        if let old = previousCPU[pid] {
            let wallDelta = machSeconds(now) - machSeconds(old.wall)
            let cpuDelta = Double(cpuTime &- old.cpu) / 1_000_000_000.0
            percent = Self.cpuPercent(cpuDelta: cpuDelta, wallDelta: wallDelta, cores: coreCount)
        }
        previousCPU[pid] = (now, cpuTime)
        return (memory, percent, ProcessLookup.startTime(pid))
    }

    /// CPU time over wall time, as a percentage of one core. Four cores at
    /// full speed give 400 %, so a busy process is not flattened to 100 %.
    static func cpuPercent(cpuDelta: Double, wallDelta: Double, cores: Int) -> Double {
        guard wallDelta > 0.2, cores > 0 else { return 0 }
        let shareOfOneCore = cpuDelta / wallDelta * 100
        return max(0, min(Double(cores) * 100, shareOfOneCore))
    }

    private func machSeconds(_ time: UInt64) -> Double {
        Double(time) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000.0
    }
}
