import Testing
@testable import Rimwave

struct AirPodsTests {
    private let pair = EarbudsState(name: "Sam’s Pro", symbol: "airpodspro", charge: nil)
    private let headphones = EarbudsState(name: "Studio", symbol: "airpodsmax", charge: "97%")

    @Test func identifiesModelsWithOrWithoutBluetoothAccess() {
        #expect(EarbudsState.symbol(name: "AirPods Pro 2", model: "", vendor: nil, product: nil) == "airpodspro")
        #expect(EarbudsState.symbol(name: "Studio", model: "AirPods Max", vendor: nil, product: nil) == "airpodsmax")
        #expect(EarbudsState.symbol(name: "AirPods 4", model: "", vendor: nil, product: nil) == "airpods")
        #expect(EarbudsState.symbol(name: "Sam’s Pro", model: "", vendor: 76, product: 0x2027) == "airpodspro")
        #expect(EarbudsState.symbol(name: "Speaker", model: "", vendor: 9, product: 0x2027) == nil)
    }

    @Test func missingBatteryFieldsDoNotInventPercentages() {
        #expect(EarbudsLevels(left: 0, right: 255, single: -1).text == nil)
        #expect(EarbudsLevels(left: 88, right: 82, single: 87, combined: 85).text == "L 88%  R 82%")
        #expect(EarbudsLevels(right: 92, single: 0, combined: 0).text == "R 92%")
        #expect(EarbudsLevels(left: 0, right: 0, single: 100, combined: 0).text == "100%")
        #expect(EarbudsLevels(combined: 20).text == "20%")
    }

    @Test func confirmDisappearanceBeforeAnnouncingAndResettingCharge() {
        var alerts = EarbudsAlerts()
        let none = EarbudsSnapshot()
        var device = headphones
        let live = EarbudsSnapshot(devices: ["a": device], preferred: "a")
        #expect(alerts.connection(live, now: 0) == nil)
        device.levels = EarbudsLevels(single: 22)
        #expect(alerts.lowBattery(device, id: "a") == nil)
        #expect(alerts.connection(none, now: 1) == nil)
        #expect(alerts.nextConfirmation == 2.5)
        #expect(alerts.connection(none, now: 1.5) == nil)
        #expect(alerts.nextConfirmation == 2.5)
        #expect(alerts.connection(live, now: 2) == nil)
        #expect(alerts.nextConfirmation == nil)
        device.levels = EarbudsLevels(single: 18)
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .combined, percent: 18))
        #expect(alerts.connection(none, now: 3) == nil)
        #expect(alerts.connection(none, now: 4.5)?.1 == false)
        #expect(alerts.nextConfirmation == nil)
        #expect(alerts.connection(none, now: 5) == nil)
        #expect(alerts.connection(live, now: 6)?.1 == true)
        #expect(alerts.connection(live, now: 7) == nil)
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .combined, percent: 18))
        #expect(alerts.lowBattery(device, id: "a") == nil)
    }

    @Test func warningsAndRecoveryAreIndependentForEachBud() {
        var alerts = EarbudsAlerts()
        func warning(_ left: Int?, _ right: Int?) -> EarbudBatteryWarning? {
            var device = pair
            device.levels = EarbudsLevels(left: left, right: right)
            return alerts.lowBattery(device, id: "a")
        }
        #expect(warning(22, 32) == nil)
        #expect(warning(20, 30) == .init(side: .left, percent: 20))
        #expect(warning(21, 25) == nil)
        #expect(warning(0, 29) == nil)
        #expect(warning(19, 20) == .init(side: .right, percent: 20))
        #expect(warning(5, 18) == .init(side: .left, percent: 5))
        #expect(warning(4, 16) == nil)
        #expect(warning(2, 5) == .init(side: .right, percent: 5))
        #expect(warning(nil, 1) == nil)
        #expect(warning(26, 18) == nil)
        #expect(warning(18, nil) == .init(side: .left, percent: 18))
        #expect(warning(60, 60) == nil)
        #expect(warning(17, 14) == .init(side: .both, percent: 14))
    }

    @Test func missingValuesAreSilentButFirstValidLowReadingAlerts() {
        var alerts = EarbudsAlerts()
        var device = pair
        for value in [0, 255, -1, 101] {
            device.levels = EarbudsLevels(combined: value)
            #expect(alerts.lowBattery(device, id: "a") == nil)
        }
        device.levels = EarbudsLevels(combined: 18)
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .combined, percent: 18))
        for value in [21, 20, 9, 25, 255] {
            device.levels = EarbudsLevels(combined: value)
            #expect(alerts.lowBattery(device, id: "a") == nil)
        }
        device.levels = EarbudsLevels(combined: 19)
        #expect(alerts.lowBattery(device, id: "b") == .init(side: .combined, percent: 19))
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .combined, percent: 19))
        #expect(alerts.lowBattery(device, id: "a") == nil)
    }

    @Test func criticalFirstSampleDoesNotRepeatAfterSleepOrBounce() {
        var alerts = EarbudsAlerts()
        var device = pair
        device.levels = EarbudsLevels(left: 3, right: 30)
        let sample = EarbudsSnapshot(devices: ["a": device], preferred: "a")
        #expect(alerts.connection(sample, now: 0) == nil)
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .left, percent: 3))
        alerts.suspend()
        #expect(alerts.connection(sample, now: 10) == nil)
        for value in [3, 4, 7, 24, 20, 5, 1] {
            device.levels = EarbudsLevels(left: value, right: 30)
            #expect(alerts.lowBattery(device, id: "a") == nil)
        }
        alerts.clearWarnings()
        #expect(alerts.lowBattery(device, id: "a") == .init(side: .left, percent: 1))
    }

    @Test func startupAndChargeChangesAreSilent() {
        let first = EarbudsSnapshot(devices: ["a": pair], preferred: "a")
        #expect(first.connection(since: nil) == nil)
        let refreshed = EarbudsState(name: pair.name, symbol: pair.symbol, charge: "L 82%  R 79%")
        let next = EarbudsSnapshot(devices: ["a": refreshed], preferred: "a")
        #expect(next.connection(since: first) == nil)
        #expect(next.current == refreshed)
    }

    @Test func routeChangesDoNotSimulateDisconnect() throws {
        let none = EarbudsSnapshot()
        let first = EarbudsSnapshot(devices: ["a": pair], preferred: "a")
        let connected = try #require(first.connection(since: none))
        #expect(connected.0 == pair && connected.1)
        let both = EarbudsSnapshot(devices: ["a": pair, "b": headphones], preferred: "a")
        let joined = try #require(both.connection(since: first))
        #expect(joined.0 == headphones && joined.1)
        let switched = EarbudsSnapshot(devices: both.devices, preferred: "b")
        #expect(switched.connection(since: both) == nil)
        #expect(switched.current == headphones)
        let removed = try #require(first.connection(since: switched))
        #expect(removed.0 == headphones && !removed.1)
        let last = try #require(none.connection(since: first))
        #expect(last.0 == pair && !last.1)
        #expect(none.current == nil)
    }
}
