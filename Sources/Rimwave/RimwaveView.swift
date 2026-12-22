import AppKit
import QuartzCore

private extension HUD.Notice {
    func sameEarbuds(as other: Self) -> Bool {
        if let a = connectedEarbuds?.address, let b = other.connectedEarbuds?.address { return a == b }
        return title == other.title && symbol == other.symbol
    }

    func covers(_ other: Self) -> Bool {
        guard let current = lowBattery, let next = other.lowBattery, sameEarbuds(as: other) else { return false }
        if current.side == next.side || next.side == .combined { return current.percent <= next.percent }
        // A "both" warning carries the lower percentage. Compare each bud
        // separately so the healthier one can still escalate to critical.
        guard current.side == .both, let pair = connectedEarbuds else { return false }
        let level = next.side == .left ? pair.status?.left ?? pair.levels.left
                                      : pair.status?.right ?? pair.levels.right
        return level.map { $0 <= next.percent } ?? false
    }
}

@MainActor
final class RimwaveView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let notch: NotchGeometry
    private let surface = RimwaveSurface()
    private var state = Interaction()
    private(set) var player: PlaybackState
    private var videoActive: Bool { player.live?.isVideo == true }
    private var opensToVitals: Bool { videoActive || openVitalsFirst }
    private var compactActivity: Bool { showActivity && !videoActive && (!player.isLive || player.live != nil) }
    var onCommand: ((MediaCommand) -> Void)?
    private var motion = Motion()
    private var pendingWarnings: [(notice: HUD.Notice, deadline: TimeInterval)] = []
    private var warningStarted: TimeInterval = 0
    private var warningDeadline: TimeInterval = 0
    private(set) var layout: Layout
    private var lastTrack: Int?
    private var hover: Control?
    private var pressed: Control?
    private var link: CADisplayLink?
    private var compactClock: CompactMeterClock?
    private var animatedSince: TimeInterval?
    private var balanced = BalancedMeter()
    private let vitals = VitalsMonitor()
    private var vitalsDeadline: Timer?
    private(set) var showsVitals = false
    var openVitalsFirst = false
    var battery: BatteryState? {
        get { surface.battery }
        set {
            guard surface.battery != newValue else { return }
            surface.battery = newValue
            if showsVitals { wake() }
        }
    }
    private var lastTick = CACurrentMediaTime()
    private var invalidated = true
    var meter = LevelMeter() {
        didSet {
            if compactClock != nil { wake() }
            balanced = BalancedMeter()
        }
    }
    var onWaveformVisibilityChange: (() -> Void)?
    var onMouseTrackingChange: ((Bool) -> Void)?
    var waveformEnabled = true {
        didSet { if oldValue != waveformEnabled { wake() } }
    }
    var waveformMode: WaveformMode = .initial {
        didSet {
            guard oldValue != waveformMode else { return }
            wake()
            balanced = BalancedMeter(levels)
        }
    }
    var animateTimeline: Bool {
        get { motion.timelineWave.animateTimeline }
        set {
            guard newValue != motion.timelineWave.animateTimeline else { return }
            // Wake first to reclaim the latest wave from the compact clock.
            wake()
            motion.timelineWave.animateTimeline = newValue
        }
    }
    var wantsWaveform: Bool {
        waveformEnabled && state.visibleActivity && !showsVitals && !reduceMotion && player.playing
    }
    var wantsAudio: Bool { wantsWaveform && waveformMode.usesAudio }
    private var levels = SIMD8<Float>.zero
    private var menuVisible = false
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var fast = false
    private var refreshRate: Float = 60
    var haptics = true
    var optionsMenu: NSMenu?

    func setCustomization(animationSpeed: Double, hoverDelay: Double, expandedWidth: Double,
                          cornerRadius: Double) {
        func bounded(_ value: Double, _ bounds: ClosedRange<Double>, fallback: Double) -> Double {
            value.isFinite ? min(bounds.upperBound, max(bounds.lowerBound, value)) : fallback
        }
        let speed = bounded(animationSpeed, NotchOptions.animationSpeed, fallback: 1)
        let delay = bounded(hoverDelay, NotchOptions.hoverDelay, fallback: 0.18)
        let width = bounded(expandedWidth, NotchOptions.expandedWidth, fallback: 340)
        let radius = bounded(cornerRadius, NotchOptions.cornerRadius, fallback: 36)
        guard motion.animationSpeed != speed || state.hoverDelay != delay
            || motion.expandedWidth != width || motion.cornerRadius != radius else { return }
        motion.animationSpeed = speed
        state.hoverDelay = delay
        motion.expandedWidth = width
        motion.cornerRadius = radius
        wake()
    }

    var hoverEnabled: Bool {
        get { state.hoverEnabled }
        set {
            guard state.hoverEnabled != newValue else { return }
            state.hoverEnabled = newValue
            if !newValue && !state.expanded { state.setExpanded(false) }
            wake()
        }
    }

    var showActivity = true {
        didSet {
            state.showActivity = compactActivity
            state.setExpanded(false)
            setPage(vitals: false)
            onWaveformVisibilityChange?()
            wake()
        }
    }

    init(notch: NotchGeometry, live: Bool = true) {
        self.notch = notch
        player = PlaybackState(isLive: live)
        state.showActivity = !live
        layout = Layout(notch, motion: motion)
        super.init(frame: CGRect(origin: .zero, size: Layout.panelSize(for: notch)))
        vitals.onUpdate = { [weak self] sample in
            guard let self, self.showsVitals, sample != self.surface.vitals else { return }
            self.surface.vitals = sample
            self.wake()
        }
        surface.root.frame = bounds
        layer = surface.root
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(live ? "Rimwave Now Playing" : "Rimwave music preview")
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("Use init(notch:)") }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        wake()
    }

    func start() {
        refreshRate = Float(max(30, window?.screen?.maximumFramesPerSecond ?? 60))
        link = displayLink(target: self, selector: #selector(frameTick(_:)))
        link?.add(to: .main, forMode: .common)
        lastTick = CACurrentMediaTime()
        updatePointer()
        wake()
    }

    func stop() {
        vitalsDeadline?.invalidate()
        vitals.stop()
        stopCompactClock()
        link?.invalidate()
        link = nil
    }

    var showPercentage = false
    var readHUD: ((HUD.Kind) -> (level: Double, muted: Bool)?)?

    func showCurrent(_ kind: HUD.Kind) -> Bool {
        guard let reading = readHUD?(kind) else { return false }
        showHUD(kind, level: reading.level, muted: reading.muted)
        return true
    }

    func showHUD(_ kind: HUD.Kind, level: Double, muted: Bool = false, now: TimeInterval = CACurrentMediaTime()) {
        guard pressed != .timeline, level.isFinite else { return }
        preserveBriefWarning(now: now)
        motion.hud.show(kind, level: level, muted: muted, percent: showPercentage, now: now)
        wake()
    }

    func showNotice(_ notice: HUD.Notice, now: TimeInterval = CACurrentMediaTime()) {
        if notice.lowBattery != nil {
            if motion.hud.holding(at: now) && motion.hud.notice?.covers(notice) == true { return }
            pendingWarnings.removeAll { $0.deadline <= now }
            queueWarning(notice, deadline: now + 20)
            // The display link may be asleep during video playback. Start the
            // warning's lifetime in advance() on the first frame it can use.
            if pressed != .timeline && !motion.hud.holding(at: now) { wake() }
            return
        }
        preserveBriefWarning(now: now)
        if notice.connectedEarbuds == nil && notice.battery == nil {
            // A confirmed disconnect invalidates deferred warnings for this pair.
            pendingWarnings.removeAll { $0.notice.sameEarbuds(as: notice) }
        }
        guard pressed != .timeline else { return }
        motion.hud.show(notice, now: now)
        wake()
    }

    private func preserveBriefWarning(now: TimeInterval) {
        guard motion.hud.holding, let notice = motion.hud.notice, notice.lowBattery != nil,
              now - warningStarted < 1.5, now < warningDeadline else { return }
        queueWarning(notice, deadline: warningDeadline)
    }

    private func queueWarning(_ notice: HUD.Notice, deadline: TimeInterval) {
        guard !pendingWarnings.contains(where: { $0.notice.covers(notice) }) else { return }
        pendingWarnings.removeAll { notice.covers($0.notice) }
        if pendingWarnings.count == 4 { pendingWarnings.removeFirst() }
        pendingWarnings.append((notice, deadline))
    }

    private func showNextWarning(now: TimeInterval) {
        pendingWarnings.removeAll { $0.deadline <= now }
        guard !pendingWarnings.isEmpty else { return }
        let warning = pendingWarnings.removeFirst()
        warningStarted = now
        warningDeadline = warning.deadline
        motion.hud.show(warning.notice, now: now)
        invalidated = true
    }

    func refreshEarbuds(_ device: EarbudsState) {
        if motion.hud.refreshEarbuds(device) { wake() }
    }

    func receive(_ item: MediaItem?) {
        let switchedKind = (item?.isVideo == true) != videoActive
        let changed = switchedKind || item?.identity != player.live?.identity
        // Keep the video clock current without waking a hidden player.
        if videoActive && !state.expanded && !changed {
            player.receive(item, scrubbing: false)
            return
        }
        // Some players publish frequent time corrections. Keep the clock
        // running if the visible compact content and audio source are unchanged.
        if (compactClock != nil || animatedSince != nil || showsVitals), !changed, let item, item.playing, player.playing,
           item.processID == player.live?.processID, item.artwork === player.live?.artwork {
            player.receive(item, scrubbing: false)
            return
        }
        if changed { pressed = nil }
        player.receive(item, scrubbing: pressed == .timeline)
        state.showActivity = compactActivity
        if switchedKind {
            // A release from the preceding track must never seek in a video.
            // Keep an already open Vitals page, but retire the music controls.
            lastTrack = nil
            player.finishTrackChange()
            if videoActive && !showsVitals {
                hover = nil
                state.setExpanded(false)
                motion.advance(state, dt: 0, playing: false, reduceMotion: true, now: CACurrentMediaTime())
            }
        } else if changed && item != nil && (!videoActive || state.expanded) {
            trackChanged(from: player.index)
        } else if changed {
            player.finishTrackChange()
        }
        onWaveformVisibilityChange?()
        NSAccessibility.post(element: self, notification: .valueChanged)
        wake()
    }

    func refreshAccessibility() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        onWaveformVisibilityChange?()
        wake()
    }

    func preview(vitals: Bool = false) {
        state.preview(now: CACurrentMediaTime(), duration: vitals ? 7 : 2)
        setPage(vitals: vitals)
        onWaveformVisibilityChange?()
        wake()
    }

    private func setPage(vitals active: Bool) {
        guard showsVitals != active else { return }
        showsVitals = active
        setAccessibilityLabel(active ? "Rimwave System Vitals" : player.isLive ? "Rimwave Now Playing" : "Rimwave music preview")
        hover = nil
        if active {
            surface.vitals = SystemVitals()
            if window != nil { vitals.start() }
        } else {
            vitals.stop()
        }
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func accessibilityPerformPress() -> Bool {
        if state.expanded { collapse() } else { preview(vitals: opensToVitals) }
        return true
    }

    override func accessibilityFrame() -> NSRect {
        guard let window else { return super.accessibilityFrame() }
        return window.convertToScreen(convert(layout.body, to: nil))
    }

    override func accessibilityValue() -> Any? {
        if motion.hud.holding { return motion.hud.text + " " + motion.hud.percentage }
        if showsVitals { return surface.vitals.description }
        if videoActive && !state.expanded { return "Video · Open System Vitals" }
        if player.isLive && player.live == nil { return "Nothing Playing" }
        let title = player.track.title + " by " + player.track.artist
        return title + (player.playing ? ", playing" : ", paused")
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let transport = player.playing ? "Pause" : "Play"
        let extra = player.isLive ? "Open source app" : (player.starred ? "Remove favorite" : "Add favorite")
        let actions: [(String, Control)] = [
            (player.isLive ? transport : transport + " preview", .playback),
            ("Next track", .next), ("Previous track", .previous),
            (extra, .star)
        ]
        var result = actions.filter { player.supports($0.1) }.map { label, action in
            NSAccessibilityCustomAction(name: label) { [weak self] in
                guard let self else { return false }
                self.performPlayerAction(action)
                self.preview()
                return true
            }
        }
        let pageAction = showsVitals ? "Show Now Playing" : "Show System Vitals"
        result.append(NSAccessibilityCustomAction(name: pageAction) {
            [weak self] in
            guard let self else { return false }
            self.preview(vitals: !self.showsVitals)
            return true
        })
        for (kind, label) in [(HUD.Kind.sound, "Show volume"), (.display, "Show brightness")] {
            guard readHUD?(kind) != nil else { continue }
            result.append(NSAccessibilityCustomAction(name: label) { [weak self] in
                self?.showCurrent(kind) ?? false
            })
        }
        return result
    }

    func collapse() {
        state.setExpanded(false)
        setPage(vitals: false)
        onWaveformVisibilityChange?()
        hover = nil
        wake()
    }

    private func stopCompactClock() {
        if let since = animatedSince {
            surface.stopAnimatedMeter()
            let now = CACurrentMediaTime()
            levels = AnimatedMeter.levels(at: now)
            motion.timelineWave.advance(dt: max(0, now - since), playing: true, scrubbing: false,
                                        reduceMotion: false, levels: levels)
            animatedSince = nil
        }
        guard let compactClock else { return }
        (levels, motion.timelineWave) = compactClock.stop()
        balanced = BalancedMeter(levels)
        self.compactClock = nil
        onMouseTrackingChange?(true)
    }

    private func wake() {
        vitalsDeadline?.invalidate()
        vitalsDeadline = nil
        stopCompactClock()
        if link?.isPaused == true {
            lastTick = CACurrentMediaTime()
            link?.isPaused = false
        }
        invalidated = true
        if link != nil { setRate(fast: true) }
    }

    private func setRate(fast high: Bool) {
        guard high != fast else { return }
        fast = high
        let maxRate = high ? refreshRate : min(refreshRate, reduceMotion ? 10 : 60)
        link?.preferredFrameRateRange = CAFrameRateRange(
            minimum: min(60, maxRate), maximum: maxRate, preferred: maxRate)
    }

    @objc private func frameTick(_ sender: CADisplayLink) {
        guard compactClock == nil, animatedSince == nil else { return }
        advance(now: CACurrentMediaTime())
    }

    func advance(now: TimeInterval) {
        let dt = max(0, now - lastTick)
        lastTick = now
        let wasMoving = motion.moving
        let hadHUD = motion.hud.holding
        let wasOpen = state.expanded
        if !menuVisible && pressed == nil { state.advance(now: now) }
        if wasOpen != state.expanded {
            setPage(vitals: state.expanded && opensToVitals)
            onWaveformVisibilityChange?()
        }
        if !wasOpen && state.expanded { feedback() }
        if player.playing && state.visibleActivity && pressed != .timeline {
            let index = player.index
            player.advance(dt: dt, now: now)
            if index != player.index { trackChanged(from: index) }
        }

        if wantsWaveform {
            switch waveformMode {
            case .animated: levels = AnimatedMeter.levels(at: now)
            case .balanced: levels = balanced.sample(meter, at: now)
            case .live: levels = meter.levels(now: now)
            }
        } else {
            balanced = BalancedMeter()
            if player.playing || reduceMotion || !waveformEnabled { levels = .zero }
        }
        let scrubbing = pressed == .timeline
        let animatePlayback = player.playing && (!videoActive || (state.expanded && !showsVitals))
        // Replace an expiring HUD before the springs and layout settle. Otherwise
        // the first frame after an idle period can leave the new warning hidden.
        if !pendingWarnings.isEmpty && !scrubbing && !motion.hud.holding(at: now) {
            showNextWarning(now: now)
        }
        motion.advance(state, dt: dt, pressing: pressed != nil && !scrubbing, playing: animatePlayback,
                       reduceMotion: reduceMotion, now: now, scrubbing: scrubbing,
                       hoveringTimeline: hover == .timeline && player.supports(.timeline), levels: levels,
                       showingVitals: showsVitals)
        if !player.playing && !motion.moving { levels = .zero }
        if lastTrack != nil && motion.track.settled(at: 1) {
            lastTrack = nil
            player.finishTrackChange()
        }
        let redraw = invalidated || wasMoving || motion.moving
            || wasOpen != state.expanded || hadHUD != motion.hud.holding
        invalidated = false
        if redraw {
            layout = Layout(notch, motion: motion)
            updatePointer()
        }
        if videoActive && !motion.hud.visible && !state.expanded && motion.open.settled(at: 0) {
            // Keep the bare notch responsive while leaving the display clear.
            if redraw { surface.clear() }
        } else if let window {
            surface.update(layout: layout, motion: motion, player: player, levels: levels,
                           previous: lastTrack, hover: hover, pressed: pressed,
                           scale: window.backingScaleFactor, redraw: redraw,
                           advancing: player.playing && !scrubbing)
        }

        setRate(fast: motion.moving || state.waiting)
        guard !invalidated, !motion.moving, !motion.hud.holding else { return }
        // The Vitals preview can be open for several seconds. Give its hover
        // deadline a single wake-up instead of running a display link to wait.
        if showsVitals {
            if let deadline = state.deadline, link != nil {
                let timer = Timer(timeInterval: max(0, deadline - now), repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wake() }
                }
                RunLoop.main.add(timer, forMode: .common)
                vitalsDeadline = timer
            }
            link?.isPaused = true
            return
        }
        guard !state.waiting else { return }
        if player.isLive, wantsWaveform, !state.expanded, pressed == nil, surface.canAnimateMeter,
           let screen = window?.screen, let link {
            if waveformMode == .animated {
                surface.startAnimatedMeter(now: now)
                animatedSince = now
                link.isPaused = true
                if let item = player.live { surface.prepareExpansion(for: item) }
                return
            }
            guard let clock = surface.compactClock(screen: screen, meter: meter, wave: motion.timelineWave,
                                                   now: now, mode: waveformMode) else { return }
            compactClock = clock
            link.isPaused = true
            if onMouseTrackingChange != nil, let frame = window?.frame {
                clock.trackApproach(to: frame) { [weak self] source, tracking in
                    guard let self, self.compactClock === source else { return }
                    self.onMouseTrackingChange?(tracking)
                    // A fast pointer can cross the approach margin in one frame.
                    if tracking { self.updatePointer() }
                }
            }
            if let item = player.live { surface.prepareExpansion(for: item) }
        } else if !wantsWaveform && !(state.expanded && player.playing && !scrubbing) {
            link?.isPaused = true
        }
    }

    /// AppKit sends local tracking events inside this panel. The app delegate
    /// also calls this on entry from other applications while it is click-through.
    func updatePointer() {
        guard let window, !menuVisible, pressed == nil else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let hit = layout.silhouette.contains(p)
        if window.ignoresMouseEvents == hit { window.ignoresMouseEvents = !hit }
        let next: Control? = hit ? layout.control(at: p) : nil
        if state.inside != hit || next != hover {
            state.pointer(inside: hit, now: CACurrentMediaTime())
            hover = next
            wake()
        }
    }

    func outsideClick() {
        guard !menuVisible, pressed == nil else { return }
        updatePointer()
        if state.expanded && !state.inside { collapse() }
    }

    override func mouseMoved(with event: NSEvent) { updatePointer() }
    override func mouseExited(with event: NSEvent) { updatePointer() }
    override func mouseEntered(with event: NSEvent) { updatePointer() }

    private var downPoint = CGPoint.zero
    private var dragged = false
    private var downWasOpen = false

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { popMenu(event); return }
        press(at: convert(event.locationInWindow, from: nil))
    }

    func press(at p: CGPoint) {
        guard layout.silhouette.contains(p) else { return }
        downPoint = p
        dragged = false
        downWasOpen = state.expanded && layout.expansion > 0.85
        let action = downWasOpen ? layout.control(at: p) : .body
        if action == .timeline && motion.hud.visible { return }
        guard player.supports(action) else { return }
        pressed = action
        if pressed == .timeline { seek(to: p) }
        wake()
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil))
    }

    func drag(to p: CGPoint) {
        if pressed == .timeline { seek(to: p); return }
        guard pressed == .body, !dragged else { return }
        let dx = p.x - downPoint.x, dy = p.y - downPoint.y
        guard max(abs(dx), abs(dy)) > 14 else { return }
        dragged = true
        if abs(dx) > abs(dy) { skip(dx < 0 ? 1 : -1) }
        else { expand(dy > 0) }
    }

    override func mouseUp(with event: NSEvent) {
        release(at: convert(event.locationInWindow, from: nil)) { popMenu(event) }
    }

    func release(at p: CGPoint, showMenu: () -> Void) {
        guard let action = pressed else { return }
        pressed = nil
        defer { updatePointer(); wake() }
        if action == .timeline {
            seek(to: p)
            if let command = player.live?.command(for: .timeline, position: player.elapsed) {
                onCommand?(command)
            }
            return
        }
        guard !dragged, layout.silhouette.contains(p) else { return }
        if action != .body && layout.control(at: p) != action { return }
        switch action {
        case .body: expand(!downWasOpen)
        case .page:
            setPage(vitals: !showsVitals)
            onWaveformVisibilityChange?()
            feedback()
        case .options: showMenu()
        default: performPlayerAction(action)
        }
    }

    private func performPlayerAction(_ action: Control) {
        if player.isLive {
            guard let item = player.live else { return }
            if action == .star {
                MediaItem.runningApp(for: item.bundleID, pid: item.processID)?.activate()
            } else if let command = item.command(for: action) {
                onCommand?(command)
            }
            return
        }
        switch action {
        case .playback: player.playing.toggle()
        case .next: skip(1)
        case .previous: skip(-1)
        case .star: player.toggleStar()
        default: return
        }
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private func seek(to p: CGPoint) {
        player.seek((p.x - layout.timeline.minX) / layout.timeline.width)
        wake()
    }

    private func skip(_ direction: Int) {
        guard !showsVitals else { return }
        if player.isLive {
            performPlayerAction(direction > 0 ? .next : .previous)
            return
        }
        let previous = player.index
        player.skip(direction)
        trackChanged(from: previous)
        wake()
    }

    private func trackChanged(from index: Int) {
        lastTrack = index
        motion.changeTrack()
    }

    private func feedback() {
        if haptics && !reduceMotion {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func expand(_ open: Bool) {
        if state.expanded != open {
            feedback()
            setPage(vitals: open && opensToVitals)
        }
        state.setExpanded(open)
        onWaveformVisibilityChange?()
        wake()
    }

    private var scroll = CGPoint.zero
    private var lastScroll: TimeInterval = 0
    private var handledScroll = false

    override func scrollWheel(with event: NSEvent) {
        guard (!videoActive || state.expanded), event.momentumPhase.isEmpty else { return }
        if event.phase.contains(.began) || event.timestamp - lastScroll > 0.25 {
            scroll = .zero
            handledScroll = false
        }
        lastScroll = event.timestamp
        guard !handledScroll else { return }
        let multiplier: CGFloat = (event.isDirectionInvertedFromDevice ? 1 : -1)
            * (event.hasPreciseScrollingDeltas ? 1 : 12)
        scroll.x += event.scrollingDeltaX * multiplier
        scroll.y += event.scrollingDeltaY * multiplier
        guard max(abs(scroll.x), abs(scroll.y)) >= 10 else { return }
        handledScroll = true
        if abs(scroll.x) > abs(scroll.y) { skip(scroll.x < 0 ? 1 : -1) }
        else { expand(scroll.y < 0) }
    }

    override func rightMouseDown(with event: NSEvent) { popMenu(event) }

    private func popMenu(_ event: NSEvent) {
        guard let optionsMenu else { return }
        menuVisible = true
        NSMenu.popUpContextMenu(optionsMenu, with: event, for: self)
        menuVisible = false
        updatePointer()
    }
}
