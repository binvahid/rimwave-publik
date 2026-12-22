import Foundation
import IOKit.ps
import Testing
@testable import Rimwave

struct GalaxyBudsTests {
    private let pair = EarbudsState(name: "Sam’s Buds2 Pro #3", symbol: EarbudsState.buds2Pro,
                                    charge: "96%", address: "aa-bb-cc-dd-ee-ff")
    private let status = GalaxyBudsStatus(left: 69, right: 52, caseLevel: 37, leftCharging: false,
                                         rightCharging: true, caseCharging: true,
                                         leftInEar: true, rightInEar: false, rightDocked: true)

    @Test func liveOutputFallbackRequiresAnExactBluetoothAddress() {
        let address = "aa:bb:cc:dd:ee:ff"
        #expect(EarbudsAudio.matchesOutput(uid: "AA-BB-CC-DD-EE-FF:output", address: address))
        #expect(EarbudsAudio.matchesOutput(uid: "aa:bb:cc:dd:ee:ff", address: address))
        for uid in ["AA-BB-CC-DD-EE-FF:input", "AA-BB-CC-DD-EE-FA:output",
                    "other-AA-BB-CC-DD-EE-FF:output", "aa:bb:cc:dd:ee:ff:11:output", ""] {
            #expect(!EarbudsAudio.matchesOutput(uid: uid, address: address))
        }
        #expect(!EarbudsAudio.matchesOutput(uid: "abcd:output", address: "abcd"))
        #expect(!EarbudsAudio.matchesOutput(uid: "AA-BB-CC-DD-EE-GG:output", address: "AA-BB-CC-DD-EE-GG"))
    }

    @Test func modelMatchingDoesNotClaimOtherGalaxyModels() {
        for name in [pair.name, "Galaxy Buds 2 Pro", "Galaxy Buds2 Pro (AB12)", "SM-R510"] {
            #expect(EarbudsState.symbol(name: name, model: "", vendor: nil, product: nil) == pair.symbol)
        }
        #expect(EarbudsState.symbol(name: "My buds", model: "SM-R510", vendor: nil, product: nil) == pair.symbol)
        for name in ["Samsung Galaxy Buds Pro", "Galaxy Buds2", "Buds3 Pro", "Buds FE", "Headset"] {
            #expect(EarbudsState.symbol(name: name, model: "", vendor: nil, product: nil) == nil)
        }
    }

    @Test func systemFallbackRequiresAMatchingAccessory() {
        var info: [String: Any] = [kIOPSNameKey: "Sam's Buds2 Pro #3", kIOPSCurrentCapacityKey: 96,
                                   kIOPSMaxCapacityKey: 100]
        let uid = "AA:BB:CC:DD:EE:FF:output"
        #expect(AccessoryBattery.level(info, name: pair.name, uid: uid) == 96)
        #expect(AccessoryBattery.level(info, name: "Keyboard", uid: uid) == nil)
        info["Bluetooth Address"] = "aa-bb-cc-dd-ee-ff"
        #expect(AccessoryBattery.level(info, name: "Headset", uid: uid) == 96)
        #expect(AccessoryBattery.level(info, name: pair.name, uid: "00:11:22:33:44:55") == nil)
        for unavailable in [0, 101, 255] {
            info[kIOPSCurrentCapacityKey] = unavailable
            #expect(AccessoryBattery.level(info, name: pair.name, uid: uid) == nil)
        }
        info[kIOPSCurrentCapacityKey] = 94
        info[kIOPSIsPresentKey] = false
        #expect(AccessoryBattery.level(info, name: pair.name, uid: uid) == nil)
    }

    @Test func newStatusUpdatesAlertInPlaceAndNeverSurvivesDisconnection() {
        var motion = Motion()
        let notch = NotchGeometry(centerX: 0, topY: 0, width: 180, height: 32, hasNotch: true)
        motion.hud.show(.init(pair, connected: true), now: 0)
        motion.advance(Interaction(), dt: 0.01, reduceMotion: true, now: 0.01)
        let body = Layout(notch, motion: motion).body
        #expect(motion.hud.percentage == "96%")
        var active = pair
        active.status = status
        let updated = motion.hud.refreshEarbuds(active)
        #expect(updated)
        #expect(motion.hud.percentage == "L 69%  R 52% ⚡︎  Case 37% ⚡︎  Left in ear")
        #expect(motion.hud.icon.settled(at: 1))
        #expect(Layout(notch, motion: motion).body == body)
        var other = active
        other.address = "11-22-33-44-55-66"
        let wrongPair = motion.hud.refreshEarbuds(other)
        #expect(!wrongPair)
        let lostStatus = motion.hud.refreshEarbuds(pair)
        #expect(lostStatus && motion.hud.percentage == "96%")
        motion.hud.show(.init(active, connected: false), now: 0.5)
        let afterDisconnect = motion.hud.refreshEarbuds(active)
        #expect(!afterDisconnect && motion.hud.notice?.connectedEarbuds == nil)
        #expect(motion.hud.percentage == "Disconnected")
    }

    @Test func wearAndCaseChangesStaySilentButRemainVisibleInTheDetails() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.status = GalaxyBudsStatus(left: 84, right: 84, leftInEar: true, rightInEar: true)
        #expect(alerts.lowBattery(device, id: "a") == nil)
        #expect(device.detail.contains("In both ears"))
        for visible in [true, false, true, false, true] {
            device.status?.caseLevel = visible ? 10 : nil
            device.status?.leftInEar = !visible
            #expect(alerts.lowBattery(device, id: "a") == nil)
            #expect(device.detail.contains("Case 10%") == visible)
        }
        #expect(status.readings.map(\.charging) == [false, true, true])
        #expect(GalaxyBudsStatus(rightInEar: true).wearText == "Right in ear")
        #expect(GalaxyBudsStatus(leftInEar: false).wearText == nil)
    }

    @Test func chargingAndLossOfSamsungTelemetryDoNotCauseWarnings() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.levels = EarbudsLevels(single: 60)
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status = status
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status?.right = 19
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status?.rightCharging = false
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status?.rightDocked = false
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .right, percent: 19))
        device.status?.right = 80
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status = nil
        device.levels = EarbudsLevels(single: 10)
        #expect(alerts.lowBattery(device, id: "a", now: 10) == nil)
        device.levels = EarbudsLevels(single: 9)
        #expect(alerts.lowBattery(device, id: "a", now: 13) == .init(side: .combined, percent: 9))
        device.status = GalaxyBudsStatus(left: 18, right: 78)
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .left, percent: 18))
        device.status?.leftInEar = true
        #expect(alerts.lowBattery(device, id: "a") == nil)
    }

    @Test func chargingBudDoesNotSuppressAWarningForTheOtherEar() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.status = GalaxyBudsStatus(left: 31, right: 8, rightCharging: true)
        #expect(alerts.lowBattery(device, id: "a") == nil)
        device.status?.left = 19
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .left, percent: 19))
        device.status?.rightCharging = false
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .right, percent: 8))
        #expect(alerts.lowBattery(device, id: "a") == nil)
    }

    @Test func freshLowReportWinsOverAnUnconfirmedSystemReading() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.levels = EarbudsLevels(single: 1)
        #expect(alerts.lowBattery(device, id: "a", now: 0) == nil)
        #expect(alerts.nextConfirmation == 3)
        device.status = GalaxyBudsStatus(right: 30, caseLevel: 76, rightInEar: true)
        #expect(alerts.lowBattery(device, id: "a", now: 1) == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 2) == nil)
        device.status?.left = 4
        #expect(alerts.lowBattery(device, id: "a", now: 5) == .init(side: .left, percent: 4))
        device.status?.left = nil
        #expect(alerts.lowBattery(device, id: "a", now: 6) == nil)
        #expect(alerts.nextConfirmation == nil)
    }

    @Test func fallingMacOSLevelStillWarnsWhenSamsungStopsUpdating() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.status = GalaxyBudsStatus(left: 33, right: 27)
        func read(_ level: Int, at now: TimeInterval) -> EarbudBatteryWarning? {
            device.levels = EarbudsLevels(single: level)
            return alerts.lowBattery(device, id: "a", now: now, reportAt: 0)
        }
        #expect(read(27, at: 0) == nil)
        #expect(read(20, at: 30) == nil)
        #expect(alerts.nextConfirmation == 33)
        #expect(read(19, at: 33) == .init(side: .combined, percent: 19))
        #expect(read(18, at: 40) == nil)
        #expect(read(5, at: 50) == nil)
        #expect(read(5, at: 53) == .init(side: .combined, percent: 5))
        device.status = GalaxyBudsStatus(left: 28, leftInEar: true)
        #expect(read(1, at: 60) == nil)
        #expect(alerts.nextConfirmation == nil)
    }

    @Test func aSingleReportingBudDoesNotSuppressCriticalSystemLevelOrGetMislabelled() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.levels = EarbudsLevels(single: 1)
        device.status = GalaxyBudsStatus(left: 28, leftInEar: true)
        #expect(alerts.lowBattery(device, id: "a", now: 1) == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 7, systemSample: false) == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 7) == .init(side: .combined, percent: 1))
        #expect(alerts.lowBattery(device, id: "a", now: 60) == nil)
        #expect(alerts.nextConfirmation == nil)
    }

    @Test func newCompleteSamsungReportOrDockedLowReadingCancelsGenericWarning() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.status = GalaxyBudsStatus(left: 33, right: 27)
        device.levels = EarbudsLevels(single: 27)
        #expect(alerts.lowBattery(device, id: "a", now: 0) == nil)
        device.levels = EarbudsLevels(single: 19)
        #expect(alerts.lowBattery(device, id: "a", now: 30, reportAt: 0) == nil)
        #expect(alerts.nextConfirmation == 33)
        #expect(alerts.lowBattery(device, id: "a", now: 33, reportAt: 32) == nil)
        #expect(alerts.nextConfirmation == nil)
        device.status = GalaxyBudsStatus(left: 32, right: 5, rightCharging: true, rightDocked: true)
        device.levels = EarbudsLevels(single: 5)
        #expect(alerts.lowBattery(device, id: "a", now: 90) == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 95) == nil)
        #expect(alerts.nextConfirmation == nil)
        device.status?.rightCharging = false
        device.status?.rightDocked = false
        #expect(alerts.lowBattery(device, id: "a", now: 96) == .init(side: .right, percent: 5))
    }

    @Test func fallbackWarnsOnceIfPerBudReadingsNeverArrive() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.levels = EarbudsLevels(single: 5)
        #expect(alerts.lowBattery(device, id: "a", now: 7) == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 9) == nil)
        #expect(alerts.nextConfirmation == 10)
        #expect(alerts.lowBattery(device, id: "a", now: 10) == .init(side: .combined, percent: 5))
        #expect(alerts.nextConfirmation == nil)
        #expect(alerts.lowBattery(device, id: "a", now: 11) == nil)
    }

    @MainActor
    private final class TestLink: BudsTransport {
        var started = false
        var stopped = false
        let data: (Data) -> Void
        let closed: () -> Void
        init(_ data: @escaping (Data) -> Void, _ closed: @escaping () -> Void) {
            self.data = data
            self.closed = closed
        }
        func start() { started = true }
        func stop() { stopped = true }
    }

    @Test @MainActor func sessionFollowsOnlyTheActivePairAndRejectsLateData() throws {
        var links: [TestLink] = []
        var updates: [GalaxyBudsStatus?] = []
        let session = GalaxyBudsSession { _, data, closed in
            let link = TestLink(data, closed)
            links.append(link)
            return link
        }
        session.onUpdate = { _, status in updates.append(status) }
        let packet = Data([0xfd, 11, 0, 0x60, 1, 69, 52, 1, 0, 0x13, 37, 5, 0x44, 0x2b, 0xdd])
        session.follow(nil)
        #expect(links.isEmpty)
        session.follow("one")
        session.follow("one")
        let first = try #require(links.first)
        #expect(links.count == 1 && first.started)
        first.data(packet)
        first.data(packet)
        #expect(updates == [status])
        first.closed()
        #expect(session.status == nil && updates == [status, nil])
        session.retryIfNeeded()
        #expect(links.count == 2)
        links[1].data(packet.prefix(6))
        session.follow("two")
        #expect(links[1].stopped && links.count == 3)
        links[2].data(packet.dropFirst(6))
        first.data(packet)
        first.closed()
        #expect(session.status == nil && session.address == "two")
        links[2].data(packet)
        #expect(session.status == status)
        session.follow(nil)
        links[2].data(packet)
        #expect(links[2].stopped && session.status == nil && updates.count == 3)
    }
}
