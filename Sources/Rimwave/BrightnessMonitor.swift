import AppKit

private enum DisplayBrightness {
    typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
    private static func resolve<T>(_ name: String, as: T.Type) -> T? {
        guard let handle, let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: T.self)
    }

    private static let read = resolve("DisplayServicesGetBrightness", as: Read.self)
    private static let canChange = resolve("DisplayServicesCanChangeBrightness", as: CanChange.self)
    private static let write = resolve("DisplayServicesSetBrightness", as: Write.self)

    @MainActor static func current() -> BrightnessMonitor.Reading? {
        guard let read else { return nil }
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  CGDisplayIsBuiltin(id) != 0, CGDisplayIsActive(id) != 0, CGDisplayIsAsleep(id) == 0 else { continue }
            var level: Float = 0
            guard read(id, &level) == 0, (-0.001...1.001).contains(level) else { return nil }
            return (id, min(1, max(0, Double(level))))
        }
        return nil
    }

    static func apply(_ reading: BrightnessMonitor.Reading, target: Double) -> Bool {
        guard canChange?(reading.id) == true, let write else { return false }
        return Float(target) == Float(reading.level) || write(reading.id, Float(target)) == 0
    }
}

/// DisplayServices reports ambient-light corrections and manual changes alike.
/// Read on demand. Only a handled key can return a new HUD target to the app.
@MainActor
final class BrightnessMonitor {
    typealias Reading = (id: CGDirectDisplayID, level: Double)
    private let read: () -> Reading?
    private let apply: (Reading, Double) -> Bool
    private var running = false
    private var lastStep: (id: CGDirectDisplayID, target: Double, time: TimeInterval)?

    convenience init() {
        self.init(read: DisplayBrightness.current, apply: DisplayBrightness.apply)
    }

    init(read: @escaping () -> Reading?, apply: @escaping (Reading, Double) -> Bool) {
        self.read = read
        self.apply = apply
    }

    var current: Double? { running ? read()?.level : nil }

    func start() { running = true }

    func stop() {
        running = false
        lastStep = nil
    }

    /// Return nil to let macOS handle an unsupported or unsuccessful adjustment.
    func adjust(_ adjustment: LevelAdjustment, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Double? {
        guard running, case .step = adjustment, var reading = read() else {
            lastStep = nil
            return nil
        }
        // The getter can lag a successful write. Accumulate rapid repeats only
        // on the same display, then use the live level on the next keypress.
        if let lastStep, lastStep.id == reading.id, now - lastStep.time < 0.15 {
            reading.level = lastStep.target
        }
        let target = adjustment.target(from: reading.level)
        guard apply(reading, target) else {
            lastStep = nil
            return nil
        }
        lastStep = (reading.id, target, now)
        return target
    }
}
