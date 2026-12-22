import AppKit

private extension NSColor {
    static let mintGauge = NSColor(srgbRed: 0.25, green: 0.93, blue: 0.78, alpha: 1)
    static let violetGauge = NSColor(srgbRed: 0.68, green: 0.60, blue: 1, alpha: 1)
    static let amberGauge = NSColor(srgbRed: 1, green: 0.68, blue: 0.33, alpha: 1)
    static let chargeGreen = NSColor(srgbRed: 0.32, green: 0.9, blue: 0.50, alpha: 1)
}

extension Renderer {
    // The button lives in the right wing, clear of both the camera and meter.
    func drawPageButton(_ layout: Layout, video: Bool, alpha: CGFloat, hover: Control?, pressed: Control?) {
        let rect = layout.pageButton
        let showPlayer = layout.vitalsAmount > 0.5
        let label = showPlayer ? (video ? "Video" : "Music") : "Vitals"
        let glyph = showPlayer ? (video ? "play.fill" : "music.note") : "waveform.path.ecg"
        let highlight: CGFloat = pressed == .page ? 0.26 : hover == .page ? 0.19 : 0.10
        NSColor(white: 1, alpha: highlight * alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
        if let icon = symbol(glyph, size: 9, weight: .semibold) {
            drawImage(icon, center: CGPoint(x: rect.minX + 13, y: rect.midY),
                      size: icon.size, alpha: alpha * 0.92)
        }
        text(label, x: rect.minX + 23, y: rect.midY,
             alpha: alpha * 0.93, size: 10.5, weight: .medium)
    }

    func drawVitals(_ sample: SystemVitals, battery: BatteryState?, layout: Layout, alpha: CGFloat,
                    inline: CGFloat, context ctx: CGContext) {
        let body = layout.body
        let center = body.midX
        if let battery {
            batteryGlyph(battery, x: body.minX + 15, y: layout.headerY, alpha: alpha, context: ctx)
            text("\(battery.percent)%", x: body.minX + 43, y: layout.headerY,
                 alpha: 0.85 * alpha, size: 11, weight: .medium)
        }
        let step = (body.width - 136) / 2
        let y = body.maxY - 96 + 5 * (1 - alpha)
        func gauge(_ x: CGFloat, _ color: NSColor, _ label: String, _ value: String, _ fraction: Double?) {
            let start = CGFloat.pi * 0.75
            let sweep = CGFloat.pi * 1.5
            func arc(_ amount: CGFloat, opacity: CGFloat) {
                guard amount > 0 else { return }
                ctx.beginPath()
                ctx.addArc(center: CGPoint(x: x, y: y), radius: 31, startAngle: start,
                           endAngle: start + amount * sweep, clockwise: false)
                ctx.setStrokeColor(color.withAlphaComponent(alpha * opacity).cgColor)
                ctx.strokePath()
            }
            ctx.saveGState()
            ctx.setLineWidth(5)
            ctx.setLineCap(.round)
            arc(1, opacity: 0.20)
            if let fraction { arc(CGFloat(fraction).unit * alpha, opacity: 1) }
            ctx.restoreGState()
            text(value, x: x, y: y, alpha: alpha, size: 16, weight: .semibold, centered: true)
            text(label, x: x, y: y + 33, alpha: alpha * 0.85, size: 11.5, weight: .medium,
                 centered: true, color: color)
        }
        gauge(center - step, .mintGauge, "CPU", sample.cpuText, sample.cpu)
        gauge(center, .violetGauge, "RAM", sample.memoryText, sample.memory?.fraction)
        gauge(center + step, .amberGauge, (sample.temperature?.label ?? "CPU") + " Temp",
              sample.temperatureText, sample.temperature.map { $0.celsius / 100 })

        let divider = CGRect(x: body.minX + 24, y: body.maxY - 47, width: body.width - 48, height: 0.5)
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.18 * alpha))
        ctx.fill(divider)
        let footer = alpha * (1 - inline.fade(from: 0, to: 0.38))
        guard footer > 0 else { return }
        let baseline = body.maxY - 24
        let detail = sample.memory.map { $0.detail + " used" } ?? "RAM unavailable"
        text(detail, x: body.minX + 26, y: baseline, alpha: 0.74 * footer, size: 11, weight: .medium)
        let dot: NSColor
        switch sample.thermal {
        case .nominal: dot = .chargeGreen
        case .fair: dot = .systemYellow
        case .serious: dot = .systemOrange
        case .critical: dot = .systemRed
        default: dot = .secondaryLabelColor
        }
        let thermal = "Thermal " + sample.thermalText
        let width = thermal.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width
        let x = body.maxX - 26 - width
        ctx.setFillColor(dot.withAlphaComponent(footer).cgColor)
        ctx.fillEllipse(in: CGRect(x: x - 12, y: baseline - 3, width: 6, height: 6))
        text(thermal, x: x, y: baseline, alpha: 0.85 * footer, size: 11, weight: .medium)
    }

    private func batteryGlyph(_ state: BatteryState, x: CGFloat, y: CGFloat,
                              alpha: CGFloat, context ctx: CGContext) {
        let outline = CGRect(x: x, y: y - 5, width: 20, height: 10)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineWidth(1)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: alpha * 0.55))
        ctx.addPath(CGPath(roundedRect: outline, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil))
        ctx.strokePath()
        ctx.setFillColor(CGColor(gray: 1, alpha: alpha * 0.55))
        ctx.fillEllipse(in: CGRect(x: x + 21.4, y: y - 2, width: 1.6, height: 4))
        let color: NSColor = state.lowPowerMode ? .systemYellow : state.pluggedIn ? .chargeGreen
            : state.percent <= 20 ? .systemRed : .white
        if state.percent > 0 {
            let fill = CGRect(x: x + 1.25, y: y - 3.75, width: max(0.75, 17.5 * CGFloat(state.percent) / 100), height: 7.5)
            ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
            ctx.addPath(CGPath(roundedRect: fill, cornerWidth: min(1.5, fill.width / 2), cornerHeight: 1.5, transform: nil))
            ctx.fillPath()
        }
        if state.charging, let bolt = symbol("bolt.fill", size: 10, weight: .bold) {
            ctx.setShadow(offset: .zero, blur: 2, color: CGColor(gray: 0, alpha: 1))
            drawImage(bolt, center: CGPoint(x: x + 10, y: y), size: bolt.size, alpha: alpha)
        }
    }

    func drawNotice(_ notice: HUD.Notice, left: CGFloat, right: CGFloat, y: CGFloat,
                    alpha: CGFloat, icon: CGFloat, gap: CGFloat, context ctx: CGContext) {
        let wing = (right - left - gap) / 2
        if notice.symbol == EarbudsState.buds2Pro {
            drawBuds2Pro(notice, left: left, right: right, wing: wing, y: y,
                         alpha: alpha, icon: icon, context: ctx)
            return
        }
        let battery = notice.battery
        let low = battery.map { !$0.pluggedIn && $0.percent <= 20 } ?? false
        let tint: NSColor = battery == nil ? .white : low ? .systemRed
            : battery?.lowPowerMode == true ? .systemYellow : .chargeGreen
        let center = CGPoint(x: left + 11, y: y)
        if let image = symbol(notice.symbol, size: 17, weight: .medium) {
            let scale = min(21 / image.size.width, 20 / image.size.height) * (0.68 + 0.32 * icon)
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: (icon - 1) * 0.25)
            ctx.setShadow(offset: .zero, blur: 5, color: tint.withAlphaComponent(0.45 * alpha).cgColor)
            drawImage(image, center: .zero, size: CGSize(width: image.size.width * scale,
                                                         height: image.size.height * scale), alpha: alpha)
            ctx.restoreGState()
        }
        let available = max(1, wing - 32)
        var title = notice.title
        if battery == nil && title.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width > available {
            title = notice.symbol == "airpodspro" ? "AirPods Pro" : notice.symbol == "airpodsmax" ? "AirPods Max" : "AirPods"
        }
        text(title, x: left + 28, y: y, alpha: alpha, size: 12, weight: .medium, maxWidth: available)
        if let battery {
            batteryGlyph(battery, x: right - 24, y: y, alpha: alpha, context: ctx)
            text(notice.detail, x: right - 51, y: y, alpha: alpha, size: 13, weight: .semibold,
                 centered: true, color: tint)
        } else if let warning = notice.lowBattery, let pods = notice.connectedEarbuds {
            text(warning.label, x: right - wing / 2, y: y - 6, alpha: alpha, size: 9.5,
                 weight: .medium, centered: true, color: .systemRed)
            text(warning.reading(pods), x: right - wing / 2, y: y + 6, alpha: alpha, size: 11,
                 weight: .semibold, centered: true, color: .white)
        } else {
            text(notice.detail, x: right - wing / 2, y: y, alpha: alpha * 0.9, size: 11.5,
                 weight: .medium, centered: true, color: .white)
        }
    }
}
