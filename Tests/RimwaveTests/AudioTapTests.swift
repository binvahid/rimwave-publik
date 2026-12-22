import Testing
import CoreAudio
import Foundation
@testable import Rimwave

struct AudioTapTests {
    @Test func selectsOnlyPlayersAndTheirOwnHelpers() {
        let outputs: [AudioSource.Output] = [
            .init(object: 301, bundle: "com.google.Chrome.helper", pid: 980),
            .init(object: 302, bundle: "com.spotify.client.helper", pid: 981),
            .init(object: 303, bundle: "com.apple.Music", pid: 982),
            .init(object: 304, bundle: "com.google.ChromeLookalike.helper", pid: 983)
        ]
        #expect(AudioSource(bundle: "com.google.Chrome.app.example", pid: 900).select(outputs) == [301])
        #expect(AudioSource(bundle: "com.spotify.client", pid: nil).select(outputs) == [302])
        #expect(AudioSource(bundle: "com.apple.Music", pid: 982).select(outputs) == [303])
        #expect(AudioSource(bundle: "other", pid: nil).select(outputs).isEmpty)
        #expect(AudioSource(bundle: "com.google.Chrome", pid: 999).select([]).isEmpty)
    }

    @Test func exactWebAppWinsOverSharedBrowser() {
        let source = AudioSource(bundle: "com.google.Chrome.app.music", pid: 19)
        let outputs: [AudioSource.Output] = [
            .init(object: 74, bundle: "com.google.Chrome", pid: 10),
            .init(object: 75, bundle: "com.google.Chrome.app.music", pid: 19)
        ]
        #expect(source.select(outputs) == [75])
    }

    @Test func staleAudioFallsToSilence() {
        let meter = LevelMeter()
        meter.publish(SIMD8<Float>(repeating: 0.9), now: 10)
        #expect(meter.levels(now: 10.05)[0] == 0.9)
        #expect(abs(meter.levels(now: 10.15)[0] - 0.6) < 0.01)
        #expect(meter.levels(now: 10.31) == .zero)
    }

    @Test func firstNoteWakesOnlyTheWaitingClock() {
        let meter = LevelMeter()
        let signal = DispatchSemaphore(value: 0)
        let note = SIMD8<Float>(0, 0, 0, 0, 0.4, 0, 0, 0)
        #expect(meter.wakeOnAudio(signal, now: 1))
        for _ in 0..<100 { meter.publish(.zero, now: 2) }
        #expect(signal.wait(timeout: .now()) == .timedOut)
        meter.publish(note, now: 3)
        meter.publish(note, now: 3.01)
        #expect(signal.wait(timeout: .now()) == .success)
        #expect(signal.wait(timeout: .now()) == .timedOut)
        #expect(meter.levels(now: 3.02) == note)
        // A note arriving between the display read and registration wins.
        #expect(!meter.wakeOnAudio(signal, now: 3.04))
        #expect(!meter.wakeOnAudio(signal, now: 3.15))
        #expect(meter.wakeOnAudio(signal, now: 3.32))
        meter.publish(note, now: 3.33)
        #expect(signal.wait(timeout: .now()) == .success)
    }

    @Test func oldClockCannotCancelANewWake() {
        let meter = LevelMeter()
        let old = DispatchSemaphore(value: 0), current = DispatchSemaphore(value: 0)
        #expect(meter.wakeOnAudio(old, now: 1))
        meter.cancelWake(old)
        meter.publish(.init(repeating: 1), now: 1.1)
        #expect(old.wait(timeout: .now()) == .timedOut)
        #expect(meter.wakeOnAudio(current, now: 2))
        meter.cancelWake(old)
        meter.publish(.init(repeating: 1), now: 2.1)
        #expect(current.wait(timeout: .now()) == .success)
    }

    @Test(arguments: [true, false])
    func audioCallbackReadsBothStereoFormats(interleaved: Bool) {
        let meter = LevelMeter()
        let input = TapInput(rate: 48000, meter: meter)
        let frames = 4800
        var samples = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let right = interleaved ? 2 * i + 1 : frames + i
            samples[right] = Float(sin(2 * Double.pi * 2500 * Double(i) / 48000)) * 0.5
        }
        let buffers = AudioBufferList.allocate(maximumBuffers: interleaved ? 1 : 2)
        defer { free(buffers.unsafeMutablePointer) }
        samples.withUnsafeMutableBytes { data in
            let bytes = data.count / buffers.count
            for i in buffers.indices {
                buffers[i] = AudioBuffer(mNumberChannels: interleaved ? 2 : 1, mDataByteSize: UInt32(bytes),
                                         mData: data.baseAddress!.advanced(by: i * bytes))
            }
            input.consume(buffers.unsafePointer)
        }
        let levels = meter.levels()
        #expect(levels[3] > 0.5)
        #expect(levels[0] == 0)
    }
}
