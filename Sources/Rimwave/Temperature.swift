import Foundation
import IOKit

struct TemperatureReading: Equatable, Sendable {
    let label: String
    let celsius: Double

    /// Average only CPU sensors that reported a plausible value this time.
    /// A sleeping or unavailable sensor can return a zero or a sentinel.
    static func cpuAverage(_ samples: some Sequence<Float>) -> Self? {
        var sum = 0.0, count = 0
        for sample in samples where sample > 0 && sample < 125 {
            sum += Double(sample)
            count += 1
        }
        guard count > 0 else { return nil }
        return Self(label: "CPU", celsius: sum / Double(count))
    }
}

/// Used serially by the Vitals sampler. AppleSMC is a private interface.
/// Only query metadata and read known CPU sensors. If the hardware, data
/// format or access policy changes, leave the temperature unavailable.
final class TemperatureReader {
    private var connection: io_connect_t = 0
    private lazy var keys: [UInt32] = discover()

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    func read() -> TemperatureReading? {
        TemperatureReading.cpuAverage(keys.lazy.compactMap { key in
            self.request(.read, key).map(Float.init(bitPattern:))
        })
    }

    private func discover() -> [UInt32] {
        var name = [CChar](repeating: 0, count: 128)
        var size = name.count
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return [] }
        let sensors = Self.cpuSensors(for: String(cString: name))
        guard !sensors.isEmpty else { return [] }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return [] }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return [] }
        return sensors.compactMap { sensor in
            let key = sensor.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return request(.metadata, key) == 0x666C7420 ? key : nil  // "flt "
        }
    }

    // Choose representative probes rather than averaging every temperature
    // on the chip. Sensor names vary by generation, even within a family.
    // See https://github.com/dkorunic/iSMC/blob/master/smc/sensors.go
    static func cpuSensors(for chip: String) -> [String] {
        switch chip.split(separator: " ").prefix(2).joined(separator: " ") {
        case "Apple M1":
            return ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T", "Tp0X", "Tp0b"]
        case "Apple M2":
            return ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j", "Tp1h", "Tp1t", "Tp1p", "Tp1l"]
        case "Apple M3":
            return ["Tp05", "Tp0D", "Tp0L", "Tp0b", "Tp0h", "Tp0n", "Te05", "Te0H", "Te0L", "Te0P", "Te0S"]
        case "Apple M4":
            return ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e", "Te05", "Te0S", "Te09", "Te0H"]
        case "Apple M5":
            // The base M5 Air reports four Super and four efficiency probes.
            return ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Te04", "Te08", "Te0C", "Te0R"]
        default:
            return []
        }
    }

    private enum Query: UInt8 { case read = 5, metadata = 9 }

    private func request(_ query: Query, _ key: UInt32) -> UInt32? {
        // AppleSMC's selector 2 takes and returns an 80-byte message. Use
        // explicit offsets to avoid relying on Swift's struct layout.
        let bytes = 80
        return withUnsafeTemporaryAllocation(byteCount: 2 * bytes, alignment: 4) { buffer in
            guard let input = buffer.baseAddress else { return nil }
            let reply = input.advanced(by: bytes)
            buffer.initializeMemory(as: UInt8.self, repeating: 0)
            input.storeBytes(of: key, as: UInt32.self)
            if query == .read { input.storeBytes(of: UInt32(4), toByteOffset: 28, as: UInt32.self) }
            input.storeBytes(of: query.rawValue, toByteOffset: 42, as: UInt8.self)
            var length = bytes
            guard IOConnectCallStructMethod(connection, 2, input, bytes, reply, &length) == KERN_SUCCESS,
                  length == bytes, reply.load(fromByteOffset: 40, as: UInt8.self) == 0 else { return nil }
            if query == .metadata {
                guard reply.load(fromByteOffset: 28, as: UInt32.self) == 4 else { return nil }
                return reply.load(fromByteOffset: 32, as: UInt32.self) // type
            }
            return reply.load(fromByteOffset: 48, as: UInt32.self) // float bits
        }
    }
}
