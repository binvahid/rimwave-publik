import Foundation
import Testing
@testable import Rimwave

struct GalaxyBudsStatusTests {
    // Synthetic SM-R510 messages. Checksums computed independently with
    // binascii.crc_hqx on the message ID and payload, initial value zero.
    private let basic = Data([0xfd, 11, 0, 0x60, 1, 69, 52, 1, 0, 0x13, 37, 0x05, 0x44, 0x2b, 0xdd])
    private let basicStatus = GalaxyBudsStatus(
        left: 69, right: 52, caseLevel: 37, leftCharging: false, rightCharging: true,
        caseCharging: true, leftInEar: true, rightInEar: false, rightDocked: true
    )

    @Test func acceptsEverySplitAndBytewiseDelivery() {
        for i in 0..<basic.count {
            var decoder = GalaxyBudsDecoder()
            #expect(decoder.append(basic.prefix(i)).isEmpty)
            #expect(decoder.append(basic.dropFirst(i)) == [basicStatus])
        }
        var decoder = GalaxyBudsDecoder()
        let decoded = basic.flatMap { decoder.append(Data([$0])) }
        #expect(decoded == [basicStatus])
    }

    @Test func extendedUsesBuds2ProChargingByteAndRevision() {
        var revision13 = Data([0xfd, 49, 0, 0x61, 13, 4, 88, 56, 1, 1, 0x32, 75])
        revision13.append(Data(repeating: 0, count: 35))
        revision13.append(contentsOf: [0x10, 1, 1, 0x84, 0x9e, 0xdd])
        var revision10 = Data([0xfd, 46, 0, 0x61, 10, 4, 88, 56, 1, 1, 0x32, 75])
        revision10.append(Data(repeating: 0, count: 35))
        revision10.append(contentsOf: [0xed, 0x31, 0xdd])

        var decoder = GalaxyBudsDecoder()
        let updated = GalaxyBudsStatus(
            left: 88, right: 56, caseLevel: 75, leftCharging: true, rightCharging: false,
            caseCharging: false, leftInEar: false, rightInEar: false, leftDocked: true
        )
        let older = GalaxyBudsStatus(left: 88, right: 56, caseLevel: 75, leftInEar: false, rightInEar: false, leftDocked: true)
        #expect(decoder.append(revision13 + revision10 + basic) == [updated, older, basicStatus])
    }

    @Test func eachUpdateClearsUnavailableReadings() {
        let noCase = Data([0xfd, 11, 0, 0x60, 1, 69, 52, 1, 0, 0x12, 101, 0, 0x1d, 0x41, 0xdd])
        let rightOnly = Data([0xfd, 11, 0, 0x60, 1, 0, 52, 0, 0, 0x01, 255, 0, 0x14, 0xa2, 0xdd])
        let leftOnly = Data([0xfd, 11, 0, 0x60, 1, 42, 72, 1, 1, 0x30, 81, 0x10, 0xe3, 0x73, 0xdd])
        let noFlags = Data([0xfd, 10, 0, 0x60, 0, 65, 67, 1, 1, 0x11, 0, 0x74, 0x2c, 0xdd])
        var decoder = GalaxyBudsDecoder()
        let result = decoder.append(basic + noCase + rightOnly + leftOnly + noFlags)
        #expect(result == [
            basicStatus,
            GalaxyBudsStatus(left: 69, right: 52, leftCharging: false, rightCharging: false,
                             leftInEar: true, rightInEar: false),
            GalaxyBudsStatus(right: 52, rightCharging: false, rightInEar: true),
            GalaxyBudsStatus(left: 42, caseLevel: 81, leftCharging: true, caseCharging: false, leftInEar: false, leftDocked: true),
            GalaxyBudsStatus(left: 65, right: 67, leftInEar: true, rightInEar: true)
        ])
    }

    @Test func ignoresNonStatusFragmentsAndInvalidFramesThenResynchronizes() {
        var badCRC = basic
        badCRC[5] = 100
        var badTrailer = basic
        badTrailer[14] = 0
        var fragment = basic
        fragment[2] = 0x20
        let other = Data([0xfd, 11, 0, 0x62, 1, 69, 52, 1, 0, 0x13, 37, 5, 0x23, 0xed, 0xdd])
        let short = Data([0xfd, 5, 0, 0x60, 1, 42, 0x72, 0x2d, 0xdd])
        var decoder = GalaxyBudsDecoder()
        #expect(decoder.append(badCRC + badTrailer + fragment + other + short).isEmpty)
        #expect(decoder.append(Data([0, 1, 0xfd, 0, 0, 0xfd, 255, 3, 0x60])).isEmpty)
        #expect(decoder.append(basic + basic) == [basicStatus, basicStatus])
    }
}
