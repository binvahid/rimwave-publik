import Foundation

/// One system-wide reading. No per-process enumeration or audio data is involved.
struct SystemVitals: Equatable, Sendable {
    var cpu: Double?
    var memory: MemoryUsage?
    var temperature: TemperatureReading?
    var thermal: ProcessInfo.ThermalState?

    var cpuText: String { cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    var memoryText: String { memory.map { "\(Int(($0.fraction * 100).rounded()))%" } ?? "–" }
    var temperatureText: String { temperature.map { "\(Int($0.celsius.rounded()))°C" } ?? "–" }
    var thermalText: String {
        switch thermal {
        case .nominal: return "Normal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        default: return "–"
        }
    }

    var description: String {
        let label = temperature?.label ?? "CPU"
        return "CPU \(cpuText), RAM \(memory?.detail ?? memoryText), \(label) temperature \(temperatureText), thermal state \(thermalText)"
    }
}

/// CPU counters are cumulative across all cores. Take unsigned deltas per state
/// so crossing the 32-bit tick boundary still yields the right interval.
struct CPUTicks: Sendable {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    func load(since previous: Self) -> Double? {
        let busy = UInt64(user &- previous.user) + UInt64(system &- previous.system)
            + UInt64(nice &- previous.nice)
        let total = busy + UInt64(idle &- previous.idle)
        return total == 0 ? nil : Double(busy) / Double(total)
    }

    static func read() -> Self? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return Self(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }
}

struct MemoryUsage: Equatable, Sendable {
    let used: UInt64
    let total: UInt64
    var fraction: Double { Double(used) / Double(total) }
    var detail: String {
        let gb = 1_073_741_824.0
        return String(format: "%.1f / %.0f GB", Double(used) / gb, Double(total) / gb)
    }

    init?(total: UInt64, pageSize: UInt64, internalPages: UInt32, purgeable: UInt32,
          wired: UInt32, compressed: UInt32) {
        guard total > 0, pageSize > 0 else { return nil }
        // Count anonymous, non-purgeable app memory, wired memory and the
        // physical pages backing the compressor. File cache is reclaimable.
        let app = UInt64(internalPages - min(purgeable, internalPages))
        used = min(total, (app + UInt64(wired) + UInt64(compressed)) * pageSize)
        self.total = total
    }

    static func read() -> Self? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return Self(total: ProcessInfo.processInfo.physicalMemory, pageSize: UInt64(vm_page_size),
                    internalPages: info.internal_page_count, purgeable: info.purgeable_count,
                    wired: info.wire_count, compressed: info.compressor_page_count)
    }
}

/// An open panel owns one sampler. Discard its baseline and sensor handle
/// when closing, including when the computer goes to sleep.
private actor VitalsSampler {
    private var previous: CPUTicks?
    private lazy var temperature = TemperatureReader()

    func sample() -> SystemVitals {
        let ticks = CPUTicks.read()
        let load = previous.flatMap { baseline in ticks?.load(since: baseline) }
        previous = ticks
        return SystemVitals(cpu: load, memory: .read(), temperature: temperature.read(),
                            thermal: ProcessInfo.processInfo.thermalState)
    }
}

@MainActor
final class VitalsMonitor {
    private var task: Task<Void, Never>?
    var onUpdate: ((SystemVitals) -> Void)?

    func start() {
        guard task == nil else { return }
        task = Task(priority: .utility) { [weak self] in
            let sampler = VitalsSampler()
            var first = true
            while !Task.isCancelled {
                let result = await sampler.sample()
                guard !Task.isCancelled, self != nil else { return }
                self?.onUpdate?(result)
                // Get a useful CPU delta quickly instead of displaying the
                // lifetime average while the first one-second window elapses.
                try? await Task.sleep(for: first ? .milliseconds(300) : .seconds(1))
                first = false
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    deinit { task?.cancel() }
}
