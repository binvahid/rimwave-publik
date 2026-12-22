import Foundation

/// Keep the numbers used for alerts alongside the text shown in the menu.
struct EarbudsLevels: Equatable, Sendable {
    let left: Int?
    let right: Int?
    let single: Int?

    init(left: Int? = nil, right: Int? = nil, single: Int? = nil, combined: Int? = nil) {
        // Zero and 255 can mean asleep or unavailable in IOBluetooth.
        func valid(_ value: Int?) -> Int? {
            value.flatMap { (1...100).contains($0) ? $0 : nil }
        }
        self.left = valid(left)
        self.right = valid(right)
        self.single = valid(single) ?? valid(combined)
    }

    var text: String? {
        let buds = [left.map { "L \($0)%" }, right.map { "R \($0)%" }].compactMap { $0 }
        return buds.isEmpty ? single.map { "\($0)%" } : buds.joined(separator: "  ")
    }
}

struct EarbudBatteryWarning: Equatable, Sendable {
    enum Side: Equatable, Sendable { case left, right, both, combined }
    let side: Side
    let percent: Int
    static let low = 20
    static let critical = 5
    static let recovered = 25
    var isCritical: Bool { percent <= Self.critical }

    var label: String {
        switch side {
        case .left: return isCritical ? "Left critical" : "Left bud low"
        case .right: return isCritical ? "Right critical" : "Right bud low"
        case .both: return "Both buds low"
        case .combined: return isCritical ? "Critical battery" : "Low battery"
        }
    }

    func reading(_ device: EarbudsState) -> String {
        if side == .both, let left = device.status?.left ?? device.levels.left,
           let right = device.status?.right ?? device.levels.right {
            return "L \(left)%  R \(right)%"
        }
        return "\(percent)%"
    }
}

struct EarbudsAlerts {
    private var connected: EarbudsSnapshot?
    private var missingUntil: [String: TimeInterval] = [:]
    private var batteries: [String: Battery] = [:]
    mutating func clearWarnings() { batteries.removeAll() }
    var nextConfirmation: TimeInterval? {
        let fallback = batteries.compactMap { id, battery in
            missingUntil[id] == nil ? battery.fallbackDeadline : nil
        }.min()
        return [missingUntil.values.min(), fallback].compactMap { $0 }.min()
    }

    mutating func suspend() {
        // Sleep and switching to Alcove are not a fresh charge cycle.
        connected = nil
        missingUntil.removeAll()
        for id in batteries.keys { batteries[id]?.fallbackDeadline = nil }
    }

    /// Core Audio can briefly withdraw a route during a profile change.
    /// Confirm its absence once before announcing it or resetting the battery.
    mutating func connection(_ sample: EarbudsSnapshot, now: TimeInterval) -> (EarbudsState, Bool)? {
        var next = sample
        if connected == nil { batteries = batteries.filter { sample.devices[$0.key] != nil } }
        if let connected {
            for (id, device) in connected.devices {
                if sample.devices[id] != nil {
                    missingUntil[id] = nil
                } else if let deadline = missingUntil[id], now >= deadline {
                    missingUntil[id] = nil
                    batteries[id] = nil
                } else {
                    if missingUntil[id] == nil { missingUntil[id] = now + 1.5 }
                    next.devices[id] = device
                }
            }
        }
        defer { connected = next }
        return next.connection(since: connected)
    }

    mutating func lowBattery(_ device: EarbudsState, id: String,
                             now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                             reportAt: TimeInterval? = nil, systemSample: Bool = true) -> EarbudBatteryWarning? {
        batteries[id, default: Battery()].update(device, now: now, reportAt: reportAt, systemSample: systemSample)
    }

    private struct Battery {
        private struct Cell {
            // Each ear can warn independently even on the very first sample.
            // Missing readings and charging must never consume a warning.
            var warnedAt: Int?

            mutating func update(_ value: Int?, inactive: Bool = false) -> Int? {
                guard let value, (1...100).contains(value) else { return nil }
                if value >= EarbudBatteryWarning.recovered { warnedAt = nil }
                guard !inactive, value <= EarbudBatteryWarning.low else { return nil }
                let threshold = value <= EarbudBatteryWarning.critical
                    ? EarbudBatteryWarning.critical : EarbudBatteryWarning.low
                guard threshold < (warnedAt ?? 101) else { return nil }
                warnedAt = threshold
                return value
            }
        }

        private var left = Cell()
        private var right = Cell()
        private var single = Cell()
        private var lastCombined: Int?
        private var dropAt: TimeInterval?
        var fallbackDeadline: TimeInterval?

        mutating func update(_ device: EarbudsState, now: TimeInterval, reportAt: TimeInterval?,
                             systemSample: Bool) -> EarbudBatteryWarning? {
            let status = device.status
            let levels = status.map { EarbudsLevels(left: $0.left, right: $0.right) } ?? device.levels
            let l = left.update(levels.left, inactive: status?.leftCharging == true || status?.leftDocked == true)
            let r = right.update(levels.right, inactive: status?.rightCharging == true || status?.rightDocked == true)
            if l != nil || r != nil {
                fallbackDeadline = nil
                if let l, let r { return .init(side: .both, percent: min(l, r)) }
                if let l { return .init(side: .left, percent: l) }
                if let r { return .init(side: .right, percent: r) }
            }

            // A Bluetooth callback carries the previous IOKit value. It cannot
            // confirm a drop. Only a new system snapshot may do that.
            guard systemSample else { return nil }
            guard let combined = device.levels.single else { fallbackDeadline = nil; return nil }
            defer { lastCombined = combined }
            if combined > EarbudBatteryWarning.low {
                dropAt = nil
                fallbackDeadline = nil
                _ = single.update(combined)
                return nil
            }
            let threshold = combined <= EarbudBatteryWarning.critical
                ? EarbudBatteryWarning.critical : EarbudBatteryWarning.low
            if let lastCombined, combined != lastCombined {
                dropAt = combined < lastCombined ? now : nil
            }
            // A low in-case reading, or a level already reported by side,
            // must never generate a second, anonymous notification.
            let covered = [left.warnedAt, right.warnedAt, single.warnedAt].compactMap { $0 }.contains { $0 <= threshold }
            let knownLow = [levels.left, levels.right].compactMap { $0 }.contains { $0 <= threshold }
            let details = levels.left != nil || levels.right != nil
            if covered || knownLow || (details && !device.isGalaxy) {
                fallbackDeadline = nil
                return nil
            }
            if device.isGalaxy && (device.address != nil || status != nil) {
                // A silent Samsung channel can keep returning the same two
                // healthy percentages while macOS tracks an actual discharge.
                // A complete newer report overrides that conflicting reading.
                let complete = levels.left != nil && levels.right != nil
                let newer = reportAt.map { $0 >= (dropAt ?? 0) } ?? false
                if (complete && (dropAt == nil || newer)) || (details && dropAt == nil && combined > EarbudBatteryWarning.critical) {
                    fallbackDeadline = nil
                    return nil
                }
                // One remaining bud cannot identify which side the system
                // means. Confirm an initial critical value twice before use.
                if fallbackDeadline == nil { fallbackDeadline = now + (details && dropAt == nil ? 6 : 3) }
                if let deadline = fallbackDeadline, now < deadline { return nil }
            }
            fallbackDeadline = nil
            guard let value = single.update(combined) else { return nil }
            return .init(side: .combined, percent: value)
        }
    }
}
