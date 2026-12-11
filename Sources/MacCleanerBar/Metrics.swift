import Darwin
import Foundation
import IOKit

/// One reading of the machine.
struct MetricSample {
    let date: Date
    let cpuPercent: Double
    let ramUsed: UInt64
    let ramTotal: UInt64
    let ramPercent: Double
    let pressureLevel: Int
    let gpuPercent: Double?
    let diskFree: UInt64
    let diskTotal: UInt64

    var ramPressureText: String {
        switch pressureLevel {
        case 2: return t("presión alta")
        case 4: return t("presión crítica")
        default: return t("presión normal")
        }
    }

    /// Share of the disk in use, from 0 to 100.
    var diskUsedPercent: Double {
        guard diskTotal > 0 else { return 0 }
        return max(0, min(1, 1 - Double(diskFree) / Double(diskTotal))) * 100
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 100 {
            return String(format: "%.0f GB", gb)
        }
        return String(format: "%.1f GB", gb)
    }
}

extension Notification.Name {
    static let metricsDidUpdate = Notification.Name("MacCleanerBar.metricsDidUpdate")
}

/// Reads CPU, memory, GPU and disk with system calls. No subprocesses.
final class MetricsSampler {
    private var previousCPU: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
    private var pageSize: vm_size_t = 16_384
    private var totalRAM: UInt64 = ProcessInfo.processInfo.physicalMemory
    private var gpuService: io_service_t = 0

    deinit {
        if gpuService != 0 {
            IOObjectRelease(gpuService)
        }
    }

    func sample(includeGPU: Bool) -> MetricSample {
        let cpu = cpuPercent()
        let memory = memoryUsage()
        // One filesystem query per tick, not two.
        let disk = diskSpace()
        if !includeGPU, gpuService != 0 {
            IOObjectRelease(gpuService)
            gpuService = 0
        }
        return MetricSample(
            date: Date(),
            cpuPercent: cpu,
            ramUsed: memory.used,
            ramTotal: memory.total,
            ramPercent: memory.percent,
            pressureLevel: memoryPressure(),
            gpuPercent: includeGPU ? gpuPercent() : nil,
            diskFree: disk.free,
            diskTotal: disk.total
        )
    }

    // MARK: - CPU

    private func cpuPercent() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let ticks = (user: info.cpu_ticks.0, system: info.cpu_ticks.1,
                     idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
        defer { previousCPU = ticks }
        guard let old = previousCPU else { return 0 }

        let user = Double(ticks.user &- old.user)
        let system = Double(ticks.system &- old.system)
        let idle = Double(ticks.idle &- old.idle)
        let nice = Double(ticks.nice &- old.nice)
        let total = user + system + idle + nice
        guard total > 0 else { return 0 }
        return max(0, min(100, (user + system + nice) / total * 100))
    }

    // MARK: - Memory

    private func memoryUsage() -> (used: UInt64, total: UInt64, percent: Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        host_page_size(mach_host_self(), &pageSize)
        guard result == KERN_SUCCESS else { return (0, totalRAM, 0) }

        let usedPages = UInt64(stats.active_count)
            + UInt64(stats.wire_count)
            + UInt64(stats.compressor_page_count)
        let used = min(totalRAM, usedPages * UInt64(pageSize))
        let percent = totalRAM > 0 ? Double(used) / Double(totalRAM) * 100 : 0
        return (used, totalRAM, percent)
    }

    private func memoryPressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return Int(level)
    }

    // MARK: - GPU

    /// The accelerator service stays open while sampling. Reading only the
    /// statistics property is much cheaper than reading the whole registry.
    private func gpuPercent() -> Double? {
        if gpuService == 0 {
            gpuService = IOServiceGetMatchingService(
                kIOMainPortDefault, IOServiceMatching("IOAccelerator")
            )
        }
        guard gpuService != 0 else { return nil }
        guard let property = IORegistryEntryCreateCFProperty(
            gpuService, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue(),
            let statistics = property as? [String: Any],
            let value = (statistics["Device Utilization %"] as? NSNumber)?.doubleValue
        else {
            IOObjectRelease(gpuService)
            gpuService = 0
            return nil
        }
        return max(0, min(100, value))
    }

    // MARK: - Disk

    private func diskSpace() -> (free: UInt64, total: UInt64) {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
              let total = (attributes[.systemSize] as? NSNumber)?.uint64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.uint64Value
        else { return (0, 0) }
        return (free, total)
    }
}

/// One timer for the whole app. Sends a notification on the main thread.
final class MetricsEngine {
    static let shared = MetricsEngine()

    private(set) var history: [MetricSample] = []
    private let sampler = MetricsSampler()
    private let queue = DispatchQueue(label: "com.maccleaner.metrics", qos: .utility)
    private var timer: Timer?
    private var busy = false

    /// True while the Monitor tab is visible.
    var samplesGPU = false {
        didSet {
            if samplesGPU && !oldValue { tick() }
        }
    }

    /// GPU is cheap to read but not free: once per second with the panel
    /// open and every four seconds otherwise, for the bar graph.
    private var tickCount = 0

    var latest: MetricSample? { history.last }

    func start() {
        guard timer == nil else { return }
        tick()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard !busy else { return }
        busy = true
        tickCount &+= 1
        let includeGPU = samplesGPU || tickCount % 4 == 0
        queue.async { [weak self] in
            guard let self else { return }
            let sample = self.sampler.sample(includeGPU: includeGPU)
            DispatchQueue.main.async {
                self.busy = false
                self.history.append(sample)
                if self.history.count > 120 {
                    self.history.removeFirst(self.history.count - 120)
                }
                NotificationCenter.default.post(name: .metricsDidUpdate, object: sample)
            }
        }
    }
}
