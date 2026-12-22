import AppKit
import QuartzCore

/// The panel hosts this layer tree directly. During a spring, one image keeps
/// all the content clipped to the moving silhouette. At rest, only the meter,
/// progress strip and clock can change without an interaction or a new track.
@MainActor
final class RimwaveSurface {
    let root = CALayer()
    private let backdrop = CALayer()
    private let bars = (0..<5).map { _ in CALayer() }
    private let track = CALayer()
    private let clock = CALayer()
    private let renderer = Renderer()
    var vitals = SystemVitals()
    var battery: BatteryState?
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastSecond: TimeInterval?
    private var lastLevels: SIMD8<Float>?

    init() {
        root.isGeometryFlipped = true
        for layer in [backdrop, track, clock] {
            root.addSublayer(layer)
        }
        for bar in bars {
            bar.cornerRadius = MeterBar.radius
            bar.masksToBounds = true
            bar.magnificationFilter = .nearest
            bar.isHidden = true
            root.addSublayer(bar)
        }
    }

    var canAnimateMeter: Bool {
        lastLevels != nil && bars.first?.isHidden == false && bars.first?.contents != nil
    }

    func startAnimatedMeter(now: TimeInterval) {
        AnimatedMeter.start(bars, now: now)
    }

    func stopAnimatedMeter() {
        AnimatedMeter.stop(bars)
        lastLevels = nil
    }

    func compactClock(screen: NSScreen, meter: LevelMeter, wave: TimelineWave,
                      now: TimeInterval, mode: WaveformMode) -> CompactMeterClock? {
        guard mode.usesAudio, canAnimateMeter, let lastLevels else { return nil }
        return CompactMeterClock(screen: screen, bars: bars, meter: meter,
                                 levels: lastLevels, wave: wave, now: now, mode: mode)
    }

    func prepareExpansion(for item: MediaItem) {
        // Resolve the application icon while the meter owns the display clock,
        // before the first frame that reveals the transport controls.
        _ = renderer.sourceIcon(for: item)
    }

    func clear() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.shadowOpacity = 0
        root.shadowPath = nil
        for layer in root.sublayers ?? [] {
            layer.contents = nil
            layer.backgroundColor = nil
        }
        for bar in bars { bar.isHidden = true }
        lastSecond = nil
        lastLevels = nil
        CATransaction.commit()
    }

    func update(layout: Layout, motion: Motion, player: PlaybackState, levels: SIMD8<Float>,
                previous: Int?, hover: Control?, pressed: Control?, scale: CGFloat,
                redraw: Bool, advancing: Bool) {
        let separate = !motion.moving && motion.activity.value == 1 && layout.vitalsAmount == 0
            && layout.hudAmount == 0 && (!player.isLive || player.live != nil)
        let timeline = separate && layout.expansion == 1 && !motion.hud.visible
        let second = floor(player.elapsed)
        let drawMeter = separate && (redraw || levels != lastLevels)
        let drawTrack = timeline && (redraw || (advancing && player.track.duration > 0))
        let drawClock = timeline && (redraw || second != lastSecond)
        guard redraw || drawMeter || drawTrack || drawClock else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if redraw {
            let path = layout.silhouette
            let t = layout.expansion.unit
            let shadow = t > 0 || !layout.attached
            root.shadowPath = shadow ? path : nil
            root.shadowOpacity = shadow ? Float(0.14 + 0.36 * t) : 0
            root.shadowRadius = (6 + 35 * t) / 2
            root.shadowOffset = CGSize(width: 0, height: 12 * t)
            paint(backdrop, rect: path.boundingBoxOfPath, scale: scale, appKit: true) { _ in
                renderer.draw(layout: layout, motion: motion, player: player, levels: levels,
                              previous: previous, hover: hover, pressed: pressed,
                              pass: separate ? .background : .transition, vitals: vitals, battery: battery)
            }
            for bar in bars {
                bar.isHidden = !separate
                bar.contentsScale = scale
            }
            if !timeline {
                track.contents = nil
                clock.contents = nil
                lastSecond = nil
            }
        }

        if drawMeter {
            if redraw {
                let palette = renderer.palette(for: player)
                for (i, layer) in bars.enumerated() {
                    layer.position = MeterBar.position(at: layout.waveform, index: i)
                    layer.contents = palette.meterStrip
                    layer.backgroundColor = palette.meterStrip == nil ? palette.accent.cgColor : nil
                }
            }
            MeterBar.update(bars, levels: levels, previous: redraw ? nil : lastLevels)
            lastLevels = levels
        }
        if drawTrack {
            paint(track, rect: layout.timelineBounds, scale: scale) { context in
                renderer.drawTrack(layout.timeline, progress: player.track.duration > 0 ? player.progress : nil,
                                   wave: motion.timelineWave, palette: renderer.palette(for: player),
                                   alpha: 1, context: context)
            }
        }
        if drawClock {
            let bar = layout.timeline
            let rect = CGRect(x: bar.minX - 4, y: bar.midY + 7, width: bar.width + 8, height: 18)
            paint(clock, rect: rect, scale: scale, appKit: true) { _ in
                renderer.timestamps(bar, player: player, alpha: 1)
            }
            lastSecond = second
        }
    }

    /// Draw at native display resolution, using the same panel coordinates as
    /// the hit tests. Only text and image drawing require an AppKit context.
    private func paint(_ layer: CALayer, rect: CGRect, scale: CGFloat, appKit: Bool = false,
                       draw: (CGContext) -> Void) {
        let bounds = rect.integral
        let width = Int(ceil(bounds.width * scale)), height = Int(ceil(bounds.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        if appKit {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        }
        draw(context)
        if appKit { NSGraphicsContext.restoreGraphicsState() }
        if layer.frame != bounds { layer.frame = bounds }
        if layer.contentsScale != scale { layer.contentsScale = scale }
        layer.contents = context.makeImage()
    }
}

extension MeterBar {
    /// Called inside one transaction, either by the view or by its compact clock.
    static func update(_ bars: [CALayer], levels: SIMD8<Float>, previous: SIMD8<Float>?) {
        for (i, layer) in bars.enumerated() where previous?[i] != levels[i] {
            let bar = MeterBar(level: levels[i])
            layer.bounds = bar.bounds
            if let previous, MeterBar(level: previous[i]).tint == bar.tint { continue }
            layer.contentsRect = bar.swatch
        }
    }
}
