import AppKit

/// Sample a tiny thumbnail once per cover. A second color from the art keeps
/// the waves distinct even when the foreground and background average to gray.
struct TimelinePalette {
    let accent: NSColor
    let meterColors: [CGColor]
    let meterStrip: CGImage?
    let highlight: CGColor
    let gradient: CGGradient
    let glow: CGColor
    let shadow: CGColor
    let center: CGColor

    init(artwork: NSImage?) {
        let (base, second) = Self.colors(in: artwork)
        accent = base
        // Precompute the subtle white tint once per cover. Bar heights still
        // use the full floating-point audio level.
        meterColors = (0...255).map { step in
            let fraction = 0.15 + 0.32 * CGFloat(step) / 255
            return (base.blended(withFraction: fraction, of: .white) ?? base).cgColor
        }
        // All five bars share one row of pixels. A live bar selects a single
        // swatch without asking Core Animation to color-match it every frame.
        let strip = CGContext(data: nil, width: meterColors.count, height: 1, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                  | CGBitmapInfo.byteOrder32Little.rawValue)
        if let strip {
            for (index, color) in meterColors.enumerated() {
                strip.setFillColor(color)
                strip.fill(CGRect(x: index, y: 0, width: 1, height: 1))
            }
        }
        meterStrip = strip?.makeImage()
        let light = second.blended(withFraction: 0.6, of: .white) ?? second
        let rim = base.blended(withFraction: 0.55, of: .white) ?? base
        let colors = [base.cgColor, second.cgColor, light.cgColor, second.cgColor, base.cgColor]
        gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors as CFArray, locations: nil)!
        highlight = rim.cgColor
        glow = base.withAlphaComponent(0.55).cgColor
        shadow = base.withAlphaComponent(0.72).cgColor
        center = (base.blended(withFraction: 0.65, of: .black) ?? .black).cgColor
    }

    private static func colors(in artwork: NSImage?) -> (NSColor, NSColor) {
        let neutral = (NSColor(white: 0.76, alpha: 1), NSColor(white: 0.94, alpha: 1))
        let side = 10
        guard let image = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 4 * side, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { return neutral }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var weights = [CGFloat](repeating: 0, count: 24)
        for y in 0..<side {
            for x in 0..<side {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      c.saturationComponent > 0.12 else { continue }
                let bin = Int((c.hueComponent * CGFloat(weights.count)).rounded()) % weights.count
                weights[bin] += c.saturationComponent * c.brightnessComponent * c.alphaComponent
            }
        }
        guard let main = weights.indices.max(by: { weights[$0] < weights[$1] }),
              weights[main] > 0.25 else { return neutral }
        let hue = CGFloat(main) / CGFloat(weights.count)
        let primary = NSColor(hue: hue, saturation: 0.74, brightness: 1, alpha: 1)
        // Prefer a distinct hue for the high notes of the gradient.
        for i in weights.indices {
            let distance = abs(main - i)
            if min(distance, weights.count - distance) < 2 { weights[i] = 0 }
        }
        let next = weights.indices.max(by: { weights[$0] < weights[$1] }) ?? main
        let otherHue = weights[next] > 0.25 ? CGFloat(next) / CGFloat(weights.count) : hue
        return (primary, NSColor(hue: otherHue, saturation: 0.50, brightness: 1, alpha: 1))
    }
}

extension Renderer {
    /// The playhead always sits on the center line. Only the top edge of the
    /// played area moves, leaving a straight lower edge and unplayed track.
    func drawTrack(_ bar: CGRect, progress: CGFloat?, wave: TimelineWave, palette: TimelinePalette,
                   alpha: CGFloat, context ctx: CGContext) {
        // Include the tallest crests, focus handle and their soft shadows.
        guard alpha > 0, ctx.boundingBoxOfClipPath.intersects(bar.insetBy(dx: -24, dy: -24)) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(alpha)
        let focus = wave.focus.value.unit
        let radius = bar.height / 2 + 0.5 * focus
        let y = bar.midY
        ctx.setLineCap(.round)
        ctx.setLineWidth(2 * radius)
        ctx.setStrokeColor(CGColor(gray: 0.28, alpha: 1))
        ctx.move(to: CGPoint(x: bar.minX, y: y))
        ctx.addLine(to: CGPoint(x: bar.maxX, y: y))
        ctx.strokePath()

        guard let progress else { return }
        let length = progress.unit * bar.width
        let head = bar.minX + length
        if length > 0 {
            let front = CGMutablePath()
            let start = CGPoint(x: bar.minX, y: y - radius)
            let end = CGPoint(x: head, y: start.y)
            func finish(_ path: CGMutablePath) {
                path.addLine(to: end)
                path.addLine(to: CGPoint(x: head, y: y + radius))
                path.addArc(center: CGPoint(x: bar.minX, y: y), radius: radius,
                            startAngle: .pi / 2, endAngle: 1.5 * .pi, clockwise: false)
                path.closeSubpath()
            }
            front.move(to: start)
            if wave.strength.value > 0 {
                // The glow covers the union of both filled waves. Trace only
                // its outer edge and retain the exact crossing of each pair
                // of segments so the renderer can skip all interior edges.
                let outline = CGMutablePath()
                outline.move(to: start)
                var prior = (front: CGFloat.zero, back: CGFloat.zero)
                for x in stride(from: CGFloat(1), to: length, by: 1) {
                    let h = wave.heights(x: x, length: length, width: bar.width)
                    front.addLine(to: CGPoint(x: start.x + x, y: start.y - h.front))
                    let a = prior.front - prior.back
                    let b = h.front - h.back
                    if a * b < 0 {
                        let fraction = a / (a - b)
                        let height = prior.front + fraction * (h.front - prior.front)
                        outline.addLine(to: CGPoint(x: start.x + x - 1 + fraction, y: start.y - height))
                    }
                    outline.addLine(to: CGPoint(x: start.x + x, y: start.y - max(h.front, h.back)))
                    prior = h
                }
                finish(outline)
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 6, color: palette.shadow)
                ctx.setFillColor(palette.glow)
                ctx.addPath(outline)
                ctx.fillPath()
                ctx.restoreGState()
            }
            finish(front)
            ctx.saveGState()
            ctx.addPath(front)
            ctx.clip()
            ctx.drawLinearGradient(palette.gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }
        let r: CGFloat = 5.75 + 1.5 * focus
        let thumb = CGRect(x: head - r, y: y - r, width: 2 * r, height: 2 * r)
        ctx.setShadow(offset: .zero, blur: 3 + 3 * focus, color: palette.glow)
        ctx.setFillColor(palette.highlight)
        ctx.fillEllipse(in: thumb)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(palette.center)
        ctx.fillEllipse(in: thumb.insetBy(dx: 2.15, dy: 2.15))
    }
}
