import CoreAudio
import Foundation
import os
import QuartzCore

/// Only band levels cross from the audio thread to the display. If the UI
/// happens to be reading, skip publishing that buffer instead of blocking I/O.
final class LevelMeter: Sendable {
    typealias Levels = SIMD8<Float>
    private struct Frame: Sendable {
        var values = Levels.zero
        var timestamp: Double = 0
        var wake: DispatchSemaphore?
        var peaks = Levels.zero
        var peakStart: Double?

        func levels(at now: Double) -> Levels {
            // A suspended or disconnected device can stop sending buffers
            // without sending silence first.
            let age = now - timestamp
            if age <= 0.075 { return values }
            if age >= 0.3 { return .zero }
            return values * Float((0.3 - age) / 0.225)
        }
    }
    private let frame = OSAllocatedUnfairLock(initialState: Frame())

    func publish(_ levels: Levels, now: Double = CACurrentMediaTime()) {
        _ = frame.withLockIfAvailable { sample in
            sample.values = levels
            sample.timestamp = now
            if let start = sample.peakStart {
                if now - start <= 2 * BalancedMeter.interval {
                    sample.peaks = pointwiseMax(sample.peaks, levels)
                } else {
                    // The renderer stopped consuming peaks (e.g. switched to Live).
                    sample.peakStart = nil
                }
            }
            if let wake = sample.wake, levels != .zero {
                sample.wake = nil
                wake.signal()
            }
        }
    }

    func levels(now: Double = CACurrentMediaTime()) -> Levels {
        frame.withLock { $0.levels(at: now) }
    }

    /// Only the active Balanced renderer drains this accumulator. Reading
    /// the status in Settings must never consume a transient.
    func balancedTarget(now: Double) -> Levels {
        frame.withLock { sample in
            defer {
                sample.peaks = .zero
                sample.peakStart = now
            }
            let current = sample.levels(at: now)
            guard let start = sample.peakStart, now >= start,
                  now - start <= 2 * BalancedMeter.interval, now - sample.timestamp <= 0.075
            else { return current }
            return pointwiseMax(current, sample.peaks)
        }
    }

    /// Recheck while registering, so a note arriving after the last display
    /// tick cannot strand the meter asleep. Only the compact renderer waits.
    func wakeOnAudio(_ signal: DispatchSemaphore, now: Double) -> Bool {
        frame.withLock { sample in
            guard sample.levels(at: now) == .zero else { return false }
            sample.wake = signal
            return true
        }
    }

    func cancelWake(_ signal: DispatchSemaphore) {
        frame.withLock { sample in
            if sample.wake === signal { sample.wake = nil }
        }
    }
}

/// AudioDeviceIOBlock supplies either two Float32 channels interleaved in
/// buffer zero or a separate buffer for each channel. No raw audio is retained.
final class TapInput {
    private let spectrum: Spectrum
    private let meter: LevelMeter

    init(rate: Double, meter: LevelMeter) {
        spectrum = Spectrum(sampleRate: rate)
        self.meter = meter
    }

    func consume(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard !buffers.isEmpty, let data = buffers[0].mData else { return }
        let channels = Int(buffers[0].mNumberChannels)
        guard channels == 1 || channels == 2 else { return }
        var frames = Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.stride * channels)
        let left = data.assumingMemoryBound(to: Float.self)
        var right: UnsafePointer<Float>?
        if channels == 2 {
            right = UnsafePointer(left.advanced(by: 1))
        } else if buffers.count > 1, buffers[1].mNumberChannels == 1, let second = buffers[1].mData {
            right = UnsafePointer(second.assumingMemoryBound(to: Float.self))
            frames = min(frames, Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.stride)
        }
        guard frames > 0 else { return }
        spectrum.ingest(left: left, right: right, stride: channels, frames: frames)
        meter.publish(spectrum.levels)
    }
}

@available(macOS 14.2, *)
private final class AudioTap {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?

    enum Failure: Error { case unavailable, unsupportedFormat }

    func start(processes: [AudioObjectID], meter: LevelMeter) throws {
        guard !processes.isEmpty else { throw Failure.unavailable }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Rimwave Live Waveform"
        description.isPrivate = true
        description.isExclusive = false
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { throw Failure.unavailable }

        var format = AudioStreamBasicDescription()
        guard AudioHardwareInfo.read(tap, kAudioTapPropertyFormat, &format),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              format.mSampleRate > 0 else { throw Failure.unsupportedFormat }

        // A private tap-only aggregate has no microphone or hardware outputs.
        // It never replaces the user's default sound device.
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Rimwave Live Waveform",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr else {
            throw Failure.unavailable
        }
        let input = TapInput(rate: format.mSampleRate, meter: meter)
        let result = AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, data, _, _, _ in
            input.consume(data)
        }
        guard result == noErr, let callback, AudioDeviceStart(device, callback) == noErr else {
            throw Failure.unavailable
        }
    }

    deinit {
        if let callback {
            AudioDeviceStop(device, callback)
            AudioDeviceDestroyIOProcID(device, callback)
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
    }
}

/// All HAL setup and teardown (including the first permission prompt) runs
/// away from the display link and the audio callback.
final class WaveformCapture {
    enum Status: Equatable { case off, waiting, running, unavailable, unsupported }
    private let queue = DispatchQueue(label: "local.island.waveform", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var session: AnyObject?
    private var route: [AudioObjectID] = []
    private let state = OSAllocatedUnfairLock(initialState: Status.off)
    var status: Status { state.withLock { $0 } }

    func follow(_ source: AudioSource?, meter: LevelMeter) {
        queue.async { [self] in
            reset()
            guard let source else { return }
            guard #available(macOS 14.2, *) else {
                state.withLock { $0 = .unsupported }
                return
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.resolve(source, meter: meter) }
            // Helpers and output devices can change without a new media session.
            timer.schedule(deadline: .now(), repeating: 2.0, leeway: .milliseconds(200))
            self.timer = timer
            timer.resume()
        }
    }

    @available(macOS 14.2, *)
    private func resolve(_ source: AudioSource, meter: LevelMeter) {
        let ids = source.select(AudioHardwareInfo.outputs())
        let newRoute = ids + [AudioHardwareInfo.outputDevice()]
        guard route != newRoute else { return }
        session = nil
        route = newRoute
        state.withLock { $0 = .waiting }
        guard !ids.isEmpty else { return }
        do {
            let tap = AudioTap()
            try tap.start(processes: ids, meter: meter)
            session = tap
            state.withLock { $0 = .running }
        } catch {
            // Don't repeatedly request access on a refusal. A source change or
            // explicit retry will make a fresh attempt.
            state.withLock { $0 = .unavailable }
        }
    }

    private func reset() {
        timer?.cancel()
        timer = nil
        session = nil
        route = []
        state.withLock { $0 = .off }
    }

    func stop() { queue.sync { reset() } }
}
