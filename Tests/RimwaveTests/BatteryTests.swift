import IOKit.ps
import Testing
@testable import Rimwave

struct BatteryTests {
    private func state(_ percent: Int, ac: Bool = false, charging: Bool = false,
                       lowPower: Bool = false) -> BatteryState {
        BatteryState(percent: percent, pluggedIn: ac, charging: charging, lowPowerMode: lowPower)
    }

    @Test func decodesAnInternalBatteryAndHandlesChargingOnHold() {
        var source: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: 4000, kIOPSMaxCapacityKey: 5000,
            kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: false
        ]
        #expect(BatteryState.decode(source, lowPowerMode: true) == state(80, ac: true, lowPower: true))
        source[kIOPSIsChargingKey] = true
        #expect(BatteryState.decode(source, lowPowerMode: false) == state(80, ac: true, charging: true))
        source[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
        #expect(BatteryState.decode(source, lowPowerMode: false) == state(80))
    }

    @Test func ignoresUPSAndUnavailableReadings() {
        var source: [String: Any] = [
            kIOPSTypeKey: kIOPSUPSType, kIOPSPowerSourceStateKey: kIOPSACPowerValue,
            kIOPSCurrentCapacityKey: 60, kIOPSMaxCapacityKey: 100
        ]
        #expect(BatteryState.decode(source, lowPowerMode: false) == nil)
        source[kIOPSTypeKey] = kIOPSInternalBatteryType
        source[kIOPSIsPresentKey] = false
        #expect(BatteryState.decode(source, lowPowerMode: false) == nil)
        source[kIOPSIsPresentKey] = true
        source[kIOPSMaxCapacityKey] = 0
        #expect(BatteryState.decode(source, lowPowerMode: false) == nil)
    }

    @Test func startupAndOrdinaryUpdatesAreSilent() {
        #expect(BatteryAlert.transition(from: nil, to: state(7)) == nil)
        #expect(BatteryAlert.transition(from: state(30), to: nil) == nil)
        #expect(BatteryAlert.transition(from: state(63), to: state(62)) == nil)
        #expect(BatteryAlert.transition(from: state(60, ac: true), to: state(60, ac: true, charging: true)) == nil)
    }

    @Test func plugEventsTakePriorityOverAutomaticModeChanges() {
        let charging = state(57, ac: true, charging: true)
        let unplugged = state(57, lowPower: true)
        #expect(BatteryAlert.transition(from: unplugged, to: charging)?.title == "Charging")
        #expect(BatteryAlert.transition(from: charging, to: unplugged)?.title == "Unplugged")
        #expect(BatteryAlert.transition(from: state(80), to: state(80, ac: true))?.title == "Plugged In")
        let full = state(100, ac: true)
        #expect(BatteryAlert.transition(from: charging, to: full)?.title == "Charged")
        #expect(BatteryAlert.transition(from: full, to: full) == nil)
    }

    @Test(arguments: [10, 20]) func warnsOnDownwardCrossingOnly(_ threshold: Int) {
        let higher = state(threshold + 1)
        let lower = state(threshold - 1)
        #expect(BatteryAlert.transition(from: higher, to: state(threshold))?.title == "Low Battery")
        #expect(BatteryAlert.transition(from: higher, to: lower)?.state == lower)
        #expect(BatteryAlert.transition(from: state(threshold), to: lower) == nil)
        #expect(BatteryAlert.transition(from: lower, to: higher) == nil)
        #expect(BatteryAlert.transition(from: state(threshold + 1, ac: true),
                                        to: state(threshold, ac: true)) == nil)
    }

    @Test func lowPowerModeChangesAtAConstantChargeLevel() {
        let normal = state(50), low = state(50, lowPower: true)
        #expect(BatteryAlert.transition(from: normal, to: low)?.title == "Low Power")
        #expect(BatteryAlert.transition(from: low, to: normal)?.title == "Normal Power")
    }
}
