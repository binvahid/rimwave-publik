import QuartzCore

/// The compact player gives these ramps to Core Animation. When the notch is
/// moving, the main display link samples the same ramp at its own frame rate.
struct BalancedMeter {
    typealias Levels = SIMD8<Float>
    static let rate: Float = 20
    static let interval: TimeInterval = 1 / Double(rate)
    private static let key = "island.balancedHeight"

    private var origin: Levels
    private(set) var target: Levels
    private var start: TimeInterval?

    init(_ initial: Levels = .zero) {
        origin = initial
        target = initial
    }

    func levels(at now: TimeInterval) -> Levels {
        guard let start else { return target }
        let fraction = Float((now - start) / Self.interval)
        if fraction >= 1 { return target }
        return origin + (target - origin) * max(0, fraction)
    }

    mutating func retarget(_ next: Levels, at now: TimeInterval) {
        origin = levels(at: now)
        target = next
        start = now
    }

    mutating func sample(_ meter: LevelMeter, at now: TimeInterval) -> Levels {
        // Allow a little display-clock jitter at the end of each ramp.
        if let start, now >= start, now - start < Self.interval - 0.001 {
            return levels(at: now)
        }
        retarget(meter.balancedTarget(now: now), at: now)
        return origin
    }

    /// Called by the compact clock inside a transaction with implicit actions
    /// disabled. Keep the model layer at its destination and interpolate only
    /// the height. The tint continues to select one exact palette swatch.
    func animate(_ bars: [CALayer], previous: Levels) {
        // Each layer copies the animation on add, so reuse it for this tick.
        let animation = CABasicAnimation(keyPath: "bounds.size.height")
        animation.duration = Self.interval
        for (index, bar) in bars.enumerated() where previous[index] != target[index] {
            animation.fromValue = MeterBar(level: origin[index]).height
            animation.toValue = MeterBar(level: target[index]).height
            bar.add(animation, forKey: Self.key)
        }
    }

    @MainActor func stop(_ bars: [CALayer], at now: TimeInterval) -> Levels {
        let current = levels(at: now)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars { bar.removeAnimation(forKey: Self.key) }
        MeterBar.update(bars, levels: current, previous: target)
        CATransaction.commit()
        return current
    }
}
