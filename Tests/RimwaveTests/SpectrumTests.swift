import Darwin
import Testing
@testable import Rimwave

struct SpectrumTests {
    private func tone(_ frequency: Double, rate: Double = 48000, frames: Int = 4800,
                      amplitude: Float = 0.2) -> [Float] {
        (0..<frames).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    @Test(arguments: [44100.0, 48000.0, 96000.0])
    func isolatesAllFiveBands(rate: Double) {
        for (band, hz) in [75.0, 250, 800, 2500, 8000].enumerated() {
            let analyzer = Spectrum(sampleRate: rate)
            let samples = tone(hz, rate: rate, frames: Int(rate / 10))
            analyzer.ingest(left: samples, right: nil, stride: 1, frames: samples.count)
            let levels = analyzer.levels
            #expect(levels[band] > 0.5)
            for other in 0..<5 where other != band {
                #expect(levels[band] > levels[other] + 0.2)
            }
            #expect(levels[5] == 0 && levels[6] == 0 && levels[7] == 0)
        }
    }

    @Test func antiPhaseStereoAndUnevenBuffersMatchMono() {
        let mono = Spectrum(sampleRate: 48000)
        let stereo = Spectrum(sampleRate: 48000)
        let samples = tone(250)
        mono.ingest(left: samples, right: nil, stride: 1, frames: samples.count)
        let interleaved = samples.flatMap { [$0, -$0] }
        interleaved.withUnsafeBufferPointer { data in
            for offset in stride(from: 0, to: samples.count, by: 137) {
                let left = data.baseAddress! + offset * 2
                stereo.ingest(left: left, right: left + 1, stride: 2, frames: min(137, samples.count - offset))
            }
        }
        #expect(stereo.levels == mono.levels)
        #expect(stereo.levels[1] > 0.5)
    }

    @Test func rightChannelAloneIsAudible() {
        let analyzer = Spectrum(sampleRate: 48000)
        let samples = tone(8000)
        let silence = [Float](repeating: 0, count: samples.count)
        analyzer.ingest(left: silence, right: samples, stride: 1, frames: samples.count)
        #expect(analyzer.levels[4] > 0.6)
        #expect(analyzer.levels[0] < 0.1)
    }

    @Test func stereoPeakIsIndependentOfChannelOrderAndBufferBoundaries() {
        let whole = Spectrum(sampleRate: 48000), swapped = Spectrum(sampleRate: 48000)
        var loud = tone(800, frames: 800, amplitude: 0.03)
        loud[20] = 0.9
        let quiet = tone(250, frames: 800, amplitude: 0.01)
        whole.ingest(left: loud, right: quiet, stride: 1, frames: 800)
        quiet.withUnsafeBufferPointer { l in
            loud.withUnsafeBufferPointer { r in
                swapped.ingest(left: l.baseAddress!, right: r.baseAddress!, stride: 1, frames: 128)
                swapped.ingest(left: l.baseAddress! + 128, right: r.baseAddress! + 128, stride: 1, frames: 672)
            }
        }
        #expect(whole.levels[2] > 0)
        #expect(whole.levels == swapped.levels)
    }

    @Test func silenceResetInsideOneBufferMatchesSeparateWindows() {
        let combined = Spectrum(sampleRate: 48000), split = Spectrum(sampleRate: 48000)
        let silence = [Float](repeating: 0, count: 800)
        let left = tone(75, frames: 800) + silence + tone(800, frames: 800)
        let right = tone(250, frames: 800) + silence + tone(2500, frames: 800)
        combined.ingest(left: left, right: right, stride: 1, frames: left.count)
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                for i in [0, 800, 1600] {
                    split.ingest(left: l.baseAddress! + i, right: r.baseAddress! + i, stride: 1, frames: 800)
                }
            }
        }
        #expect(combined.levels == split.levels)
    }

    @Test func attacksWithinOneWindowThenDecaysToExactSilence() {
        let analyzer = Spectrum(sampleRate: 48000)
        let samples = tone(800, frames: 800)
        let pause = [Float](repeating: 0, count: 800)
        analyzer.ingest(left: samples, right: nil, stride: 1, frames: samples.count)
        let peak = analyzer.levels[2]
        #expect(peak > 0.5)
        for i in 1...48 {
            let prior = analyzer.levels[2]
            analyzer.ingest(left: pause, right: nil, stride: 1, frames: pause.count)
            #expect(analyzer.levels[2] <= prior)
            if i == 9 {
                // After 150ms approximately a third of the peak remains.
                #expect((0.28...0.4).contains(analyzer.levels[2] / peak))
            }
        }
        #expect(analyzer.levels == .zero)
    }

    @Test func broadbandNoiseIsVisibleButNoiseFloorStaysDark() {
        let analyzer = Spectrum(sampleRate: 48000)
        var seed: UInt32 = 7
        let noise: [Float] = (0..<9600).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed) / Float(UInt32.max) - 0.5
        }
        let quiet = noise.map { $0 * 0.0001 }
        analyzer.ingest(left: quiet, right: nil, stride: 1, frames: quiet.count)
        #expect(analyzer.levels == .zero)
        analyzer.ingest(left: noise, right: nil, stride: 1, frames: noise.count)
        for band in 0..<5 {
            #expect((0.04...1).contains(analyzer.levels[band]))
        }
    }

    @Test func malformedSamplesDoNotPoisonFilterState() {
        let analyzer = Spectrum(sampleRate: 48000)
        var samples = tone(800, amplitude: 1)
        samples[0] = .nan
        samples[1] = .infinity
        samples[2] = -.infinity
        analyzer.ingest(left: samples, right: nil, stride: 1, frames: samples.count)
        #expect(analyzer.levels[2] > 0.75)
        for band in 0..<5 {
            #expect((0...1).contains(analyzer.levels[band]))
        }
    }
}
