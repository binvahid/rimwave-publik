import Foundation

/// One transient activity. Repeated adjustments retarget the existing fill
/// without restarting the notch animation or scheduling independent hides.
struct HUD {
    struct Notice: Equatable {
        let title: String
        let symbol: String
        let detail: String
        let battery: BatteryState?
        let connectedEarbuds: EarbudsState?
        private(set) var lowBattery: EarbudBatteryWarning?

        init(_ alert: BatteryAlert) {
            title = alert.title
            symbol = alert.symbol
            detail = "\(alert.state.percent)%"
            battery = alert.state
            connectedEarbuds = nil
        }

        init(_ pods: EarbudsState, connected: Bool) {
            title = pods.name
            symbol = pods.symbol
            detail = connected ? pods.detail : "Disconnected"
            battery = nil
            connectedEarbuds = connected ? pods : nil
        }

        init(lowBatteryOf pods: EarbudsState, warning: EarbudBatteryWarning) {
            title = pods.name
            symbol = pods.symbol
            detail = "\(warning.label) · \(warning.reading(pods))"
            battery = nil
            connectedEarbuds = pods
            lowBattery = warning
        }
    }

    private(set) var notice: Notice?
    enum Kind {
        case sound, display
        var label: String { self == .sound ? "Sound" : "Display" }
    }

    private(set) var kind = Kind.sound
    private(set) var muted = false
    private(set) var target: CGFloat = 0
    private(set) var percent = false
    private(set) var presence = Spring(response: 0.27, damping: 0.83)
    private(set) var fill = Spring(response: 0.19, damping: 0.92)
    private(set) var icon = Spring(1, response: 0.19)
    private var expires: TimeInterval?
    var holding: Bool { expires != nil }
    func holding(at now: TimeInterval) -> Bool {
        expires.map { now < $0 } ?? false
    }
    var moving: Bool {
        !presence.settled(at: holding ? 1 : 0) || !fill.settled(at: target) || !icon.settled(at: 1)
    }
    var visible: Bool { holding || !presence.settled(at: 0) }
    var text: String { notice?.title ?? (muted ? "Muted" : kind.label) }
    var percentage: String { notice?.detail ?? "\(Int((target * 100).rounded()))%" }
    var symbol: String {
        if let notice { return notice.symbol }
        if kind == .display { return target < 0.4 ? "sun.min.fill" : "sun.max.fill" }
        if muted || target == 0 { return "speaker.slash.fill" }
        if target <= 0.33 { return "speaker.wave.1.fill" }
        return target <= 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    mutating func show(_ notice: Notice, now: TimeInterval) {
        self.notice = notice
        muted = false
        percent = true
        icon = Spring(0, response: 0.36, damping: 0.60)
        if let warning = notice.lowBattery {
            expires = now + (warning.isCritical ? 7 : 5)
        } else {
            expires = now + (notice.connectedEarbuds?.isGalaxy == true ? 3 : 2.3)
        }
    }

    /// The charge can arrive just after Bluetooth publishes the audio route.
    /// Update the existing alert in place without replaying its animation.
    mutating func refreshEarbuds(_ device: EarbudsState) -> Bool {
        guard holding, notice?.lowBattery == nil, let previous = notice?.connectedEarbuds,
              previous.name == device.name, previous.symbol == device.symbol,
              previous.address == nil || device.address == nil || previous.address == device.address,
              previous != device else { return false }
        self.notice = Notice(device, connected: true)
        return true
    }

    mutating func show(_ kind: Kind, level: Double, muted: Bool = false, percent: Bool = false,
                       now: TimeInterval) {
        guard level.isFinite else { return }
        let previousSymbol = symbol
        let initial = !visible || notice != nil
        notice = nil
        self.kind = kind
        self.muted = kind == .sound && muted
        self.percent = percent
        target = self.muted ? 0 : CGFloat(level).unit
        if initial { fill = Spring(target, response: 0.19, damping: 0.92) }
        if previousSymbol != symbol || initial { icon = Spring(0, response: 0.19) }
        expires = now + 1.5
    }

    mutating func advance(now: TimeInterval, dt: CGFloat, reduceMotion: Bool) {
        if !holding(at: now) { expires = nil }
        presence.move(to: holding ? 1 : 0, dt: dt, instantly: reduceMotion)
        fill.move(to: target, dt: dt, instantly: reduceMotion)
        icon.move(to: 1, dt: dt, instantly: reduceMotion)
    }
}
