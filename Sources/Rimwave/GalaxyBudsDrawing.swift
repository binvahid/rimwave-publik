import AppKit

extension Renderer {
    func drawBuds2Pro(_ notice: HUD.Notice, left: CGFloat, right: CGFloat, wing: CGFloat,
                      y: CGFloat, alpha: CGFloat, icon: CGFloat, context ctx: CGContext) {
        // On the closed notch, reveal text only once it clears the camera.
        let opacity = alpha * wing.fade(from: 92, to: 111)
        guard opacity > 0 else { return }
        let device = notice.connectedEarbuds
        let status = device?.status
        let levels = status?.readings ?? []
        let mint = NSColor(srgbRed: 0.40, green: 0.93, blue: 0.68, alpha: 1)
        let iris = NSColor(srgbRed: 0.78, green: 0.73, blue: 1, alpha: 1)

        budsGlyph(x: left + 16, y: y, progress: icon, alpha: opacity,
                  connected: device != nil, context: ctx)
        let subtitle = notice.lowBattery?.label ?? status?.wearText
            ?? (levels.isEmpty && device?.charge == nil ? nil : "Connected")
        text("Buds2 Pro", x: left + 37, y: y - (subtitle == nil ? 0 : 5.5),
             alpha: opacity, size: 11.8, weight: .semibold)
        if let subtitle {
            text(subtitle, x: left + 37, y: y + 6.3, alpha: opacity * 0.86,
                 size: 9.5, weight: .medium, color: notice.lowBattery != nil ? .systemRed : iris)
        }
        if let warning = notice.lowBattery, let device {
            text(warning.reading(device), x: right - wing / 2, y: y, alpha: opacity, size: 13,
                 weight: .semibold, centered: true, color: .systemRed)
            return
        }
        guard !levels.isEmpty else {
            let connected = device != nil
            let detail = device?.charge ?? (connected ? "Connected" : "Disconnected")
            text(detail, x: right - wing / 2, y: y, alpha: opacity, size: 11.5,
                 weight: .medium, centered: true, color: connected ? mint : .lightGray)
            return
        }
        let step = min(46, (wing - 2) / CGFloat(levels.count))
        for (i, reading) in levels.enumerated() {
            let x = right - wing / 2 + step * (CGFloat(i) - CGFloat(levels.count - 1) / 2)
            let color: NSColor = reading.charging ? mint : reading.value <= 20 ? .systemRed : .white
            text(reading.label, x: x - (reading.charging ? 4 : 0), y: y - 6,
                 alpha: opacity * 0.84, size: 9, weight: .semibold, centered: true, color: iris)
            if reading.charging, let bolt = symbol("bolt.fill", size: 7, weight: .bold) {
                drawImage(bolt, center: CGPoint(x: x + (reading.label == "Case" ? 11 : 4), y: y - 6),
                          size: bolt.size, alpha: opacity)
            }
            text("\(reading.value)%", x: x, y: y + 5.5, alpha: opacity, size: 10.5, weight: .semibold,
                 centered: true, color: color)
        }
    }

    /// Two mirrored, stemless shells spring apart on connection and fold
    /// inward on disconnect. The existing HUD spring respects Reduce Motion.
    private func budsGlyph(x: CGFloat, y: CGFloat, progress: CGFloat, alpha: CGFloat,
                           connected: Bool, context ctx: CGContext) {
        let spread = connected ? progress : 1 - progress
        let colors = [CGColor(srgbRed: 0.96, green: 0.94, blue: 1, alpha: 1),
                      CGColor(srgbRed: 0.74, green: 0.68, blue: 0.97, alpha: 1),
                      CGColor(srgbRed: 0.40, green: 0.34, blue: 0.65, alpha: 1)]
        let finish = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                colors: colors as CFArray, locations: [0, 0.55, 1])
        for side: CGFloat in [-1, 1] {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.setAlpha(alpha * (connected ? 1 : 0.62))
            ctx.translateBy(x: x + side * (7 + 2.6 * spread), y: y + 3 * (1 - progress))
            let scale = (0.65 + 0.35 * progress) * (connected ? 1 : 0.84)
            ctx.scaleBy(x: side * scale, y: scale)
            ctx.rotate(by: -0.23 + spread * 0.48)
            ctx.setFillColor(colors[2])
            ctx.fillEllipse(in: CGRect(x: -8.2, y: 0.5, width: 7, height: 6.7))
            ctx.addEllipse(in: CGRect(x: -5.9, y: -8.3, width: 12.4, height: 15.7))
            ctx.clip()
            if let finish {
                ctx.drawRadialGradient(finish, startCenter: CGPoint(x: -2, y: -5), startRadius: 0,
                                       endCenter: .zero, endRadius: 8.2, options: [.drawsAfterEndLocation])
            }
            ctx.setFillColor(CGColor(gray: 0.05, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: -2, y: -5.9, width: 1.6, height: 1.6))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 2.5, y: -1.6, width: 2.2, height: 5.3),
                               cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
            ctx.fillPath()
        }
    }
}
