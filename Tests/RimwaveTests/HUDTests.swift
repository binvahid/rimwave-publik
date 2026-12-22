import AppKit
import Testing
@testable import Rimwave

struct HUDTests {
    @Test func lowBatteryNoticeKeepsItsWarningDuringChargeRefresh() {
        var hud = HUD()
        var device = EarbudsState(name: "Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: "20%")
        hud.show(HUD.Notice(lowBatteryOf: device, warning: .init(side: .left, percent: 20)), now: 0)
        device.status = GalaxyBudsStatus(left: 19, right: 22, caseLevel: 80)
        let refreshed = hud.refreshEarbuds(device)
        #expect(!refreshed && hud.percentage == "Left bud low · 20%")
        hud.advance(now: 4.9, dt: 1.1, reduceMotion: false)
        #expect(hud.holding)
        hud.advance(now: 5.1, dt: 1.1, reduceMotion: false)
        #expect(!hud.visible)
    }

    @Test func criticalNoticeShowsBothReadingsForSevenSeconds() {
        var hud = HUD()
        var device = EarbudsState(name: "Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: nil)
        device.status = GalaxyBudsStatus(left: 4, right: 17)
        hud.show(.init(lowBatteryOf: device, warning: .init(side: .both, percent: 4)), now: 1)
        #expect(hud.percentage == "Both buds low · L 4%  R 17%")
        hud.advance(now: 7.9, dt: 1, reduceMotion: true)
        #expect(hud.holding)
        hud.advance(now: 8.1, dt: 1, reduceMotion: true)
        #expect(!hud.visible)
    }

    @Test func holdsFromLastChangeAndSwitchesInPlace() {
        var hud = HUD()
        hud.show(.sound, level: 0.25, now: 0)
        hud.advance(now: 0.8, dt: 0.8, reduceMotion: false)
        #expect(hud.presence.settled(at: 1))
        hud.show(.display, level: 0.91, now: 1.3)
        hud.advance(now: 1.55, dt: 0.25, reduceMotion: false)
        #expect(hud.holding && hud.presence.settled(at: 1))
        #expect(hud.kind == .display && abs(hud.fill.value - 0.91) < 0.005)
        hud.advance(now: 2.79, dt: 0.1, reduceMotion: false)
        #expect(hud.holding)
        hud.advance(now: 2.81, dt: 0.02, reduceMotion: false)
        #expect(!hud.holding && hud.moving)
        hud.advance(now: 3.9, dt: 1.09, reduceMotion: false)
        #expect(!hud.visible && !hud.moving)
    }

    @Test func respectsMuteAndInvalidLevels() {
        var hud = HUD()
        hud.show(.sound, level: 0.8, muted: true, percent: true, now: 0)
        #expect(hud.symbol == "speaker.slash.fill" && hud.percentage == "0%")
        hud.show(.display, level: .nan, now: 0.1)
        #expect(hud.muted && hud.kind == .sound)
        hud.show(.display, level: 1.2, now: 0.2)
        #expect(!hud.muted && hud.percentage == "100%")
        hud.advance(now: 0.2, dt: 0, reduceMotion: true)
        #expect(!hud.moving && hud.fill.value == 1 && hud.presence.value == 1)
        hud.advance(now: 2, dt: 0, reduceMotion: true)
        #expect(!hud.visible)
    }

    @Test(arguments: [true, false])
    func keepsOneCenteredShapeThroughHUDAndPlayer(attached: Bool) {
        let notch = NotchGeometry(centerX: 735, topY: 956, width: 179, height: 32, hasNotch: attached)
        var state = Interaction(), motion = Motion()
        let bounds = CGRect(origin: .zero, size: Layout.panelSize(for: notch))
        let dt = 1.0 / 120
        for i in 0..<400 {
            let now = Double(i) * dt
            if i == 70 { motion.hud.show(.sound, level: 0.8, percent: true, now: now) }
            if i == 132 { state.setExpanded(true) }
            if i == 205 { motion.hud.show(.display, level: 0.5, now: now) }
            if i == 299 { state.setExpanded(false) }
            motion.advance(state, dt: dt, now: now)
            let frame = Layout(notch, motion: motion)
            #expect(abs(frame.body.midX - bounds.midX) < 0.0001)
            #expect(bounds.contains(frame.silhouette.boundingBoxOfPath))
            if attached {
                #expect(frame.body.width >= notch.width && frame.body.height >= notch.height)
            }
            if i == 120 {
                #expect(frame.hudAmount == 1)
                #expect(frame.body.height == notch.height)
            }
            if i == 250 { #expect(frame.hudAmount == 0 && frame.expansion > 0.99) }
        }
    }
}
