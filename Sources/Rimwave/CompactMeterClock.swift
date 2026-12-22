import AppKit
import QuartzCore

/// While the compact meter is already ticking, use its frames to detect an
/// approach from elsewhere on the desktop. The larger exit margin prevents
/// repeatedly reinstalling tracking along the edge. Exact hit tests stay on main.
struct PointerProximity {
    let panel: CGRect
    private(set) var tracking = true

    mutating func update(at point: CGPoint, sleeping: Bool) -> Bool {
        let margin: CGFloat = tracking ? 128 : 64
        let next = sleeping || panel.insetBy(dx: -margin, dy: -margin).contains(point)
        guard next != tracking else { return false }
        tracking = next
        return true
    }
}

/// The only work left during compact playback is to update five leaf layers.
/// The main thread hands them to this display link until the next interaction.
/// The lock serializes that handoff with the entire live transaction. AppKit
/// views, the rest of the layer tree and the player's state stay on main.
final class CompactMeterClock: NSObject, @unchecked Sendable {
    private let bars: [CALayer]
    private let meter: LevelMeter
    private let lock = NSLock()
    private let resume = DispatchSemaphore(value: 0)
    private var running = true
    private var sleeping = false
    private var loop: CFRunLoop?
    private var link: CADisplayLink!
    private var levels: SIMD8<Float>
    private var balanced: BalancedMeter?
    private var wave: TimelineWave
    private var lastTick: TimeInterval
    private var lastSound: TimeInterval
    private var proximity: PointerProximity?
    private var onTracking: (@MainActor (CompactMeterClock, Bool) -> Void)?

    @MainActor
    init(screen: NSScreen, bars: [CALayer], meter: LevelMeter, levels: SIMD8<Float>,
         wave: TimelineWave, now: TimeInterval, mode: WaveformMode) {
        self.bars = bars
        self.meter = meter
        self.levels = levels
        self.balanced = mode == .balanced ? BalancedMeter(levels) : nil
        self.wave = wave
        self.lastTick = now
        self.lastSound = now
        super.init()
        link = screen.displayLink(target: self, selector: #selector(tick))
        let fps = mode == .balanced ? BalancedMeter.rate : Float(min(60, max(30, screen.maximumFramesPerSecond)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        let worker = Thread { [self] in run() }
        worker.name = "Rimwave compact meter"
        worker.qualityOfService = .userInteractive
        worker.start()
    }

    @MainActor
    func trackApproach(to panel: CGRect, change: @escaping @MainActor (CompactMeterClock, Bool) -> Void) {
        lock.withLock {
            proximity = PointerProximity(panel: panel)
            onTracking = change
        }
    }

    private func updateTracking() {
        guard let onTracking, proximity?.update(at: NSEvent.mouseLocation, sleeping: sleeping) == true,
              let tracking = proximity?.tracking else { return }
        DispatchQueue.main.async { [weak self] in
            if let self { onTracking(self, tracking) }
        }
    }

    private func run() {
        link.add(to: .current, forMode: .default)
        let start = lock.withLock {
            loop = CFRunLoopGetCurrent()
            return running
        }
        if start {
            while true {
                CFRunLoopRun()
                guard lock.withLock({ running && sleeping }) else { break }
                resume.wait()
                let restart = lock.withLock {
                    guard running else { return false }
                    sleeping = false
                    let now = CACurrentMediaTime()
                    advanceWave(to: now, levels: .zero)
                    lastSound = now
                    link.isPaused = false
                    return true
                }
                guard restart else { break }
            }
        }
        link.invalidate()
    }

    private func advanceWave(to now: TimeInterval, levels: SIMD8<Float>) {
        wave.advance(dt: max(0, now - lastTick), playing: true, scrubbing: false,
                     reduceMotion: false, levels: levels)
        lastTick = now
    }

    @objc private func tick(_ sender: CADisplayLink) {
        autoreleasepool {
            lock.withLock {
                guard running else { return }
                defer { updateTracking() }
                let now = CACurrentMediaTime()
                let next = balanced == nil ? meter.levels(now: now) : meter.balancedTarget(now: now)
                // Maintain phase and the bass envelope for a seamless expansion.
                advanceWave(to: now, levels: next)
                // Keep short musical rests and the entire stale-input fade
                // display-synced. A silent player needs no repeating timer.
                if next != .zero {
                    lastSound = now
                } else if levels == .zero, now - lastSound >= 0.25,
                          meter.wakeOnAudio(resume, now: now) {
                    sleeping = true
                    sender.isPaused = true
                    CFRunLoopStop(CFRunLoopGetCurrent())
                    return
                }
                guard next != levels else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                MeterBar.update(bars, levels: next, previous: levels)
                balanced?.retarget(next, at: now)
                balanced?.animate(bars, previous: levels)
                CATransaction.commit()
                levels = next
            }
        }
    }

    /// Stop even on a sleeping display where another frame may never arrive.
    @MainActor
    func stop() -> (levels: SIMD8<Float>, wave: TimelineWave) {
        lock.withLock {
            running = false
            if sleeping {
                advanceWave(to: CACurrentMediaTime(), levels: .zero)
                meter.cancelWake(resume)
                resume.signal()
            } else if let loop {
                CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                    CFRunLoopStop(CFRunLoopGetCurrent())
                }
                CFRunLoopWakeUp(loop)
            }
            if let balanced { levels = balanced.stop(bars, at: CACurrentMediaTime()) }
            return (levels, wave)
        }
    }
}
