import AppKit
import QuartzCore

/// The compact player leaves this loop with Core Animation. The expanded
/// player and the spring between the two read the same samples at media time.
enum AnimatedMeter {
    private static let key = "island.animatedMeter"
    private static let duration: TimeInterval = 5
    private static let count = Int(duration * 60)
    private static let samples: [SIMD8<Float>] = {
        let peaks = [0.64, 0.85, 1.0, 0.83, 0.61]
        var frames = [SIMD8<Float>]()
        for frame in 0..<count {
            // Integer cycles close the loop. A shared pulse ties the five
            // independent rhythms together, with more lift in the middle.
            let phase = 2 * Double.pi * Double(frame) / Double(count)
            let beat = 0.5 + 0.5 * cos(10 * phase)
            var levels = SIMD8<Float>.zero
            for i in peaks.indices {
                let lane = Double(i)
                let bend = sin((2 + lane) * phase + 1.3 * lane)
                let swing = (9 + 2 * lane) * phase + 2.4 * lane + 0.9 * bend
                let bounce = 0.5 + 0.5 * sin(swing + 0.3 * sin(swing))
                levels[i] = Float(peaks[i] * (0.12 + 0.18 * beat + 0.7 * bounce))
            }
            frames.append(levels)
        }
        frames.append(frames[0])
        return frames
    }()

    private static func offset(_ time: TimeInterval) -> TimeInterval {
        guard time.isFinite, time > 0 else { return 0 }
        return time.truncatingRemainder(dividingBy: duration)
    }

    static func levels(at time: TimeInterval) -> SIMD8<Float> {
        let position = offset(time) / duration * Double(count)
        let i = min(Int(position), count - 1)
        return samples[i] + (samples[i + 1] - samples[i]) * Float(position - Double(i))
    }

    @MainActor private static let tracks: [[CAKeyframeAnimation]] = {
        let times = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
        return (0..<5).map { index in
            let bars = samples.map { MeterBar(level: $0[index]) }
            let size = CAKeyframeAnimation(keyPath: "bounds")
            let color = CAKeyframeAnimation(keyPath: "contentsRect")
            size.values = bars.map { NSValue(rect: $0.bounds) }
            // Always select one whole pixel from the shared palette strip.
            color.values = bars.map { NSValue(rect: $0.swatch) }
            color.calculationMode = .discrete
            for track in [size, color] {
                track.keyTimes = times
                track.duration = duration
            }
            return [size, color]
        }
    }()

    @MainActor static func start(_ bars: [CALayer], now: TimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let current = levels(at: now)
        for (i, layer) in bars.prefix(tracks.count).enumerated() {
            let bar = MeterBar(level: current[i])
            layer.bounds = bar.bounds
            layer.contentsRect = bar.swatch
            let group = CAAnimationGroup()
            group.animations = tracks[i]
            group.duration = duration
            group.repeatCount = .infinity
            group.beginTime = layer.convertTime(now, from: nil)
            group.timeOffset = offset(now)
            layer.add(group, forKey: key)
        }
    }

    @MainActor static func stop(_ bars: [CALayer]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let current = levels(at: CACurrentMediaTime())
        for (i, layer) in bars.prefix(5).enumerated() where layer.animation(forKey: key) != nil {
            let bar = MeterBar(level: current[i])
            layer.bounds = bar.bounds
            layer.contentsRect = bar.swatch
            layer.removeAnimation(forKey: key)
        }
    }
}
