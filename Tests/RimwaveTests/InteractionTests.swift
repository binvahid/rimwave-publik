import AppKit
import Testing
@testable import Rimwave

struct InteractionTests {
    @Test func hoverNeedsContinuousDwellAndLeavingHasAGracePeriod() {
        var state = Interaction()
        state.pointer(inside: true, now: 0)
        #expect(state.peeking)
        state.pointer(inside: false, now: 0.1)
        state.advance(now: 0.2)
        #expect(!state.expanded && !state.waiting)

        state.pointer(inside: true, now: 1)
        state.pointer(inside: true, now: 1.12)
        state.advance(now: 1.17)
        #expect(state.peeking)
        state.advance(now: 1.19)
        #expect(state.expanded && !state.peeking)

        state.pointer(inside: false, now: 2)
        state.advance(now: 2.21)
        #expect(state.expanded)
        state.pointer(inside: true, now: 2.21)
        state.advance(now: 3)
        #expect(state.expanded && !state.waiting)
        state.pointer(inside: false, now: 3)
        state.advance(now: 3.23)
        #expect(!state.expanded)
    }

    @Test func manualCollapseCancelsHoverUntilReentry() {
        var state = Interaction()
        state.pointer(inside: true, now: 0)
        state.setExpanded(true)
        state.setExpanded(false)
        state.pointer(inside: true, now: 0.1)
        state.advance(now: 1)
        #expect(!state.peeking && !state.expanded)
        state.pointer(inside: false, now: 2)
        state.pointer(inside: true, now: 3)
        state.advance(now: 4)
        #expect(state.expanded)
    }

    @Test func previewTemporarilyShowsHiddenActivityAndCanBeTakenOver() {
        var state = Interaction()
        state.showActivity = false
        state.hoverEnabled = false
        state.preview(now: 0)
        state.advance(now: 1.99)
        #expect(state.expanded && state.visibleActivity)
        state.advance(now: 2)
        #expect(!state.expanded && !state.visibleActivity)

        state.preview(now: 3)
        state.pointer(inside: true, now: 4)
        state.advance(now: 6)
        #expect(state.expanded && !state.waiting)
        state.pointer(inside: false, now: 7)
        state.advance(now: 8)
        state.pointer(inside: true, now: 9)
        state.advance(now: 10)
        #expect(!state.expanded)
    }
}

struct MotionTests {
    @Test(arguments: [60, 120])
    func expansionIsConsistentAcrossRefreshRates(hz: Int) {
        var spring = Spring()
        let dt = 1 / CGFloat(hz)
        var peak: CGFloat = 0
        for frame in 1...hz {
            spring.move(to: 1, dt: dt)
            peak = max(peak, spring.value)
            if frame == hz / 10 { #expect(spring.value > 0.5 && spring.value < 0.7) }
        }
        #expect(peak > 1 && peak < 1.04)
        #expect(spring.settled(at: 1))
    }

    @Test func reversingPreservesMomentumAndSettles() {
        var spring = Spring()
        spring.move(to: 1, dt: 0.1)
        let before = spring.value
        spring.move(to: 0, dt: 1 / 120)
        #expect(spring.value > before && spring.value - before < 0.06)
        spring.move(to: 0, dt: 0.1)
        #expect(spring.velocity < 0 && spring.value < before)
        spring.move(to: 0, dt: 0.7)
        #expect(spring.settled(at: 0))
    }

    @Test func reduceMotionFinishesInterruptedAnimationsImmediately() {
        var state = Interaction()
        var motion = Motion()
        state.pointer(inside: true, now: 0)
        motion.advance(state, dt: 0.05, pressing: true)
        motion.changeTrack()
        state.setExpanded(true)
        motion.advance(state, dt: 0, playing: false, reduceMotion: true)
        #expect(motion.open.settled(at: 1) && motion.activity.settled(at: 1))
        #expect(motion.peek.settled(at: 0) && motion.pressed.settled(at: 0))
        #expect(motion.track.settled(at: 1) && motion.playback.settled(at: 0))
        #expect(!motion.moving)
    }
}

struct LayoutTests {
    @Test(arguments: [true, false])
    func contentAndHitTargetsFollowTheSilhouette(attached: Bool) {
        let notch = NotchGeometry(centerX: 756, topY: 982, width: 180, height: 32, hasNotch: attached)
        let panel = CGRect(origin: .zero, size: Layout.panelSize(for: notch))
        var state = Interaction()
        var motion = Motion()
        motion.advance(state, dt: 0, reduceMotion: true)
        let compact = Layout(notch, motion: motion)
        #expect(compact.body.midX == panel.midX)
        #expect(compact.artwork.midY == compact.waveform.y)
        #expect(compact.control(at: compact.center(for: .playback)) == .body)
        if attached {
            #expect(compact.artwork.maxX <= panel.midX - notch.width / 2)
            #expect(compact.waveform.x - 9 >= panel.midX + notch.width / 2)
        }

        state.setExpanded(true)
        motion.advance(state, dt: 0, reduceMotion: true)
        let open = Layout(notch, motion: motion)
        #expect(open.body.minY == compact.body.minY)
        #expect(open.body.midX == panel.midX)
        #expect(panel.contains(open.silhouette.boundingBoxOfPath))
        #expect(open.body.contains(open.artwork))
        #expect(open.artwork.maxY < open.timeline.minY && open.timeline.maxY < open.rowY)
        #expect(open.control(at: CGPoint(x: open.timeline.midX, y: open.timeline.midY)) == .timeline)
        for button in Control.row {
            let point = open.center(for: button)
            #expect(open.silhouette.contains(point))
            #expect(open.control(at: point) == button)
        }
    }

    @Test func pressingBareNotchCannotExposeCameraEdges() {
        let notch = NotchGeometry(centerX: 756, topY: 982, width: 180, height: 32, hasNotch: true)
        var state = Interaction()
        state.showActivity = false
        var motion = Motion()
        motion.advance(state, dt: 0, pressing: true, reduceMotion: true)
        let body = Layout(notch, motion: motion).body
        #expect(body.midX == Layout.panelSize(for: notch).width / 2)
        #expect(body.width >= notch.width && body.height >= notch.height)
    }
}

struct PlaybackStateTests {
    @Test func skippingWrapsAndStarsBelongToTracks() {
        var player = PlaybackState()
        player.toggleStar()
        player.skip(-1)
        #expect(player.index == PlaybackState.tracks.count - 1)
        #expect(!player.starred && player.elapsed == 0)
        player.skip(1)
        #expect(player.index == 0 && player.starred)
        player.toggleStar()
        #expect(!player.starred)
    }

    @Test func scrubbingClampsAndPausedPlaybackDoesNotAdvance() {
        var player = PlaybackState()
        player.playing = false
        player.seek(-0.1)
        #expect(player.progress == 0)
        player.seek(0.5)
        player.advance(dt: 3)
        #expect(player.progress == 0.5)
        player.seek(1.1)
        #expect(player.progress == 1)
        player.playing = true
        player.advance(dt: 0.1)
        #expect(player.index == 1 && player.elapsed == 0)
    }
}
