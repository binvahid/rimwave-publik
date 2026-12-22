import AppKit
import Testing
@testable import Rimwave

struct AnimatedMeterTests {
    @MainActor @Test func playbackStartsWithAnimatedBarsWithoutAudioCapture() throws {
        let view = RimwaveView(notch: .init(centerX: 735, topY: 956, width: 180, height: 32, hasNotch: true))
        let track = #"{"bundleIdentifier":"com.apple.Music","title":"Test","playing":true}"#
        let snapshot = try JSONDecoder().decode(MediaSnapshot.self, from: Data(track.utf8))
        view.receive(MediaItem(snapshot))
        let motionAllowed = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #expect(view.player.playing)
        #expect(view.waveformMode == .animated)
        #expect(view.wantsWaveform == motionAllowed)
        #expect(!view.wantsAudio)
        view.waveformMode = .balanced
        #expect(view.wantsAudio == motionAllowed)
    }

    @Test func simulatedLevelsAreContinuousAndIndependent() {
        var low = SIMD8<Float>(repeating: 1), high = SIMD8<Float>.zero
        let frames = (0...300).map { AnimatedMeter.levels(at: Double($0) / 60) }
        for levels in frames {
            for i in 0..<5 {
                low[i] = min(low[i], levels[i])
                high[i] = max(high[i], levels[i])
            }
        }
        for i in 0..<5 {
            #expect(low[i] > 0 && high[i] <= 1)
            #expect(high[i] - low[i] > 0.35)
            for j in 0..<i {
                #expect(frames.contains { abs($0[i] - $0[j]) > 0.2 })
            }
        }
        #expect(frames.allSatisfy { $0[5] == 0 && $0[6] == 0 && $0[7] == 0 })
        #expect(frames.first == frames.last)
        #expect(AnimatedMeter.levels(at: 1_000_000.125) == AnimatedMeter.levels(at: 0.125))
        #expect(AnimatedMeter.levels(at: .nan) == AnimatedMeter.levels(at: 0))
    }

    @MainActor @Test func compactTracksMatchSpringHeightsAndKeepWholeSwatches() throws {
        // Inspect the animations before Core Animation discards unattached layers.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let bars = (0..<5).map { _ in CALayer() }
        let now = CACurrentMediaTime()
        AnimatedMeter.start(bars, now: now)
        defer { AnimatedMeter.stop(bars) }
        for (index, layer) in bars.enumerated() {
            let key = try #require(layer.animationKeys()?.first)
            let group = try #require(layer.animation(forKey: key) as? CAAnimationGroup)
            #expect(group.repeatCount == .infinity)
            #expect(group.timeOffset == now.truncatingRemainder(dividingBy: group.duration))
            let tracks = try #require(group.animations as? [CAKeyframeAnimation])
            let height = try #require(tracks.first { $0.keyPath == "bounds" })
            let color = try #require(tracks.first { $0.keyPath == "contentsRect" })
            let sizes = try #require(height.values as? [NSValue])
            let swatches = try #require(color.values as? [NSValue])
            #expect(color.calculationMode == .discrete)
            #expect(height.calculationMode == .linear)
            try #require(sizes.count == swatches.count && sizes.count > 1)
            let start = MeterBar(level: AnimatedMeter.levels(at: now)[index])
            #expect(layer.bounds == start.bounds)
            #expect(layer.contentsRect == start.swatch)
            for i in stride(from: 0, to: sizes.count - 1, by: 17) {
                let t = group.duration * (Double(i) + 0.5) / Double(sizes.count - 1)
                let midpoint = (sizes[i].rectValue.height + sizes[i + 1].rectValue.height) / 2
                let expected = MeterBar(level: AnimatedMeter.levels(at: t)[index])
                #expect(abs(midpoint - expected.height) < 0.00001)
                let rect = swatches[i].rectValue
                #expect(rect.width == 1.0 / 256 && rect.minX >= 0 && rect.maxX <= 1)
                #expect((rect.minX * 256).rounded() == rect.minX * 256)
            }
        }
    }

    @MainActor @Test func stopRemovesOnlyMeterMotionAndKeepsBarHeights() {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let layer = CALayer()
        let other = CABasicAnimation(keyPath: "opacity")
        other.duration = 60
        layer.add(other, forKey: "fade")
        for _ in 0..<2 { AnimatedMeter.start([layer], now: CACurrentMediaTime()) }
        #expect(layer.animationKeys()?.count == 2)
        AnimatedMeter.stop([layer])
        #expect(layer.animationKeys() == ["fade"])
        #expect(layer.bounds.height > MeterBar(level: 0).height)
        let final = layer.bounds
        AnimatedMeter.stop([layer])
        #expect(layer.bounds == final)
    }
}
