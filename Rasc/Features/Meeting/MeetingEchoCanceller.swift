import Accelerate
import Foundation

/// Takes the others out of what the microphone heard, after the fact.
///
/// Rasc has both sides of the echo: what this Mac played and what the microphone heard. For each utterance it
/// finds the filter (speakers, room, microphone) that turns the first into the second with the least left over,
/// and subtracts it. macOS can do this too, but only by making the microphone faint for the call itself.
struct MeetingEchoCanceller: Sendable {
    struct Result: Sendable {
        /// What the microphone heard, without what the filter explains.
        let samples: [Float]
        /// How much of the microphone's energy is the others: 0 when it has nothing to do with them, near 1 for a
        /// clean echo. Each half is judged with a filter learned from the other one, so chance explains nothing.
        let explained: Float
    }

    /// The echo's first arrival (about 50 ms) and the room after it.
    let taps: Int
    private static let decisionFactor = 4

    /// The last utterances' part of the equations: a short one alone says too little about the room.
    private var fullPast: Equations?
    private var decisionPast: Equations?

    init(sampleRate: Int = 16_000) {
        taps = sampleRate * 22 / 100
    }

    /// `reference` is what was played, beginning `taps` samples before `heard`.
    mutating func cancel(_ heard: [Float], reference: [Float]) -> Result {
        guard heard.count > taps / 2, reference.count == heard.count + taps else { return Result(samples: heard, explained: 0) }

        let factor = Self.decisionFactor
        let y = MeetingEchoGuard.decimateBoxcar(heard, factor: factor)
        let x = MeetingEchoGuard.decimateBoxcar(reference, factor: factor)
        let explained = explainedByTheOtherHalf(y, x, taps: taps / factor)

        let now = Equations(heard: heard, reference: reference, taps: taps)
        let filter = now.adding(fullPast).solved()
        fullPast = explained > 0.3 ? now.adding(fullPast, weight: 0.5) : fullPast
        let echo = Self.convolve(reference, filter, count: heard.count)
        let left = vDSP.subtract(heard, echo)
        // Taking out far more than the others can predict means the filter learned this person's own voice.
        let total = vDSP.sumOfSquares(heard), removed = total > 0 ? 1 - vDSP.sumOfSquares(left) / total : 0
        return Result(samples: removed > 0 && removed < 10 * explained ? left : heard, explained: explained)
    }

    /// Another microphone or other speakers.
    mutating func forget() {
        fullPast = nil
        decisionPast = nil
    }

    private mutating func explainedByTheOtherHalf(_ y: [Float], _ x: [Float], taps: Int) -> Float {
        let count = min(y.count, x.count - taps), half = count / 2
        guard half > taps / 4 else { return 0 }
        let parts = [0..<half, half..<count].map { (Array(y[$0]), Array(x[$0.lowerBound..<$0.upperBound + taps])) }
        let equations = parts.map { Equations(heard: $0.0, reference: $0.1, taps: taps) }
        var total: Float = 0, left: Float = 0
        for (index, part) in parts.enumerated() {
            let filter = equations[1 - index].adding(decisionPast).solved()
            let echo = Self.convolve(part.1, filter, count: part.0.count)
            // How loud the echo is may have changed; what counts is whether it has its shape.
            let energy = vDSP.sumOfSquares(echo)
            let gain = energy > 0 ? max(0, vDSP.dot(part.0, echo) / energy) : 0
            total += vDSP.sumOfSquares(part.0)
            left += vDSP.sumOfSquares(vDSP.subtract(part.0, vDSP.multiply(gain, echo)))
        }
        let explained = total > 0 ? max(0, 1 - left / total) : 0
        if explained > 0.3 { decisionPast = equations[0].adding(equations[1]).adding(decisionPast, weight: 0.5) }
        return explained
    }

    /// Least squares for a filter of `taps` samples: how the reference relates to itself and to what was heard.
    private struct Equations: Sendable {
        /// Keeps silent frequencies from asking for a huge filter.
        private static let loading = 1.0005

        var own: [Double]
        var shared: [Double]

        init(heard: [Float], reference: [Float], taps: Int) {
            // reference[taps + n - lag] is what was played `lag` samples before heard[n].
            let size = FFT.size(for: reference.count + taps)
            let fft = FFT(size: size)
            let x = fft.spectrum(reference)
            let y = fft.spectrum([Float](repeating: 0, count: taps) + heard)
            own = fft.correlation(x, x, count: taps)
            shared = fft.correlation(x, y, count: taps)
        }

        private init(own: [Double], shared: [Double]) { (self.own, self.shared) = (own, shared) }

        func adding(_ other: Equations?, weight: Double = 1) -> Equations {
            guard let other else { return self }
            return Equations(
                own: vDSP.add(own, vDSP.multiply(weight, other.own)), shared: vDSP.add(shared, vDSP.multiply(weight, other.shared))
            )
        }

        /// Levinson's recursion for the symmetric Toeplitz system `own * filter = shared`.
        func solved() -> [Float] {
            let count = own.count
            guard own[0] > 0 else { return [Float](repeating: 0, count: count) }
            var r = own
            r.reverse()
            var a = [Double](repeating: 0, count: count), flipped = a, x = a
            a[0] = 1
            var error = own[0] * Self.loading
            x[0] = shared[0] / error
            // Pointers, because this runs millions of times and an unoptimized build has to keep up too.
            r.withUnsafeBufferPointer { r in a.withUnsafeMutableBufferPointer { a in
                flipped.withUnsafeMutableBufferPointer { flipped in x.withUnsafeMutableBufferPointer { x in
                    let a = a.baseAddress!, flipped = flipped.baseAddress!, x = x.baseAddress!
                    for order in 1..<count {
                        let length = vDSP_Length(order), next = vDSP_Length(order + 1)
                        // How the reference relates to itself `order` ... 1 samples apart.
                        let lags = r.baseAddress! + (count - 1 - order)
                        var sum = 0.0
                        vDSP_dotprD(a, 1, lags, 1, &sum, length)
                        var reflection = -sum / error
                        flipped.update(from: a, count: order + 1)
                        vDSP_vrvrsD(flipped, 1, next)
                        vDSP_vsmaD(flipped, 1, &reflection, a, 1, a, 1, next)
                        error *= 1 - reflection * reflection
                        guard error > 0 else { break }
                        vDSP_dotprD(x, 1, lags, 1, &sum, length)
                        var step = (shared[order] - sum) / error
                        flipped.update(from: a, count: order + 1)
                        vDSP_vrvrsD(flipped, 1, next)
                        vDSP_vsmaD(flipped, 1, &step, x, 1, x, 1, next)
                    }
                } }
            } }
            return vDSP.doubleToFloat(x)
        }
    }

    /// `result[n]` is the echo in `heard[n]`.
    private static func convolve(_ reference: [Float], _ filter: [Float], count: Int) -> [Float] {
        let fft = FFT(size: FFT.size(for: reference.count + filter.count))
        return Array(fft.product(fft.spectrum(reference), fft.spectrum(filter))[filter.count..<filter.count + count])
    }

    /// A real transform of a zero-padded signal.
    private struct FFT {
        struct Spectrum {
            var real: [Float], imaginary: [Float]

            mutating func withSplit(_ body: (inout DSPSplitComplex) -> Void) {
                real.withUnsafeMutableBufferPointer { real in
                    imaginary.withUnsafeMutableBufferPointer { imaginary in
                        var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                        body(&split)
                    }
                }
            }
        }

        let size: Int
        private let transform: vDSP.FFT<DSPSplitComplex>

        static func size(for count: Int) -> Int { 1 << Int(ceil(log2(Double(max(16, count))))) }

        init(size: Int) {
            self.size = size
            transform = vDSP.FFT(log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2, ofType: DSPSplitComplex.self)!
        }

        func spectrum(_ samples: [Float]) -> Spectrum {
            var result = Spectrum(real: .init(repeating: 0, count: size / 2), imaginary: .init(repeating: 0, count: size / 2))
            let padded = samples + [Float](repeating: 0, count: size - samples.count)
            result.withSplit { split in
                padded.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2)) }
                transform.forward(input: split, output: &split)
            }
            return result
        }

        func product(_ a: Spectrum, _ b: Spectrum, conjugatingFirst: Bool = false) -> [Float] {
            var (a, b) = (a, b), out = Spectrum(real: .init(repeating: 0, count: size / 2), imaginary: .init(repeating: 0, count: size / 2))
            // The first bin packs two real numbers: the lowest and the highest frequency.
            let low = a.real[0] * b.real[0], high = a.imaginary[0] * b.imaginary[0]
            var samples = [Float](repeating: 0, count: size)
            a.withSplit { a in b.withSplit { b in out.withSplit { out in
                vDSP_zvmul(&a, 1, &b, 1, &out, 1, vDSP_Length(size / 2), conjugatingFirst ? -1 : 1)
                out.realp[0] = low
                out.imagp[0] = high
                transform.inverse(input: out, output: &out)
                samples.withUnsafeMutableBytes { vDSP_ztoc(&out, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(size / 2)) }
            } } }
            // Two forward transforms double the signal each, and the inverse adds `size`.
            return vDSP.multiply(1 / (4 * Float(size)), samples)
        }

        /// `result[lag]` is the sum of `a[n] * b[n + lag]`.
        func correlation(_ a: Spectrum, _ b: Spectrum, count: Int) -> [Double] {
            vDSP.floatToDouble(Array(product(a, b, conjugatingFirst: true)[0..<count]))
        }
    }
}
