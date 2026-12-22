import AppKit
import Testing
@testable import Rimwave

@MainActor
struct RimwaveSurfaceTests {
    private let notch = NotchGeometry(centerX: 735, topY: 956, width: 180, height: 34, hasNotch: true)

    // Compare the actual images retained by Core Animation between display ticks.
    private func images(_ surface: RimwaveSurface) -> [AnyObject] {
        surface.root.sublayers?.filter { !$0.masksToBounds }.compactMap { $0.contents as AnyObject? } ?? []
    }

    private func bars(_ surface: RimwaveSurface) -> [CALayer] {
        surface.root.sublayers?.filter { !$0.isHidden && $0.masksToBounds } ?? []
    }

    @Test(arguments: [false, true])
    func videoPaintsTheCriticalPercentageInTheNotchAndVitals(expanded: Bool) throws {
        let surface = RimwaveSurface()
        let json = #"{"bundleIdentifier":"com.google.Chrome","playing":true,"title":"Clip","mediaType":2}"#
        var player = PlaybackState(isLive: true)
        player.receive(try #require(MediaItem(JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8)))),
                       scrubbing: false)
        #expect(player.live?.isVideo == true)
        var state = Interaction(), motion = Motion()
        state.showActivity = false
        state.setExpanded(expanded)
        let buds = EarbudsState(name: "Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: nil)
        motion.hud.show(.init(lowBatteryOf: buds, warning: .init(side: .left, percent: 5)), now: 0)
        motion.advance(state, dt: 1.2, playing: false, now: 1.2, showingVitals: expanded)
        surface.update(layout: Layout(notch, motion: motion), motion: motion, player: player,
                       levels: .zero, previous: nil, hover: nil, pressed: nil,
                       scale: 1, redraw: true, advancing: true)
        // Inspect the retained backdrop itself. A HUD may have an accessible
        // label even when the layer contains no visible warning.
        let backdrop = try #require(images(surface).first) as! CGImage
        let bitmap = NSBitmapImageRep(cgImage: backdrop)
        var redPixels = 0
        for y in 0..<backdrop.height {
            for x in (backdrop.width / 2)..<backdrop.width {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.alphaComponent > 0.5, color.redComponent > 0.6,
                   color.greenComponent < 0.5, color.blueComponent < 0.5 {
                    redPixels += 1
                }
            }
        }
        #expect(redPixels > 8)
    }

    @Test func steadyPlaybackKeepsTheBackdropAndTicksTheClockOncePerSecond() throws {
        let surface = RimwaveSurface()
        var state = Interaction(), motion = Motion(), player = PlaybackState()
        state.setExpanded(true)
        motion.advance(state, dt: 1.2)
        let layout = Layout(notch, motion: motion)
        func tick(_ level: Float, redraw: Bool = false) -> [AnyObject] {
            surface.update(layout: layout, motion: motion, player: player, levels: .init(repeating: level),
                           previous: nil, hover: nil, pressed: nil, scale: 2, redraw: redraw, advancing: true)
            return images(surface)
        }
        let a = tick(0.4, redraw: true)
        let meter = bars(surface)
        try #require(meter.count == 5)
        let originalHeight = meter[0].bounds.height
        let strip = try #require(meter[0].contents as AnyObject?)
        let originalSwatch = meter[0].contentsRect
        player.advance(dt: 1 / 60)
        let b = tick(0.7)
        #expect(meter[0].bounds.height > originalHeight)
        #expect(meter[2].position == layout.waveform)
        #expect(meter[0].contentsRect != originalSwatch)
        #expect(meter.allSatisfy { $0.contents as AnyObject? === strip && $0.animationKeys() == nil })
        player.advance(dt: 1)
        let c = tick(0.7)
        try #require(a.count == 3 && b.count == 3 && c.count == 3)
        #expect(a[0] === b[0] && b[0] === c[0])
        #expect(a[1] !== b[1] && b[1] !== c[1])
        #expect(a[2] === b[2] && b[2] !== c[2])
        #expect(surface.root.sublayers?.allSatisfy { $0.contentsScale == 2 } == true)
    }

    @Test func meterTintsShareOneStripWithoutRoundingHeights() throws {
        let palette = TimelinePalette(artwork: Artwork.cover(1))
        let strip = try #require(palette.meterStrip)
        #expect(strip.width == palette.meterColors.count && strip.height == 1)
        let bars = (0..<5).map { _ in CALayer() }
        let initial = SIMD8<Float>(0, 0.1, 0.4998, 0.8, 1, 0, 0, 0)
        MeterBar.update(bars, levels: initial, previous: nil)
        #expect(bars[0].contentsRect.minX == 0)
        #expect(bars[4].contentsRect.maxX == 1)
        let oldHeight = bars[2].bounds.height
        let oldTint = bars[2].contentsRect
        var next = initial
        next[2] -= 0.0001
        MeterBar.update(bars, levels: next, previous: initial)
        #expect(bars[2].bounds.height < oldHeight)
        #expect(bars[2].contentsRect == oldTint)
    }

    @Test func movingContourAndHUDLeaveNoOldPlayerLayers() {
        let surface = RimwaveSurface()
        var state = Interaction(), motion = Motion()
        func tick(_ dt: Double) -> Int {
            motion.advance(state, dt: dt, now: 0)
            surface.update(layout: Layout(notch, motion: motion), motion: motion, player: PlaybackState(),
                           levels: .zero, previous: nil, hover: nil, pressed: nil,
                           scale: 1, redraw: true, advancing: true)
            return images(surface).count
        }
        #expect(tick(1.2) == 1)
        #expect(bars(surface).count == 5)
        state.setExpanded(true)
        #expect(tick(0.08) == 1)
        #expect(bars(surface).isEmpty)
        #expect(tick(1.2) == 3)
        #expect(bars(surface).count == 5)
        motion.hud.show(.sound, level: 0.6, now: 0)
        #expect(tick(1.2) == 1)
        #expect(bars(surface).count == 5)
        state.setExpanded(false)
        #expect(tick(1.2) == 1)
        #expect(bars(surface).isEmpty)
        #expect(surface.root.shadowOpacity == 0)
    }
}
