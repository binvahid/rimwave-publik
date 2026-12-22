import Foundation

enum WaveformMode: String, CaseIterable, Sendable {
    case animated, balanced, live

    static let initial: WaveformMode = .animated

    var title: String { rawValue.capitalized }
    var usesAudio: Bool { self != .animated }
}

/// Keep the keys used by the menu in previous releases, including airPodsAlerts.
enum RimwaveToggle: String, CaseIterable {
    case hover, activity, haptics, waveform, animateTimeline, vitalsFirst
    case soundHUD, displayHUD, hudPercentage, replaceSystemHUDs
    case batteryAlerts, airPodsAlerts, earbudLowBattery

    var initial: Bool { self != .vitalsFirst && self != .hudPercentage }
}

enum RimwaveSlider: String, CaseIterable {
    case expandedWidth, cornerRadius, animationSpeed, hoverDelay

    var bounds: ClosedRange<Double> {
        switch self {
        case .expandedWidth: return NotchOptions.expandedWidth
        case .cornerRadius: return NotchOptions.cornerRadius
        case .animationSpeed: return NotchOptions.animationSpeed
        case .hoverDelay: return NotchOptions.hoverDelay
        }
    }

    var initial: Double {
        switch self {
        case .expandedWidth: return 340
        case .cornerRadius: return 36
        case .animationSpeed: return 1
        case .hoverDelay: return 0.18
        }
    }

    func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return initial }
        let scale: Double
        switch self {
        case .expandedWidth, .cornerRadius: scale = 1
        case .animationSpeed: scale = 20
        case .hoverDelay: scale = 100
        }
        return min(max((value * scale).rounded() / scale, bounds.lowerBound), bounds.upperBound)
    }

    func formatted(_ value: Double) -> String {
        switch self {
        case .expandedWidth, .cornerRadius: return "\(Int(value)) pt"
        case .animationSpeed: return String(format: "%.2f×", value)
        case .hoverDelay: return "\(Int((value * 1000).rounded())) ms"
        }
    }
}

/// Both UI surfaces write through this store. A change updates the app once,
/// without listening to unrelated writes to the standard defaults domain.
@MainActor
final class RimwaveSettings {
    private let defaults: UserDefaults
    private static let waveformModeKey = "waveformMode"
    var onChange: ((Change) -> Void)?
    enum Change: Equatable { case toggle(RimwaveToggle), slider(RimwaveSlider), waveformMode, reset }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var values = [String: Any]()
        for key in RimwaveToggle.allCases { values[key.rawValue] = key.initial }
        for key in RimwaveSlider.allCases { values[key.rawValue] = key.initial }
        defaults.register(defaults: values)
    }

    // The existing on/off preference is independent, so upgrading and
    // switching the waveform off both preserve the user's choice.
    var waveformMode: WaveformMode {
        get {
            defaults.string(forKey: Self.waveformModeKey).flatMap(WaveformMode.init(rawValue:)) ?? .initial
        }
        set {
            guard newValue != waveformMode else { return }
            defaults.set(newValue.rawValue, forKey: Self.waveformModeKey)
            onChange?(.waveformMode)
        }
    }

    subscript(_ key: RimwaveToggle) -> Bool {
        get { defaults.bool(forKey: key.rawValue) }
        set {
            guard newValue != self[key] else { return }
            defaults.set(newValue, forKey: key.rawValue)
            onChange?(.toggle(key))
        }
    }

    subscript(_ key: RimwaveSlider) -> Double {
        get {
            guard let value = defaults.object(forKey: key.rawValue) as? NSNumber else { return key.initial }
            return key.normalized(value.doubleValue)
        }
        set {
            let value = key.normalized(newValue)
            guard value != self[key] else { return }
            defaults.set(value, forKey: key.rawValue)
            onChange?(.slider(key))
        }
    }

    func enabled(_ key: RimwaveToggle) -> Bool {
        switch key {
        case .hudPercentage, .replaceSystemHUDs: return self[.soundHUD] || self[.displayHUD]
        case .earbudLowBattery: return self[.airPodsAlerts]
        default: return true
        }
    }

    func restoreDefaults() {
        defaults.removeObject(forKey: Self.waveformModeKey)
        for key in RimwaveToggle.allCases { defaults.removeObject(forKey: key.rawValue) }
        for key in RimwaveSlider.allCases { defaults.removeObject(forKey: key.rawValue) }
        onChange?(.reset)
    }
}

enum SettingsAction {
    case player, vitals, battery, earbuds, refresh, authorizeBluetooth
    case bluetoothSettings, deviceSettings, audioSettings, reveal
}

struct SettingsStatus: Equatable {
    var paused = false
    var videoActive = false
    var reduceMotion = false
    var bluetooth = false
    var hud = HUDKeys.Status.off
    var audio = WaveformCapture.Status.off
    var receivingAudio = false
    var battery: String?
    var earbuds: EarbudsState?
    var playback = "Nothing playing"
}
