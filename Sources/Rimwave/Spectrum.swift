import Darwin

/// Stateful, single-audio-thread analyzer. The first five lanes are bass to
/// treble. Callers can copy the fixed-size result after each input buffer.
final class Spectrum {
    private typealias Bands = SIMD8<Float>
    // Private storage lets Swift statically prove exclusive access in release
    // builds, keeping the runtime's dynamic access checks off the audio thread.
    private var output = Bands.zero
    var levels: SIMD8<Float> { output }

    /// Five parallel constant-peak bandpasses. Two cascaded sections sharpen
    /// separation without requiring a long FFT window to resolve the bass.
    private struct Coefficients {
        var b0 = Bands.zero
        var a1 = Bands.zero
        var negA2 = Bands.zero

        init(rate: Double) {
            // About 75, 240, 775, 2490, 8000 Hz at normal device rates.
            let highest = min(8000, rate * 0.38)
            for band in 0..<5 {
                let hz = 75 * pow(highest / 75, Double(band) / 4)
                let omega = 2 * Double.pi * hz / rate
                let alpha = sin(omega) / (2 * 0.86)  // Q = 0.86
                b0[band] = Float(alpha / (1 + alpha))
                a1[band] = Float(-2 * cos(omega) / (1 + alpha))
                // Fold the sign into the coefficient once for both cascades.
                negA2[band] = Float((alpha - 1) / (1 + alpha))
            }
        }
    }

    private struct Biquad {
        var z1 = Bands.zero
        var z2 = Bands.zero

        @inline(__always)
        mutating func process(_ sample: Bands, _ c: Coefficients) -> Bands {
            // Transposed direct form II, b1 = 0, b2 = -b0.
            let input = c.b0 * sample
            let output = input + z1
            z1 = z2 - c.a1 * output
            z2 = c.negA2 * output - input
            return output
        }
    }

    private struct Channel {
        var first = Biquad()
        var second = Biquad()

        @inline(__always)
        mutating func power(_ sample: Float, _ c: Coefficients) -> Bands {
            let filtered = first.process(Bands(repeating: sample), c)
            let output = second.process(filtered, c)
            return output * output
        }
    }

    private let coefficients: Coefficients
    private let window: Int
    private let release: Float
    private let emphasis = Bands(0, 0, 1, 4, 7, 0, 0, 0)
    private var leftChannel = Channel()
    private var rightChannel = Channel()
    private var energy = Bands.zero
    private var peak: Float = 0
    private var gain: Float = 0
    private var count = 0

    init(sampleRate: Double) {
        let rate = (8000...768000).contains(sampleRate) ? sampleRate : 48000
        coefficients = Coefficients(rate: rate)
        window = Int((rate / 60).rounded())
        release = Float(exp(-Double(window) / (rate * 0.14)))
    }

    func ingest(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, stride: Int, frames: Int) {
        guard frames > 0, stride > 0 else { return }
        var start = 0
        while start < frames {
            let size = min(window - count, frames - start)
            let end = start + size
            // Keep filter state in registers between window boundaries.
            var lFilter = leftChannel, rFilter = rightChannel
            // Independent peaks let the CPU process both channels in parallel.
            var sum = energy, leftPeak = peak, rightPeak = peak
            for frame in start..<end {
                let offset = frame * stride
                let l = sanitized(left[offset])
                leftPeak = fmaxf(leftPeak, abs(l))
                let power = lFilter.power(l, coefficients)
                if let right {
                    let r = sanitized(right[offset])
                    rightPeak = fmaxf(rightPeak, abs(r))
                    // Combine power, not samples, so anti-phase content survives.
                    sum += (power + rFilter.power(r, coefficients)) * 0.5
                } else {
                    sum += power
                }
            }
            leftChannel = lFilter
            rightChannel = rFilter
            energy = sum
            peak = max(leftPeak, rightPeak)
            count += size
            if count == window { publish() }
            start = end
        }
    }

    @inline(__always)
    private func sanitized(_ sample: Float) -> Float {
        sample.isFinite ? min(4, max(-4, sample)) : 0
    }

    private func publish() {
        if peak < 0.00001 {
            // Prevent long denormal tails after a pause.
            leftChannel = Channel()
            rightChannel = Channel()
            energy = .zero
        } else if peak > 0.003 {
            // Slowly lift quiet material by at most 7 dB. Never chase silence.
            let target = min(7, max(-6, -8 - 10 * log10f(peak)))
            gain += (target - gain) * (target < gain ? 0.18 : 0.035)
        }
        for band in 0..<5 {
            // 10 log10(mean square) is equivalent to 20 log10(RMS).
            let db = 10 * log10f(max(1e-12, energy[band] / Float(window))) + gain + emphasis[band]
            let normalized = min(1, max(0, (db + 54) / 47))
            let target = normalized * sqrtf(normalized)
            let old = output[band]
            let level = target + (old - target) * (target > old ? 0.12 : release)
            output[band] = level < 0.008 ? 0 : level
        }
        count = 0
        peak = 0
        energy = .zero
    }
}
