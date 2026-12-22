import Foundation

struct GalaxyBudsStatus: Equatable, Sendable {
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var leftCharging: Bool?
    var rightCharging: Bool?
    var caseCharging: Bool?
    var leftInEar: Bool?
    var rightInEar: Bool?
    var leftDocked = false
    var rightDocked = false
}

/// Samsung's SM-R510 status messages, received over the existing Bluetooth link.
/// Wire format reference: github.com/timschneeb/GalaxyBudsClient (SppMessage,
/// StatusUpdateDecoder, ExtendedStatusUpdateDecoder and Buds2ProDeviceSpec).
struct GalaxyBudsDecoder {
    private var buffer: [UInt8] = []

    /// RFCOMM can split a packet anywhere or deliver several in one callback.
    /// Keep only an unfinished packet across callbacks, bounded by the 10-bit size.
    mutating func append(_ data: Data) -> [GalaxyBudsStatus] {
        buffer.append(contentsOf: data)
        var result: [GalaxyBudsStatus] = []
        var cursor = 0
        var unfinished: Int?
        while let start = buffer[cursor...].firstIndex(of: 0xfd) {
            cursor = start + 1
            guard buffer.count - start >= 3 else {
                unfinished = unfinished ?? start
                break
            }
            let header = Int(buffer[start + 1]) | Int(buffer[start + 2]) << 8
            let size = header & 0x03ff // Message ID, payload and two CRC bytes
            guard size >= 3 else { continue }
            let end = start + 3 + size
            guard end < buffer.count else {
                // A damaged length should not stall later, complete packets.
                unfinished = unfinished ?? start
                continue
            }
            guard buffer[end] == 0xdd else { continue }
            let checksum = UInt16(buffer[end - 2]) | UInt16(buffer[end - 1]) << 8
            guard Self.crc16(buffer[(start + 3)..<(end - 2)]) == checksum else { continue }
            cursor = end + 1
            unfinished = nil
            guard header & 0x2000 == 0 else { continue } // Protocol-level fragment
            let id = buffer[start + 3]
            guard id == 0x60 || id == 0x61 else { continue }
            let payload = Array(buffer[(start + 4)..<(end - 2)])
            if let status = Self.decode(payload, extended: id == 0x61) {
                result.append(status)
            }
        }
        buffer.removeFirst(unfinished ?? buffer.count)
        return result
    }

    // CRC-16/CCITT with zero initial state, stored least significant byte first.
    private static func crc16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = crc & 0x8000 == 0 ? crc << 1 : (crc << 1) ^ 0x1021
            }
        }
        return crc
    }

    // Both messages carry complete battery and placement snapshots. In particular
    // an unavailable case must clear its previous percentage and charging flag.
    private static func decode(_ payload: [UInt8], extended: Bool) -> GalaxyBudsStatus? {
        let first = extended ? 2 : 1 // Extended status inserts an ear type after the revision.
        guard payload.count >= first + 6 else { return nil }
        let revision = payload[0]
        let flagsIndex = extended ? 43 : 7
        let hasFlags = revision >= (extended ? 11 : 1) && payload.count > flagsIndex
        let flags = hasFlags ? payload[flagsIndex] : nil
        let placement = payload[first + 4]
        let leftPlacement = placement >> 4
        let rightPlacement = placement & 0x0f

        func level(_ value: UInt8) -> Int? {
            (1...100).contains(value) ? Int(value) : nil
        }
        func worn(_ position: UInt8) -> Bool? {
            switch position {
            case 1: return true
            case 2, 3, 4: return false // Idle, docked or in closed case
            default: return nil // Disconnected or unknown
            }
        }

        let left = leftPlacement == 0 ? nil : level(payload[first])
        let right = rightPlacement == 0 ? nil : level(payload[first + 1])
        let caseLevel = level(payload[first + 5])
        return GalaxyBudsStatus(
            left: left, right: right, caseLevel: caseLevel,
            leftCharging: left == nil ? nil : flags.map { $0 & 0x10 != 0 },
            rightCharging: right == nil ? nil : flags.map { $0 & 0x04 != 0 },
            caseCharging: caseLevel == nil ? nil : flags.map { $0 & 0x01 != 0 },
            leftInEar: worn(leftPlacement), rightInEar: worn(rightPlacement),
            leftDocked: leftPlacement == 3 || leftPlacement == 4,
            rightDocked: rightPlacement == 3 || rightPlacement == 4
        )
    }
}
