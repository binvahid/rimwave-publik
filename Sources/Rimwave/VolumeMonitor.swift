import AudioToolbox
import CoreAudio
import Foundation

/// Observes and adjusts the selected output's controls without starting audio I/O.
@MainActor
final class VolumeMonitor {
    var onChange: ((_ level: Double, _ muted: Bool) -> Void)?

    private typealias Address = AudioObjectPropertyAddress
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let defaultOutput = Address(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                        mScope: kAudioObjectPropertyScopeGlobal,
                                        mElement: kAudioObjectPropertyElementMain)
    private var systemListener: Listener?
    private var controls: [Listener] = []
    private var device: AudioDeviceID = kAudioObjectUnknown
    private var previous: (level: Double, muted: Bool)?
    var current: (level: Double, muted: Bool)? { previous }
    private var pending: DispatchWorkItem?

    func start() {
        guard systemListener == nil else { return }
        systemListener = Listener(system, defaultOutput) { [weak self] in self?.bindOutput() }
        bindOutput()
    }

    func stop() {
        systemListener = nil
        resetOutput()
    }

    func adjust(_ adjustment: LevelAdjustment) -> Bool {
        let id = device
        guard id != kAudioObjectUnknown, read(system, defaultOutput, UInt32.zero) == id else { return false }

        // Virtual main preserves the balance on devices with per-channel gains.
        // Never try to emulate it by writing the left and right channels separately.
        var volume: Address?
        var level: Double? = adjustment == .toggleMute ? previous?.level : nil
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            let address = output(selector)
            guard writable(id, address), let value = read(id, address, Float.zero),
                  value.isFinite, (0...1).contains(value) else { continue }
            volume = address
            level = Double(value)
            break
        }
        guard let level else { return false }

        // Check every required control before changing anything.
        var mute = output(kAudioDevicePropertyMute)
        let muted: Bool
        if AudioObjectHasProperty(id, &mute) {
            guard let value = read(id, mute, UInt32.zero) else { return false }
            muted = value != 0
        } else {
            guard adjustment != .toggleMute, previous?.muted != true else { return false }
            muted = false
        }
        if (muted || adjustment == .toggleMute) && !writable(id, mute) { return false }
        let next = Self.apply(adjustment, level: level, muted: muted) { change in
            guard self.read(self.system, self.defaultOutput, UInt32.zero) == id else { return false }
            switch change {
            case .level(let value):
                guard let volume else { return false }
                return self.write(id, volume, Float(value))
            case .mute(let value):
                return self.write(id, mute, UInt32(value ? 1 : 0))
            }
        }
        guard let next else { return false }
        previous = next
        onChange?(next.level, next.muted)
        return true
    }

    enum Change: Equatable { case level(Double), mute(Bool) }

    /// Stage a muted adjustment at the new level before allowing sound through.
    nonisolated static func apply(_ adjustment: LevelAdjustment, level: Double, muted: Bool,
                                  write: (Change) -> Bool) -> (level: Double, muted: Bool)? {
        if adjustment == .toggleMute {
            return write(.mute(!muted)) ? (level, !muted) : nil
        }
        let target = adjustment.target(from: level)
        if target != level && !write(.level(target)) { return nil }
        if muted && !write(.mute(false)) {
            if target != level { _ = write(.level(level)) }
            return nil
        }
        return (target, false)
    }

    private func resetOutput() {
        pending?.cancel()
        pending = nil
        controls.removeAll()
        previous = nil
        device = kAudioObjectUnknown
    }

    private func output(_ selector: AudioObjectPropertySelector, _ channel: UInt32 = 0) -> Address {
        Address(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
    }

    private func bindOutput() {
        resetOutput()
        guard systemListener != nil, let id = read(system, defaultOutput, UInt32.zero),
              id != kAudioObjectUnknown else { return }
        device = id

        // A USB interface can route stereo to a pair other than channels 1 and 2.
        let pair = read(id, output(kAudioDevicePropertyPreferredChannelsForStereo), (UInt32(1), UInt32(2)))
        let channels: Set<UInt32> = [0, pair?.0 ?? 1, pair?.1 ?? 2]
        var addresses = [output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)]
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
            addresses += channels.map { output(selector, $0) }
        }
        controls = addresses.compactMap { address in
            Listener(id, address) { [weak self] in self?.scheduleUpdate(for: id) }
        }
        // Switching built-in speakers to headphones can retain the same device ID.
        for selector in [kAudioDevicePropertyDataSource, kAudioDevicePropertyPreferredChannelsForStereo] {
            if let listener = Listener(id, output(selector), { [weak self] in self?.bindOutput() }) {
                controls.append(listener)
            }
        }
        sample() // Establish the baseline without displaying a HUD.
    }

    private func scheduleUpdate(for id: AudioDeviceID) {
        guard device == id, pending == nil else { return }
        // Stereo channel and mute notifications often arrive in the same burst.
        let update = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard self.read(self.system, self.defaultOutput, UInt32.zero) == id else { return }
            self.sample()
        }
        pending = update
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(12), execute: update)
    }

    private func sample() {
        var mainLevel: Float?, mainMute: Bool?
        var levels: [Float] = [], mutes: [Bool] = []
        for property in controls.map(\.address) {
            let main = property.mElement == kAudioObjectPropertyElementMain
            switch property.mSelector {
            case kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar:
                guard let value = read(device, property, Float.zero), value.isFinite else { continue }
                if main { mainLevel = mainLevel ?? value } else { levels.append(value) }
            case kAudioDevicePropertyMute:
                guard let value = read(device, property, UInt32.zero) else { continue }
                if main { mainMute = value != 0 } else { mutes.append(value != 0) }
            default:
                continue
            }
        }

        // Using the louder channel preserves the level when the balance is offset.
        let level = mainLevel ?? levels.max()
        let muted = mainMute ?? (mutes.isEmpty ? nil : mutes.allSatisfy { $0 })
        guard level != nil || muted != nil else { return }
        let next = (level: level.map { min(1, max(0, Double($0))) } ?? previous?.level ?? 1,
                    muted: muted ?? previous?.muted ?? false)
        let old = previous
        previous = next
        guard let old, abs(old.level - next.level) > 0.0001 || old.muted != next.muted else { return }
        onChange?(next.level, next.muted)
    }

    private func read<T>(_ id: AudioObjectID, _ address: Address, _ initial: T) -> T? {
        var property = address, value = initial
        var bytes = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &bytes, $0)
        }
        return status == noErr && bytes == MemoryLayout<T>.size ? value : nil
    }

    private func writable(_ id: AudioObjectID, _ address: Address) -> Bool {
        var property = address, settable = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &property)
            && AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
    }

    private func write<T>(_ id: AudioObjectID, _ address: Address, _ value: T) -> Bool {
        var property = address
        return withUnsafePointer(to: value) {
            AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }

    /// Removal must use the same block instance and queue as registration.
    private final class Listener {
        let id: AudioObjectID
        var address: Address
        let block: AudioObjectPropertyListenerBlock

        init?(_ id: AudioObjectID, _ property: Address, _ changed: @escaping @MainActor () -> Void) {
            var property = property
            guard AudioObjectHasProperty(id, &property) else { return nil }
            let callback: AudioObjectPropertyListenerBlock = { _, _ in
                MainActor.assumeIsolated { changed() }
            }
            guard AudioObjectAddPropertyListenerBlock(id, &property, .main, callback) == noErr else { return nil }
            self.id = id
            address = property
            block = callback
        }

        deinit {
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, block)
        }
    }
}
