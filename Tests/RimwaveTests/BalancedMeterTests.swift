import AppKit
import Testing
@testable import Rimwave

struct BalancedMeterTests {
    typealias Levels = SIMD8<Float>

    @Test func collectsBriefPeaksInEachBandWithoutChangingLiveLevels() {
        let meter = LevelMeter()
        #expect(meter.balancedTarget(now: 1) == .zero)
        meter.publish(Levels(1, 0, 0, 0, 0, 0, 0, 0), now: 1.01)
        meter.publish(Levels(0, 0, 0, 0, 0.8, 0, 0, 0), now: 1.02)
        meter.publish(.zero, now: 1.03)
        #expect(meter.levels(now: 1.04) == .zero)
        #expect(meter.balancedTarget(now: 1.05) == Levels(1, 0, 0, 0, 0.8, 0, 0, 0))
        #expect(meter.balancedTarget(now: 1.1) == .zero)
    }

    @Test func gapOrStaleInputDoesNotReplayOldPeaks() {
        let meter = LevelMeter()
        let high = Levels(repeating: 0.9)
        _ = meter.balancedTarget(now: 0)
        meter.publish(high, now: 0.01)
        meter.publish(.zero, now: 1)
        #expect(meter.balancedTarget(now: 1) == .zero)
        meter.publish(high, now: 1.01)
        #expect(abs(meter.balancedTarget(now: 1.16)[0] - 0.6) < 0.001)
        #expect(meter.balancedTarget(now: 1.32) == .zero)
    }

    @Test func interpolatesAtDisplayRateAndRetargetsContinuously() {
        var bars = BalancedMeter()
        let meter = LevelMeter()
        let one = Levels(repeating: 1)
        meter.publish(one, now: 2)
        let start = bars.sample(meter, at: 2)
        meter.publish(.zero, now: 2.01)
        let mid = bars.sample(meter, at: 2.025)
        #expect(start == .zero)
        #expect(abs(mid[0] - 0.5) < 0.0001)
        #expect(bars.target == one)
        bars.retarget(.zero, at: 2.025)
        #expect(bars.levels(at: 2.025) == mid)
        #expect(abs(bars.levels(at: 2.05)[0] - 0.25) < 0.0001)
        #expect(bars.levels(at: 2.08) == .zero)
    }

    @Test @MainActor func compactRampReturnsItsVisibleHeightOnHandoff() throws {
        let bars = (0..<5).map { _ in CALayer() }
        let peak = Levels(1, 0, 0.3, 0, 0, 0, 0, 0)
        var ramp = BalancedMeter()
        ramp.retarget(peak, at: 4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        MeterBar.update(bars, levels: peak, previous: nil)
        ramp.animate(bars, previous: .zero)
        let key = try #require(bars[0].animationKeys()?.first)
        let animation = try #require(bars[0].animation(forKey: key) as? CABasicAnimation)
        #expect(animation.keyPath == "bounds.size.height")
        #expect(animation.duration == BalancedMeter.interval)
        let other = try #require(bars[2].animation(forKey: key) as? CABasicAnimation)
        let firstHeight = try #require(animation.toValue as? NSNumber)
        let otherHeight = try #require(other.toValue as? NSNumber)
        #expect(abs(firstHeight.doubleValue - MeterBar(level: peak[0]).height) < 0.0001)
        #expect(abs(otherHeight.doubleValue - MeterBar(level: peak[2]).height) < 0.0001)
        #expect(bars[1].animationKeys() == nil)
        let visible = ramp.stop(bars, at: 4 + BalancedMeter.interval / 2)
        #expect(abs(visible[0] - 0.5) < 0.0001)
        #expect(bars[0].bounds == MeterBar(level: visible[0]).bounds)
        #expect(bars[0].animationKeys() == nil)
    }

    @Test @MainActor func captureRequiresAnAudioModeAndVisibleBars() {
        let notch = NotchGeometry(centerX: 735, topY: 956, width: 180, height: 34, hasNotch: true)
        let view = RimwaveView(notch: notch, live: false)
        for mode in WaveformMode.allCases {
            view.waveformEnabled = true
            view.waveformMode = mode
            #expect(view.wantsAudio == (mode != .animated && view.wantsWaveform))
            view.preview(vitals: true)
            #expect(!view.wantsAudio)
            view.collapse()
            view.waveformEnabled = false
            #expect(!view.wantsAudio && !view.wantsWaveform)
        }
    }
}
