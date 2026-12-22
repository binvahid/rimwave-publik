import AppKit
import Testing
@testable import Rimwave

struct NotchCustomizationTests {
    @Test @MainActor func timelineSwitchStopsCrestsWithoutChangingPlaybackOrLiveMeter() {
        var wave = TimelineWave()
        wave.advance(dt: 1.2, playing: true, scrubbing: false, reduceMotion: false)
        let phase = wave.phase
        wave.animateTimeline = false
        wave.advance(dt: 0.016, playing: true, scrubbing: false, reduceMotion: false, hovering: true)
        #expect(wave.phase == phase && wave.strength.settled(at: 0))
        #expect(wave.focus.value > 0)
        wave.animateTimeline = true
        wave.advance(dt: 0.016, playing: true, scrubbing: false, reduceMotion: false)
        #expect(wave.phase != phase && wave.strength.value > 0)
        let notch = NotchGeometry(centerX: 750, topY: 954, width: 180, height: 32, hasNotch: true)
        let view = RimwaveView(notch: notch, live: false)
        let wantsMeter = view.wantsWaveform
        view.animateTimeline = false
        #expect(!view.animateTimeline && view.wantsWaveform == wantsMeter && view.player.playing)
        view.animateTimeline = true
        #expect(view.animateTimeline && view.wantsWaveform == wantsMeter && view.player.playing)
    }

    @Test func hoverDelayCanChangeDuringDwellWithoutChangingExitGrace() {
        var state = Interaction()
        state.hoverDelay = 0.6
        state.pointer(inside: true, now: 1)
        state.advance(now: 1.4)
        #expect(!state.expanded)
        state.hoverDelay = 0.25
        state.advance(now: 1.41)
        #expect(state.expanded)
        state.pointer(inside: false, now: 2)
        state.hoverDelay = 0
        state.advance(now: 2.21)
        #expect(state.expanded)
        state.advance(now: 2.23)
        #expect(!state.expanded)
        state.pointer(inside: true, now: 3)
        state.advance(now: 3)
        #expect(state.expanded)
    }

    @Test func speedChangesSpringsAndPreservesWaveAndExpiration() {
        var state = Interaction()
        state.setExpanded(true)
        var slow = Motion(), fast = Motion()
        slow.animationSpeed = 0.7
        fast.animationSpeed = 1.4
        slow.hud.show(.sound, level: 0.6, now: 0)
        fast.hud.show(.sound, level: 0.6, now: 0)
        slow.advance(state, dt: 0.07, now: 0.07)
        fast.advance(state, dt: 0.07, now: 0.07)
        #expect(slow.open.value < fast.open.value)
        #expect(slow.hud.presence.value < fast.hud.presence.value)
        #expect(slow.timelineWave.phase == fast.timelineWave.phase)
        #expect(slow.timelineWave.strength.value == fast.timelineWave.strength.value)
        slow.advance(state, dt: 0, reduceMotion: true, now: 1.49)
        fast.advance(state, dt: 0, reduceMotion: true, now: 1.49)
        #expect(slow.open.settled(at: 1) && fast.open.settled(at: 1))
        #expect(slow.hud.holding && fast.hud.holding)
        slow.advance(state, dt: 0.02, now: 1.51)
        fast.advance(state, dt: 0.02, now: 1.51)
        #expect(!slow.hud.holding && !fast.hud.holding)
    }

    @Test(arguments: [true, false])
    func customizedNotchAndControlsFitPanel(attached: Bool) {
        let notch = NotchGeometry(centerX: 750, topY: 954, width: 180, height: 32, hasNotch: attached)
        let panel = CGRect(origin: .zero, size: Layout.panelSize(for: notch))
        var motion = Motion(), state = Interaction()
        motion.advance(state, dt: 0, reduceMotion: true)
        let compact = Layout(notch, motion: motion)
        motion.expandedWidth = 396
        motion.cornerRadius = 44
        #expect(Layout(notch, motion: motion).body == compact.body)
        #expect(Layout(notch, motion: motion).radius == compact.radius)
        state.setExpanded(true)
        for _ in 0..<120 {
            motion.advance(state, dt: 1.0 / 120)
            #expect(panel.contains(Layout(notch, motion: motion).silhouette.boundingBoxOfPath))
        }
        let open = Layout(notch, motion: motion)
        #expect(open.body.width == 396 && open.radius == 44)
        #expect(open.body.midX == panel.midX)
        for item in Control.row {
            #expect(open.control(at: open.center(for: item)) == item)
        }
        #expect(open.control(at: CGPoint(x: open.timeline.midX, y: open.timeline.midY)) == .timeline)
    }

    @Test func wideCameraReservesSpaceForPageButton() {
        let notch = NotchGeometry(centerX: 750, topY: 954, width: 260, height: 37, hasNotch: true)
        var motion = Motion(), state = Interaction()
        motion.expandedWidth = 340
        state.setExpanded(true)
        motion.advance(state, dt: 0, pressing: true, reduceMotion: true)
        let layout = Layout(notch, motion: motion)
        #expect(layout.pageButton.minX - 5 > layout.body.midX + notch.width / 2)
        #expect(layout.artwork.maxX < layout.body.midX - notch.width / 2)
    }

    @Test @MainActor func changingSettingsWhileOpenKeepsPlaybackAndPanelFrame() {
        let notch = NotchGeometry(centerX: 750, topY: 954, width: 180, height: 32, hasNotch: true)
        let view = RimwaveView(notch: notch, live: false)
        view.haptics = false
        let frame = view.frame
        view.preview()
        let now = CACurrentMediaTime()
        view.advance(now: now + 1.1)
        let elapsed = view.player.elapsed
        view.setCustomization(animationSpeed: 1.4, hoverDelay: 0, expandedWidth: 600, cornerRadius: 16)
        view.advance(now: now + 1.4)
        #expect(view.frame == frame && view.layout.expansion == 1)
        #expect(view.layout.body.width == 396 && view.layout.radius == 20)
        #expect(abs(view.player.elapsed - elapsed - 0.3) < 0.001)
        view.setCustomization(animationSpeed: .nan, hoverDelay: .nan, expandedWidth: .infinity, cornerRadius: .nan)
        view.advance(now: now + 1.5)
        #expect(view.layout.body.width == 340 && view.layout.radius == 36)
    }
}
