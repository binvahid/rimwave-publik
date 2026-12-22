import AppKit

enum Control: CaseIterable {
    case star, previous, playback, next, options, timeline, page, body
    static let row: [Control] = [.star, .previous, .playback, .next, .options]
}

/// All coordinates are points measured down from the top of a fixed transparent
/// panel. Only this path and its contents animate. The window never resizes.
struct Layout {
    let body: CGRect
    let attached: Bool
    let shoulder: CGFloat
    let radius: CGFloat
    let artwork: CGRect
    let waveform: CGPoint
    let expansion: CGFloat
    let timeline: CGRect
    // Includes the rolling crests, glow and enlarged seek handle. Keep this
    // clear of the artwork when redrawing the timeline independently.
    var timelineBounds: CGRect {
        CGRect(x: timeline.minX - 12, y: timeline.midY - 16,
               width: timeline.width + 24, height: 39).integral
    }
    let rowY: CGFloat
    let titleY: CGFloat
    let hudAmount: CGFloat
    let hudCenterGap: CGFloat
    let headerY: CGFloat
    let vitalsAmount: CGFloat
    var pageButton: CGRect {
        CGRect(x: body.maxX - 70, y: headerY - 10, width: 60, height: 20)
    }

    static func panelSize(for notch: NotchGeometry) -> CGSize {
        CGSize(width: minimumWidth(notch) + 144, height: notch.height + 210)
    }

    private static func minimumWidth(_ notch: NotchGeometry) -> CGFloat {
        max(340, notch.width + 158)
    }

    init(_ notch: NotchGeometry, motion: Motion) {
        attached = notch.hasNotch
        let t = motion.open.value
        expansion = t
        let peek = motion.peek.value, press = motion.pressed.value
        let visibility = motion.activity.value
        let anchor = Self.panelSize(for: notch).width / 2
        let bare = notch.hasNotch ? notch.width : 116
        let wings: CGFloat = notch.hasNotch ? 68 : 60
        let compact = bare + wings * visibility
        // The meter and player share the same outer contour throughout the
        // transition, including when the pointer arrives during an adjustment.
        hudCenterGap = attached ? notch.width : 12
        let hudWidth = hudCenterGap + (motion.hud.notice != nil ? 252 : motion.hud.percent ? 240 : 204)
        hudAmount = motion.hud.presence.value.unit * (1 - t.fade(from: 0, to: 0.42))
        let closed = compact + (hudWidth - compact) * motion.hud.presence.value
        // Keep enough room beside the camera for the page button even when
        // the requested width is narrower than the safe layout on this Mac.
        let expanded = max(Self.minimumWidth(notch), motion.expandedWidth)
        let width = max(bare, closed + (expanded - closed) * t + 10 * peek - 4 * press)
        let height = notch.height + 136 * t + 3.5 * peek - 1.5 * press
        let rect = CGRect(x: anchor - width / 2, y: attached ? 0 : 6,
                          width: width, height: max(notch.height, height))
        body = rect
        headerY = rect.minY + notch.height / 2
        vitalsAmount = motion.vitals.value.unit * t.fade(from: 0.48, to: 0.97)
        shoulder = attached ? 6 + 13 * t : 0
        let compactRadius: CGFloat = attached ? 10 : 11
        radius = compactRadius + (motion.cornerRadius - compactRadius) * t
        let small = min(22, notch.height - 10)
        let inset = 7 + (18 - 7) * t
        let cover = small + (54 - small) * t + 2 * peek
        let cy = rect.midY - 40 * t
        artwork = CGRect(x: rect.minX + inset, y: cy - cover / 2, width: cover, height: cover)
        waveform = CGPoint(x: rect.maxX - inset - cover / 2 + 10 * t, y: cy)
        titleY = rect.maxY - 121
        timeline = CGRect(x: rect.minX + 24, y: rect.maxY - 81, width: width - 48, height: 5.5)
        rowY = rect.maxY - 34
    }

    func center(for control: Control) -> CGPoint {
        let offset = (Control.row.firstIndex(of: control) ?? 2) - 2
        return CGPoint(x: body.midX + CGFloat(offset) * (body.width - 112) / 4, y: rowY)
    }

    func control(at p: CGPoint) -> Control {
        guard expansion > 0.87 else { return .body }
        if pageButton.insetBy(dx: -5, dy: -4).contains(p) { return .page }
        guard vitalsAmount == 0 else { return .body }
        if timeline.insetBy(dx: -7, dy: -10).contains(p) { return .timeline }
        for control in Control.row {
            let c = center(for: control)
            if abs(c.x - p.x) < 22 && abs(c.y - p.y) < 20 { return control }
        }
        return .body
    }

    var silhouette: CGPath {
        if !attached {
            return CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        // Inverted upper corners blend into the bezel. A slightly fuller
        // cubic than a circular arc softens the turn along the bottom.
        let l = body.minX, r = body.maxX, b = body.maxY, s = shoulder, k = radius
        let path = CGMutablePath()
        path.move(to: CGPoint(x: l - s, y: 0))
        path.addLine(to: CGPoint(x: r + s, y: 0))
        path.addCurve(to: CGPoint(x: r, y: s), control1: CGPoint(x: r + s * 0.4, y: 0),
                      control2: CGPoint(x: r, y: s * 0.4))
        path.addLine(to: CGPoint(x: r, y: b - k))
        path.addCurve(to: CGPoint(x: r - k, y: b), control1: CGPoint(x: r, y: b - k * 0.35),
                      control2: CGPoint(x: r - k * 0.35, y: b))
        path.addLine(to: CGPoint(x: l + k, y: b))
        path.addCurve(to: CGPoint(x: l, y: b - k), control1: CGPoint(x: l + k * 0.35, y: b),
                      control2: CGPoint(x: l, y: b - k * 0.35))
        path.addLine(to: CGPoint(x: l, y: s))
        path.addCurve(to: CGPoint(x: l - s, y: 0), control1: CGPoint(x: l, y: s * 0.4),
                      control2: CGPoint(x: l - s * 0.4, y: 0))
        path.closeSubpath()
        return path
    }
}
