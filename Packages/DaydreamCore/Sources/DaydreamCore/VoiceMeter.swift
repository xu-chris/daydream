import Foundation

/// What the level bars show while the voice speaks: the speech's waveform split into four bands,
/// low to high, as an audio player's equalizer shows it. One value per band per 20 ms of playback.
///
/// The speech is measured as it is queued, which is before it plays: the voice is made faster
/// than it is spoken. So the bars only have to look up the moment that is playing — nothing is
/// recorded, and nothing waits. When playback runs dry because the next part isn't made yet, the
/// player sits through silence; that silence is entered too, so the meter's timeline stays the
/// player's own and the bars stay with the voice after a gap.
public nonisolated struct VoiceMeter: Sendable {
    /// Centre frequencies, low to high: the voice's body, its vowels, their colour, its consonants.
    static let centres: [Double] = [220, 550, 1_300, 3_200]
    /// About one and a third octaves each, so the four together cover the voice without gaps.
    static let bandQ = 1.1
    /// How far below its loudest a band can be and still show (a bar's full travel).
    static let range: Float = 36

    public let sampleRate: Double
    /// Frames per value.
    public let window: Int
    /// Band loudness (RMS) per window, in playback order.
    private(set) var bands: [SIMD4<Float>] = []
    /// Loudness of the whole signal per window (what the measuring tool compares).
    private(set) var loudness: [Float] = []
    private var filters: [Biquad]
    private var bandSums = SIMD4<Double>()
    private var sum = 0.0
    private var filled = 0
    /// Each band's loudest window so far: a band is shown against its own peak, since a voice
    /// has far less energy up high than down low.
    private var peaks = SIMD4<Float>(repeating: 1e-5)

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        window = max(1, Int(sampleRate * 0.02))
        filters = Self.centres.map { Biquad(bandPassAt: $0, q: Self.bandQ, sampleRate: sampleRate) }
    }

    /// Frames entered so far, silence included: where the next queued sample will play.
    public var frames: Int { bands.count * window + filled }

    public mutating func append(_ samples: UnsafeBufferPointer<Float>) {
        for sample in samples {
            let x = Double(sample)
            sum += x * x
            for band in 0..<4 {
                let y = filters[band].process(x)
                bandSums[band] += y * y
            }
            filled += 1
            if filled == window { closeWindow() }
        }
    }

    public mutating func append(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { append($0) }
    }

    /// Playback that sat through silence: the timeline moves on by `count` frames.
    public mutating func appendSilence(frames count: Int) {
        guard count > 0 else { return }
        let zeros = [Float](repeating: 0, count: min(count, window))
        var left = count
        while left > 0 {
            let part = min(left, zeros.count)
            zeros.withUnsafeBufferPointer { append(UnsafeBufferPointer(rebasing: $0[0..<part])) }
            left -= part
        }
    }

    /// How high each bar stands at `frame` frames into playback, 0…1.
    ///
    /// A bar rises at once and falls over about a tenth of a second, like a meter's needle — so
    /// it shows each syllable without flickering between them.
    public func levels(atFrame frame: Int) -> SIMD4<Float> {
        let index = frame >= 0 ? frame / window : -1
        var held = SIMD4<Float>()
        for back in 0..<6 {
            let i = index - back
            guard i >= 0, i < bands.count else { continue }
            held = pointwiseMax(held, bands[i] * Float(pow(0.7, Double(back))))
        }
        var levels = SIMD4<Float>()
        for band in 0..<4 where held[band] > 0 {
            let below = 20 * log10(held[band] / peaks[band])
            levels[band] = min(1, max(0, 1 + below / Self.range))
        }
        return levels
    }

    /// The loudness of the whole signal at `frame`, as queued (0 outside what was queued).
    public func loudness(atFrame frame: Int) -> Float {
        let index = frame >= 0 ? frame / window : -1
        return index >= 0 && index < loudness.count ? loudness[index] : 0
    }

    private mutating func closeWindow() {
        let count = Double(window)
        let rms = SIMD4<Float>((bandSums / count).squareRoot())
        bands.append(rms)
        loudness.append(Float((sum / count).squareRoot()))
        peaks = pointwiseMax(peaks, rms)
        bandSums = .zero
        sum = 0
        filled = 0
    }
}

/// A two-pole band-pass filter (the audio EQ cookbook's, with 0 dB at its centre).
nonisolated struct Biquad: Sendable {
    private let b0, b2, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(bandPassAt frequency: Double, q: Double, sampleRate: Double) {
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * q)
        let a0 = 1 + alpha
        b0 = alpha / a0
        b2 = -alpha / a0
        a1 = -2 * cos(w0) / a0
        a2 = (1 - alpha) / a0
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x
        y2 = y1; y1 = y
        return y
    }
}
