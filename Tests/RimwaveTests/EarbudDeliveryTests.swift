import AppKit
import Testing
@testable import Rimwave

@MainActor
struct EarbudDeliveryTests {
    private let notch = NotchGeometry(centerX: 756, topY: 982, width: 180, height: 34, hasNotch: true)
    private let buds = EarbudsState(name: "Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: nil)

    private func warning(_ percent: Int = 16) -> HUD.Notice {
        HUD.Notice(lowBatteryOf: buds, warning: EarbudBatteryWarning(side: .left, percent: percent))
    }

    private func showing(_ notice: HUD.Notice, in view: RimwaveView) -> Bool {
        view.accessibilityValue() as? String == notice.title + " " + notice.detail
    }

    @Test func delayedFirstVideoFrameKeepsTheFullCriticalWarning() throws {
        let view = RimwaveView(notch: notch)
        let json = #"{"bundleIdentifier":"com.google.Chrome","playing":true,"title":"Clip","mediaType":2}"#
        view.receive(try #require(MediaItem(JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8)))))
        let now = CACurrentMediaTime()
        view.advance(now: now)
        view.showNotice(warning(5), now: now)
        #expect(!showing(warning(5), in: view))
        // No display ticks arrive until after the former seven-second timeout.
        view.advance(now: now + 8)
        #expect(showing(warning(5), in: view))
        #expect(view.layout.hudAmount > 0.9)
        view.advance(now: now + 14.9)
        #expect(showing(warning(5), in: view))
        view.advance(now: now + 15.1)
        #expect(!showing(warning(5), in: view))
    }

    @Test func scrubbingDefersUntilReleaseAndKeepsOnlyTheCriticalReading() {
        let view = RimwaveView(notch: notch, live: false)
        view.haptics = false
        view.preview()
        let now = CACurrentMediaTime() + 1.1
        view.advance(now: now)
        let bar = view.layout.timeline
        let point = CGPoint(x: bar.midX, y: bar.midY)
        view.press(at: point)
        view.showNotice(warning(), now: now)
        view.showNotice(warning(5), now: now)
        view.showNotice(warning(), now: now)
        view.advance(now: now + 0.2)
        #expect(!showing(warning(), in: view) && !showing(warning(5), in: view))
        view.release(at: point) {}
        view.advance(now: now + 0.3)
        #expect(showing(warning(5), in: view))
        view.advance(now: now + 7.4)
        #expect(!showing(warning(), in: view) && !showing(warning(5), in: view))
    }

    @Test func interruptedWarningReturnsOnlyWhenBrieflyVisible() {
        let view = RimwaveView(notch: notch)
        let now = CACurrentMediaTime()
        view.showNotice(warning(), now: now)
        view.advance(now: now + 0.05)
        #expect(showing(warning(), in: view))
        view.showHUD(.sound, level: 0.3, now: now + 0.1)
        view.showHUD(.sound, level: 0.4, now: now + 0.4)
        view.advance(now: now + 1.8)
        #expect(!showing(warning(), in: view))
        view.advance(now: now + 2)
        #expect(showing(warning(), in: view))
        view.showNotice(warning(), now: now + 2.2)
        view.showHUD(.display, level: 0.6, now: now + 4)
        view.advance(now: now + 6)
        #expect(!showing(warning(), in: view))
    }

    @Test func deferredWarningsExpireOrCancelOnDisconnect() {
        let view = RimwaveView(notch: notch)
        let now = CACurrentMediaTime()
        view.showHUD(.sound, level: 0.3, now: now)
        view.showNotice(warning(), now: now)
        view.showNotice(HUD.Notice(buds, connected: false), now: now + 0.1)
        view.advance(now: now + 4)
        #expect(!showing(warning(), in: view))
        view.showHUD(.sound, level: 0.3, now: now + 5)
        view.showNotice(warning(), now: now + 5)
        view.advance(now: now + 40)
        #expect(!showing(warning(), in: view))
    }

    @Test func bothBudsWarningDoesNotMaskASecondCriticalBud() {
        let view = RimwaveView(notch: notch)
        let now = CACurrentMediaTime()
        var pair = buds
        pair.levels = EarbudsLevels(left: 16, right: 3)
        let both = HUD.Notice(lowBatteryOf: pair, warning: EarbudBatteryWarning(side: .both, percent: 3))
        view.showNotice(both, now: now)
        view.advance(now: now + 0.05)
        #expect(showing(both, in: view))
        view.showNotice(warning(5), now: now + 2)
        view.advance(now: now + 7.1)
        #expect(showing(warning(5), in: view))
    }

    @Test func videoAndVitalsKeepSeparateWarningsForEachBud() throws {
        let view = RimwaveView(notch: notch)
        view.haptics = false
        let json = #"{"bundleIdentifier":"com.google.Chrome","playing":true,"title":"Clip","mediaType":2}"#
        view.receive(try #require(MediaItem(JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8)))))
        let now = CACurrentMediaTime()
        let right = HUD.Notice(lowBatteryOf: buds, warning: EarbudBatteryWarning(side: .right, percent: 16))
        view.showHUD(.sound, level: 0.5, now: now)
        view.showNotice(warning(), now: now)
        view.showNotice(warning(), now: now)
        view.showNotice(right, now: now)
        view.advance(now: now + 1.6)
        #expect(showing(warning(), in: view))
        #expect(view.layout.hudAmount > 0.9)
        view.advance(now: now + 2.6)
        #expect(showing(warning(), in: view))
        #expect(view.layout.hudAmount > 0.9)
        view.preview(vitals: true)
        view.advance(now: now + 6.7)
        #expect(view.showsVitals && showing(right, in: view))
        view.advance(now: now + 12)
        #expect(!showing(right, in: view) && !showing(warning(), in: view))
    }
}
