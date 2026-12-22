import Foundation

enum NotchOptions {
    static let animationSpeed = 0.7...1.4
    static let hoverDelay = 0.0...0.6
    static let expandedWidth = 340.0...396.0
    static let cornerRadius = 20.0...44.0
}

/// A closed-form damped spring. Keeping velocity between targets lets a new
/// gesture reverse an in-flight transition without waiting for it to finish.
struct Spring {
    var value: CGFloat
    private(set) var velocity: CGFloat = 0
    let response: CGFloat
    let damping: CGFloat

    init(_ value: CGFloat = 0, response: CGFloat = 0.355, damping: CGFloat = 0.81) {
        self.value = value
        self.response = response
        self.damping = damping
    }

    mutating func move(to target: CGFloat, dt: CGFloat, instantly: Bool = false) {
        if settled(at: target) { return }
        if instantly || dt > 1 {
            value = target
            velocity = 0
            return
        }
        let omega = 2 * CGFloat.pi / response
        let rate = omega * damping
        let frequency = omega * sqrt(1 - damping * damping)
        let decay = exp(-rate * dt)
        let c = cos(frequency * dt), s = sin(frequency * dt)
        let x = value - target
        value = target + decay * (x * c + (velocity + rate * x) / frequency * s)
        velocity = decay * (velocity * c - (rate * velocity + omega * omega * x) / frequency * s)
        if abs(value - target) < 0.0004 && abs(velocity) < 0.008 {
            value = target
            velocity = 0
        }
    }

    func settled(at target: CGFloat) -> Bool { value == target && velocity == 0 }
}

struct Interaction {
    var hoverEnabled = true
    var hoverDelay: Double = 0.18 {
        didSet {
            // Preserve time already spent hovering. An exit or preview uses a
            // separate delay and must keep its original deadline.
            if inside, !expanded, let deadline, hoverDelay != oldValue {
                self.deadline = deadline - oldValue + hoverDelay
            }
        }
    }
    var showActivity = true
    private(set) var inside = false
    private(set) var expanded = false
    private var suppressHover = false
    private(set) var deadline: TimeInterval?
    var waiting: Bool { deadline != nil }
    var peeking: Bool { inside && !expanded && !suppressHover }
    var visibleActivity: Bool { showActivity || expanded }

    mutating func pointer(inside newValue: Bool, now: TimeInterval) {
        guard newValue != inside else { return }
        inside = newValue
        suppressHover = false
        if inside {
            deadline = !expanded && hoverEnabled ? now + hoverDelay : nil
        } else {
            deadline = expanded ? now + 0.22 : nil
        }
    }

    mutating func advance(now: TimeInterval) {
        if let deadline, now >= deadline {
            setExpanded(inside && hoverEnabled)
        }
    }

    mutating func setExpanded(_ open: Bool) {
        deadline = nil
        expanded = open
        suppressHover = !open && inside
    }

    mutating func preview(now: TimeInterval, duration: TimeInterval = 2) {
        setExpanded(true)
        if !inside { deadline = now + duration }
    }
}

/// Two rolling surfaces above a flat progress track. Travel follows the display
/// clock, so a seek or a correction from Now Playing can't jump the animation.
struct TimelineWave {
    var animateTimeline = true
    private(set) var phase: CGFloat = 0
    private var backPhase: CGFloat = 0
    private var pulse: CGFloat = 0
    private(set) var strength = Spring(0, response: 0.32, damping: 0.9)
    private(set) var focus = Spring(0, response: 0.21, damping: 0.84)

    mutating func advance(dt: CGFloat, playing: Bool, scrubbing: Bool, reduceMotion: Bool,
                          hovering: Bool = false, levels: SIMD8<Float> = .zero) {
        focus.move(to: hovering || scrubbing ? 1 : 0, dt: dt, instantly: reduceMotion)
        let active = playing && animateTimeline && !scrubbing && !reduceMotion
        if active {
            let turn = 2 * CGFloat.pi
            phase = (phase + dt * 0.49 * turn).truncatingRemainder(dividingBy: turn)
            backPhase = (backPhase + dt * 0.31 * turn).truncatingRemainder(dividingBy: turn)
            // Give low notes a little extra lift, without making the handle bob.
            let bass = max(levels[0], levels[1])
            let energy = CGFloat(0.7 * bass + 0.3 * max(levels[2], levels[3], levels[4])).unit
            pulse += (energy - pulse) * (1 - exp(-dt / (energy > pulse ? 0.055 : 0.18)))
        }
        strength.move(to: active ? 1 : 0, dt: dt, instantly: reduceMotion || scrubbing || !animateTimeline)
        if strength.value == 0 { pulse = 0 }
    }

    /// Heights above the played fill. Keep both ends level, with a gentle
    /// start on short played segments and about three crests across a full bar.
    func heights(x: CGFloat, length: CGFloat, width: CGFloat) -> (front: CGFloat, back: CGFloat) {
        guard x > 0, x < length, width > 0, strength.value > 0 else { return (0, 0) }
        let u = x / length
        let envelope = 4 * u * (1 - u)
        let gain = strength.value.unit * length.fade(from: 4, to: max(5, width / 5)) * envelope * envelope
        let angle = 2 * CGFloat.pi * x / max(42, min(width / 3.25, length * 0.68))
        let crest = 0.5 + 0.5 * cos(angle - phase)
        let swell = 0.5 + 0.5 * cos(0.82 * angle - backPhase + 1.9)
        return (gain * (5.8 + 3.6 * pulse) * (0.19 + 0.81 * crest * crest),
                gain * (6.4 + 2.6 * pulse) * (0.22 + 0.78 * swell))
    }
}

struct Motion {
    var animationSpeed: Double = 1
    var expandedWidth: Double = 340
    var cornerRadius: Double = 36
    var hud = HUD()
    var timelineWave = TimelineWave()
    private(set) var vitals = Spring(response: 0.29, damping: 0.9)
    private(set) var open = Spring()
    private(set) var activity = Spring(response: 0.3, damping: 0.78)
    private(set) var peek = Spring(response: 0.21)
    private(set) var pressed = Spring(response: 0.18)
    private(set) var playback = Spring(1, response: 0.27)
    private(set) var track = Spring(1, response: 0.32, damping: 0.88)
    private(set) var moving = true

    mutating func changeTrack() { track = Spring(0, response: 0.32, damping: 0.88) }

    mutating func advance(
        _ state: Interaction, dt: CGFloat, pressing: Bool = false, playing: Bool = true,
        reduceMotion: Bool = false, now: TimeInterval = 0, scrubbing: Bool = false,
        hoveringTimeline: Bool = false, levels: SIMD8<Float> = .zero, showingVitals: Bool = false
    ) {
        // Media time, the progress wave and the HUD deadline use wall time.
        // Only the UI springs use the chosen animation speed.
        let step = dt > 1 ? dt : dt * animationSpeed
        hud.advance(now: now, dt: step, reduceMotion: reduceMotion)
        timelineWave.advance(dt: dt, playing: playing, scrubbing: scrubbing,
                             reduceMotion: reduceMotion, hovering: hoveringTimeline, levels: levels)
        let expansion: CGFloat = state.expanded ? 1 : 0
        let page: CGFloat = showingVitals ? 1 : 0
        vitals.move(to: page, dt: step, instantly: reduceMotion)
        let visible: CGFloat = state.visibleActivity ? 1 : 0
        let hover: CGFloat = state.peeking ? 1 : 0
        let press: CGFloat = pressing ? 1 : 0
        let play: CGFloat = playing ? 1 : 0
        open.move(to: expansion, dt: step, instantly: reduceMotion)
        activity.move(to: visible, dt: step, instantly: reduceMotion)
        peek.move(to: hover, dt: step, instantly: reduceMotion)
        pressed.move(to: press, dt: step, instantly: reduceMotion)
        playback.move(to: play, dt: step, instantly: reduceMotion)
        track.move(to: 1, dt: step, instantly: reduceMotion)
        moving = hud.moving || !vitals.settled(at: page)
            || timelineWave.strength.velocity != 0 || timelineWave.focus.velocity != 0
            || !open.settled(at: expansion) || !activity.settled(at: visible)
            || !peek.settled(at: hover) || !pressed.settled(at: press)
            || !playback.settled(at: play) || !track.settled(at: 1)
    }
}

extension CGFloat {
    var unit: CGFloat { Swift.min(1, Swift.max(0, self)) }

    func fade(from: CGFloat, to: CGFloat) -> CGFloat {
        let t = ((self - from) / (to - from)).unit
        return t * t * (3 - 2 * t)
    }
}
