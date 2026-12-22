import AppKit
import ApplicationServices
import IOKit.hidsystem

enum LevelAdjustment: Equatable {
    case step(up: Bool, fine: Bool)
    case toggleMute

    func target(from current: Double) -> Double {
        guard case let .step(up, fine) = self else { return current }
        let step = 1.0 / (fine ? 64.0 : 16.0)
        return min(1, max(0, current + (up ? step : -step)))
    }
}

/// Track only presses handled here, so releases and repeats for shortcuts
/// passed to macOS stay with macOS even if the modifiers change mid-press.
struct HUDKeyRouter {
    private var held: Set<Int32> = []

    mutating func handle(subtype: Int, data: Int, modifiers: NSEvent.ModifierFlags,
                         adjust: (HUD.Kind, LevelAdjustment) -> Bool) -> Bool {
        guard subtype == NX_SUBTYPE_AUX_CONTROL_BUTTONS else { return false }
        let key = Int32((data >> 16) & 0xffff)
        let state = Int32((data >> 8) & 0xff)
        if state == NX_KEYUP { return held.remove(key) != nil }
        guard state == NX_KEYDOWN else { return false }
        let repeating = data & 1 != 0
        if repeating {
            guard held.contains(key) else { return false }
            if key == NX_KEYTYPE_MUTE { return true }
        }
        held.remove(key)
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        let fine = flags == [.option, .shift]
        guard flags.isEmpty || fine else { return false }
        let handled: Bool
        switch key {
        case NX_KEYTYPE_SOUND_UP, NX_KEYTYPE_SOUND_DOWN:
            handled = adjust(.sound, .step(up: key == NX_KEYTYPE_SOUND_UP, fine: fine))
        case NX_KEYTYPE_BRIGHTNESS_UP, NX_KEYTYPE_BRIGHTNESS_DOWN:
            handled = adjust(.display, .step(up: key == NX_KEYTYPE_BRIGHTNESS_UP, fine: fine))
        case NX_KEYTYPE_MUTE where !fine:
            handled = adjust(.sound, .toggleMute)
        default:
            return false
        }
        if handled { held.insert(key) }
        return handled
    }
}

/// A session-scoped filter for system-defined events only. No ordinary
/// keyboard events are requested. The hardware write must succeed before
/// deciding to consume the event, so failures preserve the native controls.
@MainActor
final class HUDKeys {
    enum Status { case off, needsPermission, unavailable, active }
    private(set) var status: Status = .off
    var adjust: ((HUD.Kind, LevelAdjustment) -> Bool)?
    private var router = HUDKeyRouter()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: Timer?

    func start(prompt: Bool = false) {
        if let port, CGEvent.tapIsEnabled(tap: port), AXIsProcessTrusted() { return }
        stop()
        if !AXIsProcessTrusted() {
            status = .needsPermission
            if prompt {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
            // Permission can be granted while Rimwave is running. Only retry
            // the check, never the prompt, until permission has been granted.
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    if AXIsProcessTrusted() { self.start() }
                }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            retry = timer
            return
        }

        let mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<HUDKeys>.fromOpaque(context).takeUnretainedValue()
            let consumed = MainActor.assumeIsolated { keys.consume(type, event: event) }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            status = .unavailable
            return
        }
        port = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        status = .active
    }

    func stop() {
        retry?.invalidate()
        retry = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        router = HUDKeyRouter()
        status = .off
    }

    private func consume(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout, let port {
            router = HUDKeyRouter()
            CGEvent.tapEnable(tap: port, enable: true)
            return false
        }
        if type == .tapDisabledByUserInput {
            stop()
            status = .unavailable
            return false
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let button = NSEvent(cgEvent: event), button.type == .systemDefined,
              let adjust else { return false }
        return router.handle(subtype: Int(button.subtype.rawValue), data: button.data1,
                             modifiers: button.modifierFlags, adjust: adjust)
    }
}
