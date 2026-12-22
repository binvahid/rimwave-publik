import AppKit
import QuartzCore

/// A sample player using the same layout, spring and drawing code as the notch.
/// The display link only runs during a replay. No media session or tap is needed.
@MainActor
final class SettingsPreview: NSView {
    override var isFlipped: Bool { true }

    private let notch = NotchGeometry(centerX: 0, topY: 0, width: 180, height: 32, hasNotch: true)
    private let renderer = Renderer()
    private let player = PlaybackState()
    private var state = Interaction()
    private var motion = Motion()
    private var waveform = true
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var elapsed: TimeInterval = 0

    /// The run loop and display link retain the target during a replay.
    /// Keep that chain from owning the settings view or its sample artwork.
    private final class ClockTarget: NSObject {
        weak var preview: SettingsPreview?

        @MainActor @objc func tick(_ sender: CADisplayLink) {
            guard let preview else { sender.invalidate(); return }
            preview.step()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Sample Rimwave music player")
        settle()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit { link?.invalidate() }

    func update(animationSpeed: Double, expandedWidth: Double, cornerRadius: Double,
                artwork: Bool, waveform: Bool, reduceMotion: Bool, animateTimeline: Bool = true) {
        let demonstrate = motion.animationSpeed != animationSpeed || state.showActivity != artwork
        let timelineChanged = motion.timelineWave.animateTimeline != animateTimeline
        motion.timelineWave.animateTimeline = animateTimeline
        motion.animationSpeed = animationSpeed
        motion.expandedWidth = expandedWidth
        motion.cornerRadius = cornerRadius
        state.showActivity = artwork
        self.waveform = waveform
        let previousMotion = self.reduceMotion
        self.reduceMotion = reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if self.reduceMotion || previousMotion || timelineChanged {
            settle()
        } else if demonstrate && link == nil {
            replay()
        } else {
            needsDisplay = true
        }
    }

    private var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !isHiddenOrHasHiddenAncestor && window.occlusionState.contains(.visible)
    }

    func replay() {
        guard !reduceMotion, isVisible else {
            settle()
            return
        }
        lastTick = CACurrentMediaTime()
        elapsed = 0
        state.setExpanded(false)
        guard link == nil else { return }
        let target = ClockTarget()
        target.preview = self
        let clock = displayLink(target: target, selector: #selector(ClockTarget.tick(_:)))
        clock.add(to: .main, forMode: .common)
        link = clock
    }

    private var levels: SIMD8<Float> {
        guard waveform && !reduceMotion else { return .zero }
        let base = SIMD8<Float>(0.31, 0.64, 0.94, 0.55, 0.22, 0, 0, 0)
        guard link != nil else { return base }
        var bars = base
        for i in 0..<5 {
            bars[i] += 0.2 * sin(Float(elapsed) * 13 + Float(i) * 1.8)
        }
        return bars
    }

    private func step() {
        guard isVisible else {
            settle()
            return
        }
        let now = CACurrentMediaTime()
        let dt = max(0, now - lastTick)
        lastTick = now
        elapsed += dt
        if elapsed > 0.45 / motion.animationSpeed + 0.12 { state.setExpanded(true) }
        let sample = levels
        motion.advance(state, dt: dt, levels: sample)
        needsDisplay = true
        if state.expanded && !motion.moving { stopClock() }
    }

    private func stopClock() {
        link?.invalidate()
        link = nil
    }

    private func settle() {
        stopClock()
        state.setExpanded(true)
        let sample = levels
        motion.advance(state, dt: 2, reduceMotion: reduceMotion, levels: sample)
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        let center = NotificationCenter.default
        if let window {
            center.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
            settle()
        }
        if let newWindow {
            for name in [NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification] {
                center.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: newWindow)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func windowChanged(_ note: Notification) {
        if link != nil && (note.name == NSWindow.willCloseNotification || !isVisible) {
            settle()
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        settle()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        landscape(in: ctx)
        let layout = Layout(notch, motion: motion)
        let scale = min(0.78, bounds.width / 472, bounds.height / 200)
        ctx.translateBy(x: bounds.midX - layout.body.midX * scale, y: bounds.minY)
        ctx.scaleBy(x: scale, y: scale)
        renderer.draw(layout: layout, motion: motion, player: player, levels: levels)
    }

    private func landscape(in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: bounds.minX, y: bounds.minY)
        ctx.scaleBy(x: bounds.width / 480, y: bounds.height / 160)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        func gradient(_ colors: CGColor...) -> CGGradient {
            CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        }
        let sky = gradient(color(0x353075), color(0x967bc8), color(0xffb6a1))
        ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 116),
                               options: [.drawsAfterEndLocation])
        // Keep the sun round and clear of even the widest player at narrow sizes.
        let sun = CGPoint(x: max(431, 264 + NotchOptions.expandedWidth.upperBound * 0.78 * 240 / bounds.width), y: 84)
        let halo = gradient(color(0xffdc9e), color(0xff9998, 0.52), color(0xf6889f, 0))
        ctx.drawRadialGradient(halo, startCenter: sun, startRadius: 8,
                               endCenter: sun, endRadius: 103, options: [.drawsBeforeStartLocation])
        ctx.setFillColor(color(0xffebc9))
        let radius = 11 * 3 * bounds.height / bounds.width
        ctx.fillEllipse(in: CGRect(x: sun.x - radius, y: sun.y - 11, width: 2 * radius, height: 22))
        for (x, y, r): (CGFloat, CGFloat, CGFloat) in [
            (21, 36, 0.8), (46, 16, 0.5), (57, 53, 0.6), (79, 23, 0.9),
            (134, 34, 0.6), (294, 48, 0.6), (371, 21, 0.9), (411, 39, 0.7),
            (449, 17, 0.8), (463, 42, 0.5)
        ] {
            ctx.setFillColor(color(0xfff5fb, 0.7))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }

        // Smooth distant ridgelines with progressively darker foregrounds.
        func ridge(_ start: CGFloat, _ segments: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)],
                   from top: Int, to bottom: Int) {
            ctx.saveGState()
            ctx.move(to: CGPoint(x: 0, y: start))
            for (a, b, c, d, x, y) in segments {
                ctx.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b),
                             control2: CGPoint(x: c, y: d))
            }
            ctx.addLine(to: CGPoint(x: 480, y: 160))
            ctx.addLine(to: CGPoint(x: 0, y: 160))
            ctx.clip()
            ctx.drawLinearGradient(gradient(color(top), color(bottom)), start: CGPoint(x: 0, y: 76),
                                   end: CGPoint(x: 0, y: 160), options: [.drawsBeforeStartLocation])
            ctx.restoreGState()
        }
        ridge(93, [(36, 98, 56, 68, 108, 80), (233, 116, 312, 63, 390, 90),
                   (430, 104, 457, 76, 480, 80)], from: 0xbe83ad, to: 0x775295)
        ridge(75, [(41, 81, 62, 128, 186, 105), (329, 83, 358, 135, 480, 93)],
              from: 0x8056a1, to: 0x453782)
        ridge(117, [(57, 121, 87, 82, 167, 106), (327, 162, 411, 93, 480, 111)],
              from: 0x654693, to: 0x332b71)
        ridge(98, [(56, 111, 55, 142, 211, 139), (340, 135, 378, 165, 480, 119)],
              from: 0x403173, to: 0x181842)
    }
}
