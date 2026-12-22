import Foundation
import IOKit.ps

struct BatteryState: Equatable, Sendable {
    let percent: Int
    let pluggedIn: Bool
    let charging: Bool
    let lowPowerMode: Bool

    static func read() -> Self? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            if let state = decode(info, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled) {
                return state
            }
        }
        return nil
    }

    static func decode(_ info: [String: Any], lowPowerMode: Bool) -> Self? {
        guard info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              info[kIOPSIsPresentKey] as? Bool != false,
              let level = info[kIOPSCurrentCapacityKey] as? Int, level >= 0,
              let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0,
              let power = info[kIOPSPowerSourceStateKey] as? String,
              power == kIOPSACPowerValue || power == kIOPSBatteryPowerValue else { return nil }
        let percent = min(100, 100 * Double(level) / Double(maximum))
        let pluggedIn = power == kIOPSACPowerValue
        return Self(percent: Int(percent.rounded()), pluggedIn: pluggedIn,
                    charging: pluggedIn && info[kIOPSIsChargingKey] as? Bool == true,
                    lowPowerMode: lowPowerMode)
    }
}

struct BatteryAlert: Equatable, Sendable {
    let title: String
    let symbol: String
    let state: BatteryState

    static func transition(from previous: BatteryState?, to state: BatteryState?) -> Self? {
        guard let previous, let state else { return nil }
        if state.pluggedIn != previous.pluggedIn {
            if !state.pluggedIn { return Self(title: "Unplugged", symbol: "powerplug", state: state) }
            return state.charging
                ? Self(title: "Charging", symbol: "bolt.fill", state: state)
                : Self(title: "Plugged In", symbol: "powerplug.fill", state: state)
        }
        if state.pluggedIn, state.percent == 100, previous.percent < 100 {
            return Self(title: "Charged", symbol: "battery.100percent", state: state)
        }
        if !state.pluggedIn,
           (previous.percent > 20 && state.percent <= 20) || (previous.percent > 10 && state.percent <= 10) {
            return Self(title: "Low Battery", symbol: "battery.25percent", state: state)
        }
        if state.lowPowerMode != previous.lowPowerMode {
            return state.lowPowerMode
                ? Self(title: "Low Power", symbol: "leaf.fill", state: state)
                : Self(title: "Normal Power", symbol: "leaf", state: state)
        }
        return nil
    }
}

@MainActor
final class BatteryMonitor {
    var onChange: ((BatteryState?) -> Void)?
    var onAlert: ((BatteryAlert) -> Void)?
    private(set) var current: BatteryState?
    private var source: CFRunLoopSource?
    private var modeObserver: NSObjectProtocol?
    private var pending: DispatchWorkItem?

    func start() {
        guard modeObserver == nil else { return }
        modeObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleUpdate() }
        }
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.scheduleUpdate() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        current = BatteryState.read()
        onChange?(current)
    }

    func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
        if let modeObserver { NotificationCenter.default.removeObserver(modeObserver) }
        modeObserver = nil
        pending?.cancel()
        pending = nil
        current = nil
    }

    deinit {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let modeObserver { NotificationCenter.default.removeObserver(modeObserver) }
    }

    // Connecting power can change the charging flag and Low Power Mode together.
    // Collect that burst into one reading and one alert.
    private func scheduleUpdate() {
        guard modeObserver != nil, pending == nil else { return }
        let update = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            let next = BatteryState.read()
            guard next != self.current else { return }
            let alert = BatteryAlert.transition(from: self.current, to: next)
            self.current = next
            self.onChange?(next)
            if let alert { self.onAlert?(alert) }
        }
        pending = update
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: update)
    }
}
