import AppKit

/// Shared geometry keeps the live layer and the spring animation aligned.
struct MeterBar {
    static let radius: CGFloat = 1.04
    let height: CGFloat
    let tint: Int

    init(level: Float, playback: CGFloat = 1) {
        let pulse = CGFloat(level).unit * playback.unit
        height = 2.1 + 15.5 * pulse
        tint = Int((pulse * 255).rounded())
    }

    static func position(at center: CGPoint, index: Int) -> CGPoint {
        CGPoint(x: center.x + CGFloat(index - 2) * 3.95, y: center.y)
    }

    var bounds: CGRect { CGRect(x: 0, y: 0, width: 2 * Self.radius, height: height) }

    var swatch: CGRect { CGRect(x: CGFloat(tint) / 256, y: 0, width: 1.0 / 256, height: 1) }

    func frame(at center: CGPoint, index: Int) -> CGRect {
        let p = Self.position(at: center, index: index)
        return bounds.offsetBy(dx: p.x - Self.radius, dy: p.y - height / 2)
    }
}

/// Draws in a flipped AppKit graphics context, shared by the live view and previews.
@MainActor
final class Renderer {
    enum Pass {
        case preview       // Single image, including the shadow.
        case transition    // Composite everything inside the moving contour.
        case background    // The meter and timeline have their own layers.
    }

    private lazy var covers = PlaybackState.tracks.indices.map { Artwork.cover($0) }
    private var symbols: [String: NSImage] = [:]
    private var lastSource: (id: String, icon: NSImage?)?
    private weak var tintedArtwork: NSImage?
    private let neutral = TimelinePalette(artwork: nil)
    private var cachedPalette: TimelinePalette?
    private let singleLine: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    func draw(layout: Layout, motion: Motion, player: PlaybackState, levels: SIMD8<Float>,
              previous: Int? = nil, hover: Control? = nil, pressed: Control? = nil,
              pass: Pass = .preview, vitals: SystemVitals = SystemVitals(), battery: BatteryState? = nil) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let path = layout.silhouette
        let t = layout.expansion.unit
        ctx.saveGState()
        if pass == .preview && (t > 0 || !layout.attached) {
            ctx.setShadow(offset: CGSize(width: 0, height: -12 * t), blur: 6 + 35 * t,
                          color: CGColor(gray: 0, alpha: 0.14 + 0.36 * t))
        }
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.clip()
        let hud = motion.hud
        let inline = t.fade(from: 0.72, to: 1) * hud.presence.value.unit
        let page = layout.vitalsAmount
        let video = player.live?.isVideo == true
        let empty = player.isLive && player.live == nil
        let outer = layout.hudAmount.fade(from: 0.48, to: 0.98)
        if outer > 0 { drawHUD(hud, layout: layout, compact: true, alpha: outer, context: ctx) }
        if t > 0.85 {
            drawPageButton(layout, video: video, alpha: t.fade(from: 0.85, to: 1), hover: hover, pressed: pressed)
        }
        if page > 0 {
            drawVitals(vitals, battery: battery, layout: layout, alpha: page, inline: inline, context: ctx)
        }
        if inline > 0 {
            drawHUD(hud, layout: layout, compact: false, alpha: inline.fade(from: 0.38, to: 1), context: ctx)
        }
        // Keep video artwork out of the camera wings as Vitals opens and closes.
        let media = video ? t.fade(from: 0.91, to: 1) : max(t, motion.activity.value.fade(from: 0.32, to: 0.97))
        let visible = media
            * (1 - layout.hudAmount.fade(from: 0, to: 0.46)) * (1 - page)
        guard visible > 0 else { return }
        let buttons = t.fade(from: 0.68, to: 1) * (1 - page)
        if empty {
            if buttons > 0 {
                idle(layout, alpha: buttons * (1 - inline.fade(from: 0, to: 0.38)))
                controls(layout, player: player, alpha: buttons, hover: hover, pressed: pressed,
                         compression: motion.pressed.value, context: ctx)
            }
            return
        }
        if pass != .background {
            let palette = palette(for: player)
            wave(layout.waveform, palette: palette, levels: levels, motion: motion,
                 alpha: visible, context: ctx)
            let progress = t.fade(from: 0.58, to: 0.96) * (1 - inline.fade(from: 0, to: 0.38)) * (1 - page)
            if progress > 0 {
                drawTrack(layout.timeline, progress: player.track.duration > 0 ? player.progress : nil,
                          wave: motion.timelineWave, palette: palette, alpha: progress, context: ctx)
                timestamps(layout.timeline, player: player, alpha: progress)
            }
        }
        let change = motion.track.value.unit
        if let previous, change < 1 {
            metadata(layout, player: player, previous: previous, alpha: visible * (1 - change),
                     scale: 1 - 0.28 * change, context: ctx)
        }
        metadata(layout, player: player, alpha: visible * change,
                 scale: 0.76 + 0.24 * change, context: ctx)
        if buttons > 0 {
            controls(layout, player: player, alpha: buttons, hover: hover, pressed: pressed,
                     compression: motion.pressed.value, context: ctx)
        }
    }

    private func drawHUD(_ hud: HUD, layout: Layout, compact: Bool, alpha: CGFloat, context ctx: CGContext) {
        guard alpha > 0 else { return }
        let body = layout.body
        let y = compact ? body.midY : layout.timeline.midY + 54 * layout.vitalsAmount
        let left = body.minX + (compact ? 11 : 22)
        let right = body.maxX - (compact ? 13 : 22)
        if let notice = hud.notice {
            drawNotice(notice, left: left, right: right, y: y, alpha: alpha, icon: hud.icon.value,
                       gap: compact ? layout.hudCenterGap : 0, context: ctx)
            return
        }
        let showNumber = !compact || hud.percent
        let meterStart = compact ? body.midX + layout.hudCenterGap / 2 + 7 : left + 90
        let meterEnd = right - (showNumber ? 38 : 0)
        let meter = CGRect(x: meterStart, y: y - 2.75, width: max(1, meterEnd - meterStart), height: 5.5)
        let iconScale = (0.82 + 0.18 * hud.icon.value) * (0.90 + 0.10 * alpha)
        if let icon = symbol(hud.symbol, size: 13, weight: .semibold) {
            let scale = iconScale * min(20 / icon.size.width, 17 / icon.size.height)
            drawImage(icon, center: CGPoint(x: left + 10, y: y),
                      size: CGSize(width: icon.size.width * scale, height: icon.size.height * scale),
                      alpha: alpha)
        }
        text(hud.text, x: left + 26, y: y, alpha: alpha, size: 12.5, weight: .medium)
        if showNumber {
            text(hud.percentage, x: right - 13, y: y, alpha: alpha * 0.85, size: 11,
                 weight: .medium, centered: true)
        }
        ctx.saveGState()
        let radius = meter.height / 2
        ctx.addPath(CGPath(roundedRect: meter, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        ctx.setFillColor(CGColor(gray: 0.23, alpha: alpha))
        ctx.fill(meter)
        let width = meter.width * hud.fill.value.unit
        if width > 0 {
            ctx.setFillColor(CGColor(gray: 1, alpha: alpha))
            let fill = CGRect(x: meter.minX, y: meter.minY, width: width, height: meter.height)
            ctx.addPath(CGPath(roundedRect: fill, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private func idle(_ layout: Layout, alpha: CGFloat) {
        let center = layout.body.midX
        let y = layout.body.maxY - 94 * layout.expansion.unit
        if let note = symbol("music.note", size: 26, weight: .medium) {
            let tile = CGRect(x: center - 22, y: y - 22, width: 44, height: 44)
            NSColor(white: 1, alpha: 0.11 * alpha).setFill()
            NSBezierPath(roundedRect: tile, xRadius: 11, yRadius: 11).fill()
            drawImage(note, center: CGPoint(x: center, y: y), size: note.size, alpha: alpha * 0.78)
        }
        text("Nothing Playing", x: center, y: y + 40, alpha: alpha, size: 14, weight: .medium, centered: true)
        text("Start playing music", x: center, y: y + 58, alpha: 0.56 * alpha,
             size: 12.5, weight: .regular, centered: true)
    }

    private func metadata(_ layout: Layout, player: PlaybackState, previous: Int? = nil,
                          alpha: CGFloat, scale: CGFloat, context ctx: CGContext) {
        let image: NSImage?
        let title: String, subtitle: String
        if player.isLive {
            guard let item = previous == nil ? player.live : player.previousLive else { return }
            image = item.artwork
            title = item.title
            subtitle = item.subtitle.isEmpty ? item.sourceName : item.subtitle
        } else {
            let index = previous ?? player.index
            guard PlaybackState.tracks.indices.contains(index) else { return }
            image = covers[index]
            title = PlaybackState.tracks[index].title
            subtitle = PlaybackState.tracks[index].artist
        }
        let art = layout.artwork
        let inset = art.width * (1 - scale) / 2
        let rect = art.insetBy(dx: inset, dy: inset)
        let radius = rect.width * 0.235
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        ctx.interpolationQuality = .high
        if let image, image.size.width > 0, image.size.height > 0 {
            // Crop video thumbnails to a square without stretching them.
            let side = min(image.size.width, image.size.height)
            let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2,
                              width: side, height: side)
            image.draw(in: rect, from: crop, operation: .sourceOver, fraction: alpha,
                       respectFlipped: true, hints: nil)
        } else if let fallback = symbol("music.note.square.fill", size: 25, weight: .regular) {
            drawImage(fallback, center: CGPoint(x: rect.midX, y: rect.midY), size: rect.size, alpha: alpha * 0.8)
        }
        ctx.restoreGState()
        let opacity = alpha * layout.expansion.fade(from: 0.56, to: 0.95)
        if opacity > 0 {
            let x = art.maxX + 16 + (1 - scale) * 30
            let width = max(0, layout.waveform.x - x - 22)
            text(title, x: x, y: layout.titleY, alpha: opacity, size: 13.5, weight: .medium, maxWidth: width)
            text(subtitle, x: x, y: layout.titleY + 16, alpha: opacity * 0.56, size: 13,
                 weight: .regular, maxWidth: width)
        }
    }

    func sourceIcon(for item: MediaItem) -> NSImage? {
        if let lastSource, lastSource.id == item.bundleID { return lastSource.icon }
        let app = MediaItem.runningApp(for: item.bundleID, pid: item.processID)
        let icon = app?.icon ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        lastSource = (item.bundleID, icon)
        return icon
    }

    func palette(for player: PlaybackState) -> TimelinePalette {
        let artwork = player.isLive ? player.live?.artwork : covers[player.index]
        guard let artwork else { return neutral }
        if artwork === tintedArtwork, let cachedPalette { return cachedPalette }
        let palette = TimelinePalette(artwork: artwork)
        tintedArtwork = artwork
        cachedPalette = palette
        return palette
    }

    private func wave(_ center: CGPoint, palette: TimelinePalette, levels: SIMD8<Float>, motion: Motion,
                      alpha: CGFloat, context ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(alpha)
        for i in 0..<5 {
            let bar = MeterBar(level: levels[i], playback: motion.playback.value)
            ctx.setFillColor(palette.meterColors[bar.tint])
            ctx.addPath(CGPath(roundedRect: bar.frame(at: center, index: i), cornerWidth: MeterBar.radius,
                               cornerHeight: MeterBar.radius, transform: nil))
            ctx.fillPath()
        }
    }

    func timestamps(_ bar: CGRect, player: PlaybackState, alpha: CGFloat) {
        let duration = player.track.duration
        let known = duration.isFinite && duration > 0
        let elapsed = timestamp(player.elapsed)
        let total = known ? timestamp(duration) : "–:––"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(white: 1, alpha: 0.6 * alpha)
        ]
        let y = bar.midY + 9
        elapsed.draw(at: CGPoint(x: bar.minX - 2, y: y), withAttributes: attributes)
        let right = bar.maxX + 2 - total.size(withAttributes: attributes).width
        total.draw(at: CGPoint(x: right, y: y), withAttributes: attributes)
    }

    private func timestamp(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval < 3600000 else { return "–:––" }
        let seconds = Int(max(0, interval))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func text(_ value: String, x: CGFloat, y: CGFloat, alpha: CGFloat, size: CGFloat,
              weight: NSFont.Weight, centered: Bool = false, maxWidth: CGFloat? = nil, color: NSColor = .white) {
        let font: NSFont = centered ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
                                    : .systemFont(ofSize: size, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: singleLine,
            .foregroundColor: color.withAlphaComponent(alpha)]
        let dimensions = value.size(withAttributes: attrs)
        let rect = CGRect(x: x - (centered ? dimensions.width / 2 : 0), y: y - dimensions.height / 2,
                          width: maxWidth ?? ceil(dimensions.width), height: dimensions.height)
        value.draw(in: rect, withAttributes: attrs)
    }

    func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        let key = "\(name).\(size).\(weight.rawValue)"
        if let cached = symbols[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(.init(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        symbols[key] = image
        return image
    }

    func drawImage(_ image: NSImage, center: CGPoint, size: CGSize, alpha: CGFloat) {
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                          width: size.width, height: size.height)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
    }

    private func controls(_ layout: Layout, player: PlaybackState, alpha: CGFloat, hover: Control?,
                          pressed: Control?, compression: CGFloat, context ctx: CGContext) {
        for item in Control.row {
            if player.isLive && player.live == nil && item != .options { continue }
            let p = layout.center(for: item)
            let isSide = item == .star || item == .options
            let enabled = item == .options || player.supports(item)
            let highlighted = enabled && (hover == item || pressed == item)
            if highlighted {
                ctx.setFillColor(CGColor(gray: 1, alpha: (pressed == item ? 0.18 : 0.10) * alpha))
                ctx.fillEllipse(in: CGRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36))
            }
            let scale = (0.8 + alpha * 0.2) * (pressed == item && enabled ? 1 - 0.18 * compression : 1)
            if item == .star, player.isLive, let live = player.live {
                if let icon = sourceIcon(for: live) ?? symbol("arrow.up.forward.app", size: 18, weight: .medium) {
                    drawImage(icon, center: p, size: CGSize(width: 24 * scale, height: 24 * scale),
                              alpha: alpha * (enabled ? 1 : 0.38))
                }
                continue
            }
            let name: String
            let size: CGFloat
            switch item {
            case .star: name = player.starred ? "star.fill" : "star"; size = 15
            case .previous: name = "backward.fill"; size = 17
            case .next: name = "forward.fill"; size = 17
            case .playback: name = player.playing ? "pause.fill" : "play.fill"; size = 21
            case .options: name = "ellipsis.circle"; size = 16
            default: continue
            }
            guard let image = symbol(name, size: size, weight: isSide ? .medium : .semibold) else { continue }
            let dim = isSide && !highlighted && !(item == .star && player.starred)
            let sizeScaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            drawImage(image, center: p, size: sizeScaled, alpha: alpha * (enabled ? (dim ? 0.52 : 1) : 0.25))
        }
    }
}
