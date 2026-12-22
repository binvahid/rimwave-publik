import AppKit
import Testing
@testable import Rimwave

struct TimelineTests {
    @Test func waveTravelsTowardTheHandleAndStaysInsideThePlayedArea() {
        var wave = TimelineWave()
        wave.advance(dt: 1.2, playing: true, scrubbing: false, reduceMotion: false)
        func peakX() -> Int {
            (90...195).max { a, b in
                wave.heights(x: CGFloat(a), length: 292, width: 292).front <
                wave.heights(x: CGFloat(b), length: 292, width: 292).front
            }!
        }
        let first = peakX()
        wave.advance(dt: 0.2, playing: true, scrubbing: false, reduceMotion: false)
        #expect(peakX() > first)
        for length: CGFloat in [0, 0.5, 3, 20, 116, 292] {
            for x in [-1, 0, length, length + 1] {
                let h = wave.heights(x: x, length: length, width: 292)
                #expect(h.front == 0 && h.back == 0)
            }
            let h = wave.heights(x: length / 2, length: length, width: 292)
            if length < 4 { #expect(h.front == 0 && h.back == 0) }
            if length > 100 { #expect(h.front > 0 && h.back > 0) }
        }
    }

    @Test func pauseSettlesAndScrubbingOrReducedMotionImmediatelyFlattenBothLayers() {
        var wave = TimelineWave()
        wave.advance(dt: 0.6, playing: true, scrubbing: false, reduceMotion: false)
        let playingPhase = wave.phase
        wave.advance(dt: 0.05, playing: false, scrubbing: false, reduceMotion: false)
        #expect(wave.strength.value > 0 && wave.strength.value < 1)
        wave.advance(dt: 0.9, playing: false, scrubbing: false, reduceMotion: false)
        #expect(wave.phase == playingPhase && wave.strength.value == 0)
        for dragging in [false, true] {
            wave.advance(dt: 0.5, playing: true, scrubbing: false, reduceMotion: false)
            let phase = wave.phase
            wave.advance(dt: 0.016, playing: true, scrubbing: dragging, reduceMotion: !dragging)
            let h = wave.heights(x: 120, length: 221, width: 292)
            #expect(wave.phase == phase && h.front == 0 && h.back == 0)
        }
    }

    @Test func handleRespondsToHoverAndStaysEnlargedThroughoutDrag() {
        var wave = TimelineWave()
        wave.advance(dt: 0.045, playing: true, scrubbing: false, reduceMotion: false, hovering: true)
        #expect(wave.focus.value > 0 && wave.focus.value < 1)
        wave.advance(dt: 0.5, playing: true, scrubbing: true, reduceMotion: false)
        #expect(wave.focus.settled(at: 1) && wave.strength.value == 0)
        wave.advance(dt: 0.5, playing: true, scrubbing: false, reduceMotion: false)
        #expect(wave.focus.settled(at: 0) && wave.strength.value > 0.99)
        wave.advance(dt: 0, playing: true, scrubbing: false, reduceMotion: true, hovering: true)
        #expect(wave.focus.settled(at: 1) && wave.strength.value == 0)
    }

    @Test func audioChangesHeightWithoutChangingTravelOrRequiringCapture() {
        let bass = SIMD8<Float>(1, 0, 0, 0, 0, 0, 0, 0)
        func sample(_ hz: Int, _ levels: SIMD8<Float>) -> (front: CGFloat, back: CGFloat) {
            var wave = TimelineWave()
            for _ in 0..<hz {
                wave.advance(dt: 1 / CGFloat(hz), playing: true, scrubbing: false,
                             reduceMotion: false, levels: levels)
            }
            return wave.heights(x: 132, length: 260, width: 292)
        }
        let fallback = sample(60, .zero)
        let normal = sample(60, bass)
        let fast = sample(120, bass)
        #expect(fallback.front > 0 && fallback.back > 0)
        #expect(normal.front > fallback.front && normal.back > fallback.back)
        #expect(abs(fast.front - normal.front) < 0.001)
        #expect(abs(fast.back - normal.back) < 0.001)
    }

    @Test @MainActor func artworkChoosesDifferentAccentsAndHandlesMissingArt() {
        let warm = TimelinePalette(artwork: Artwork.cover(0)).accent
        let cool = TimelinePalette(artwork: Artwork.cover(1)).accent
        #expect(warm.redComponent > warm.blueComponent)
        #expect(cool.blueComponent > cool.redComponent)
        let neutral = TimelinePalette(artwork: nil).accent.usingColorSpace(.sRGB)!
        #expect(neutral.saturationComponent < 0.01)
    }

    @Test func redrawRegionClearsArtworkAndButtonsAndTheFullTrackCanSeek() {
        let notch = NotchGeometry(centerX: 735, topY: 956, width: 179, height: 32, hasNotch: true)
        var motion = Motion(), state = Interaction()
        state.setExpanded(true)
        motion.advance(state, dt: 1.2)
        let layout = Layout(notch, motion: motion)
        #expect(layout.artwork.maxY < layout.timelineBounds.minY)
        #expect(layout.timelineBounds.maxY < layout.rowY - 18)
        for x in [layout.timeline.minX, layout.timeline.midX, layout.timeline.maxX] {
            #expect(layout.control(at: CGPoint(x: x, y: layout.timeline.midY)) == .timeline)
        }
    }
}
