import AppKit
import Darwin
import IOKit
import IOKit.ps

/// CPU, GPU, memory, network, disk, battery health and the busiest processes.
/// Samples only while the System tab is on screen.
@MainActor
final class SystemMonitor: ObservableObject {
    struct Proc: Identifiable {
        let id: Int32
        let name: String
        let cpu: Double
        let memoryMB: Double
        let app: NSRunningApplication?
    }

    enum Sort { case cpu, memory }

    @Published private(set) var cpu: Double = 0
    @Published private(set) var gpu: Double?
    @Published private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    let coreCount = ProcessInfo.processInfo.activeProcessorCount
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var netIn: Double = 0
    @Published private(set) var netOut: Double = 0
    @Published private(set) var diskFree: Int64 = 0
    @Published private(set) var diskTotal: Int64 = 0
    @Published private(set) var thermal: ProcessInfo.ThermalState = .nominal
    @Published private(set) var processes: [Proc] = []
    @Published private(set) var batteryHealth: Int?
    @Published private(set) var batteryCycles: Int?
    @Published private(set) var batteryTemperature: Double?
    @Published private(set) var batteryWatts: Double?
    @Published private(set) var adapterWatts: Int?
    @Published private(set) var timeRemaining: TimeInterval?
    @Published var sort: Sort = .cpu { didSet { sampleProcesses() } }

    private var timer: Timer?
    private var activeCount = 0
    private var prevCPU: (busy: UInt64, total: UInt64)?
    private var prevNet: (inBytes: UInt64, outBytes: UInt64, date: Date)?
    private let historyLength = 40

    var memoryFraction: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }

    func setActive(_ active: Bool) {
        activeCount = max(0, activeCount + (active ? 1 : -1))
        if activeCount > 0, timer == nil {
            sample()
            let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if activeCount == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    private func sample() {
        cpu = sampleCPU()
        gpu = Self.sampleGPU()
        memoryUsed = Self.sampleMemory()
        push(&cpuHistory, cpu)
        push(&gpuHistory, gpu ?? 0)
        push(&memoryHistory, memoryFraction * 100)
        sampleNetwork()
        sampleDisk()
        sampleBattery()
        thermal = ProcessInfo.processInfo.thermalState
        sampleProcesses()
    }

    private func push(_ history: inout [Double], _ value: Double) {
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }

    // MARK: CPU

    private func sampleCPU() -> Double {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return cpu }
        let user = UInt64(load.cpu_ticks.0), system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2), nice = UInt64(load.cpu_ticks.3)
        let busy = user + system + nice
        let total = busy + idle
        defer { prevCPU = (busy, total) }
        guard let prev = prevCPU, total > prev.total else { return cpu }
        return Double(busy - prev.busy) / Double(total - prev.total) * 100
    }

    // MARK: GPU

    private static func sampleGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["PerformanceStatistics"] as? [String: Any],
               let util = stats["Device Utilization %"] as? NSNumber {
                best = max(best ?? 0, util.doubleValue)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return best
    }

    // MARK: Memory

    private static func sampleMemory() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = UInt64(getpagesize())
        // Same idea as Activity Monitor's "Memory Used": app memory + wired + compressed.
        let app = UInt64(stats.internal_page_count) - UInt64(min(stats.purgeable_count, stats.internal_page_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    // MARK: Network

    private func sampleNetwork() {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
        defer { freeifaddrs(ifaddr) }
        var inBytes: UInt64 = 0, outBytes: UInt64 = 0
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.ifa_data,
                  String(cString: ifa.ifa_name).hasPrefix("en") else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            inBytes += UInt64(d.ifi_ibytes)
            outBytes += UInt64(d.ifi_obytes)
        }
        let now = Date()
        if let prev = prevNet, inBytes >= prev.inBytes, outBytes >= prev.outBytes {
            let dt = max(0.1, now.timeIntervalSince(prev.date))
            netIn = Double(inBytes - prev.inBytes) / dt
            netOut = Double(outBytes - prev.outBytes) / dt
        }
        prevNet = (inBytes, outBytes, now)
    }

    // MARK: Disk

    private func sampleDisk() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return }
        diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
        diskTotal = Int64(values.volumeTotalCapacity ?? 0)
    }

    // MARK: Battery health

    private func sampleBattery() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> Double? {
            (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue
        }
        // Newer macOS keeps the capacities inside "BatteryData".
        let data = IORegistryEntryCreateCFProperty(service, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        let design = (data?["DesignCapacity"] as? NSNumber)?.doubleValue ?? number("DesignCapacity")
        let raw = (data?["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue ?? number("AppleRawMaxCapacity")
        if let design, design > 0, let raw {
            batteryHealth = min(100, Int((raw / design * 100).rounded()))
        }
        batteryCycles = number("CycleCount").map { Int($0) }
        batteryTemperature = number("Temperature").map { $0 / 100 }
        if let mv = number("Voltage"), let ma = number("InstantAmperage") {
            batteryWatts = abs(mv * ma) / 1_000_000
        }
        if let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            adapterWatts = details[kIOPSPowerAdapterWattsKey] as? Int
        } else {
            adapterWatts = nil
        }
        let estimate = IOPSGetTimeRemainingEstimate()
        timeRemaining = estimate > 0 ? estimate : nil
    }

    // MARK: Processes

    private func sampleProcesses() {
        let sortFlag = sort == .cpu ? "-r" : "-m"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/ps")
            task.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm=", sortFlag]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(12)
            let rows: [(Int32, Double, Double, String)] = lines.compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
                guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let rss = Double(parts[2]) else { return nil }
                return (pid, cpu, rss / 1024, String(parts[3]))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let own = ProcessInfo.processInfo.processIdentifier
                    self.processes = rows
                        .filter { $0.0 != own && $0.3 != "kernel_task" }
                        .prefix(6)
                        .map { pid, cpu, mem, name in
                            let app = NSRunningApplication(processIdentifier: pid)
                            return Proc(id: pid, name: app?.localizedName ?? name, cpu: cpu, memoryMB: mem, app: app)
                        }
                }
            }
        }
    }

    // MARK: Formatting

    static func bytes(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .decimal
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }

    var thermalText: String {
        switch thermal {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Very hot"
        @unknown default: return "—"
        }
    }
}
