import Foundation

/// The call's sounds, synthesized: no audio files, and the same on every Mac.
///
/// They are designed as one family, the way interface sounds usually are: one key (D major
/// pentatonic), two related instruments, and a meaning carried by direction — rising when a call
/// opens, falling when it closes. Each note is a struck bar or bell: partials that are *not*
/// whole multiples of the fundamental and that fade at different speeds, a tiny burst of noise
/// at the strike, and two voices a few cents apart. Width comes from the room, not from hard
/// panning: each ear gets its own early reflections and its own diffuse tail.
public nonisolated enum ChimeSynth {
    public enum Sound: String, Sendable, CaseIterable {
        case outgoingRing, incomingRing, connected, ended, sent, captured
    }

    public struct Stereo: Sendable {
        public var left: [Float]
        public var right: [Float]
    }

    enum Timbre {
        /// A soft wooden bar (marimba-like): warm, short.
        case bar
        /// Glass or a small bell: brighter, longer — it has to carry across a room.
        case bell

        /// (multiple of the fundamental, level, time constant in seconds)
        var partials: [(ratio: Double, level: Double, tau: Double)] {
            switch self {
            case .bar: [(1, 1, 0.45), (3.9, 0.35, 0.14), (9.2, 0.10, 0.06)]
            case .bell: [(1, 1, 0.52), (2.76, 0.45, 0.26), (5.40, 0.22, 0.13), (8.93, 0.10, 0.07)]
            }
        }
    }

    struct Note {
        var frequency: Double
        var start: Double
        /// -1 (left) … 1 (right). Kept small: the note stays near the middle.
        var pan: Double = 0
        var level: Double = 1
        /// Scales every partial's time constant: below 1 for short taps.
        var sustain: Double = 1
    }

    struct Design {
        var timbre: Timbre
        var notes: [Note]
        /// Peak level of the finished sound, 0…1.
        var peak: Double
        /// How much of the room is mixed in.
        var room: Double
    }

    // D major pentatonic.
    private static let d5 = 587.33, fSharp5 = 739.99, a5 = 880.0, d6 = 1174.66, b6 = 1975.53

    static func design(for sound: Sound) -> Design {
        switch sound {
        // A small bell figure that rises and comes home, drifting from left to right.
        case .incomingRing:
            Design(timbre: .bell, notes: [
                Note(frequency: a5, start: 0, pan: -0.3), Note(frequency: d6, start: 0.16, pan: -0.1, level: 0.9),
                Note(frequency: fSharp5, start: 0.32, pan: 0.1, level: 0.85), Note(frequency: a5, start: 0.5, pan: 0.3, level: 0.95),
            ], peak: 0.17, room: 0.16)
        // Two patient notes: "I'm trying to reach you."
        case .outgoingRing:
            Design(timbre: .bar, notes: [Note(frequency: d5, start: 0, pan: -0.1), Note(frequency: a5, start: 0.48, pan: 0.1, level: 0.85)],
                   peak: 0.15, room: 0.14)
        // Up a fifth: the line is open.
        case .connected:
            Design(timbre: .bar, notes: [Note(frequency: d5, start: 0, pan: -0.12), Note(frequency: a5, start: 0.12, pan: 0.12)],
                   peak: 0.14, room: 0.10)
        // Down a third, softer and shorter: the line is closed.
        case .ended:
            Design(timbre: .bar, notes: [Note(frequency: a5, start: 0, pan: 0.12, sustain: 0.7), Note(frequency: fSharp5, start: 0.1, pan: -0.12, level: 0.9, sustain: 0.7)],
                   peak: 0.12, room: 0.10)
        // One soft tap, almost dry: "got it".
        case .sent:
            Design(timbre: .bar, notes: [Note(frequency: fSharp5, start: 0, sustain: 0.3)], peak: 0.06, room: 0.03)
        // A tiny high tick: "captured".
        case .captured:
            Design(timbre: .bar, notes: [Note(frequency: b6, start: 0, sustain: 0.14)], peak: 0.04, room: 0.02)
        }
    }

    /// Both channels at `sampleRate`, samples in -1…1.
    public static func stereo(for sound: Sound, sampleRate: Double = 44_100) -> Stereo {
        let design = design(for: sound)
        let longest = design.timbre.partials.map(\.tau).max() ?? 0.4
        let noteLength = { (note: Note) in 3.2 * longest * note.sustain + 0.03 }
        let tail = 0.12 + 2.2 * design.room
        let duration = (design.notes.map { $0.start + noteLength($0) }.max() ?? 0) + tail
        let count = Int(duration * sampleRate)
        var left = [Double](repeating: 0, count: count)
        var right = [Double](repeating: 0, count: count)

        var noise = Noise(seed: 0x9E37_79B9)
        for note in design.notes {
            let first = Int(note.start * sampleRate)
            let length = Int(noteLength(note) * sampleRate)
            // Equal-power panning.
            let angle = (note.pan + 1) * .pi / 4
            let gainLeft = cos(angle), gainRight = sin(angle)
            var filteredNoise = 0.0
            for i in 0..<length where first + i < count {
                let t = Double(i) / sampleRate
                let attack = min(1, t / 0.002)
                let release = min(1, (Double(length - i) / sampleRate) / 0.03)
                var valueLeft = 0.0, valueRight = 0.0
                for (index, partial) in design.timbre.partials.enumerated() {
                    let frequency = note.frequency * partial.ratio
                    // Nothing harsh: partials near the top of hearing are simply left out.
                    guard frequency < 6_500 else { continue }
                    let envelope = partial.level * exp(-t / (partial.tau * note.sustain))
                    // Two voices three cents apart: a slow shimmer instead of a pure tone.
                    let voice = { (time: Double) in
                        (sin(2 * .pi * frequency * time) + 0.5 * sin(2 * .pi * frequency * 1.0017 * time)) / 1.5
                    }
                    valueLeft += envelope * voice(t)
                    // The upper partials reach the right ear a fraction of a millisecond later:
                    // enough to give the note width, too little to hear as an echo.
                    valueRight += envelope * voice(index == 0 ? t : max(0, t - 0.0003))
                }
                // The strike itself: three milliseconds of soft noise.
                if t < 0.003 {
                    filteredNoise += 0.35 * (noise.next() - filteredNoise)
                    let click = filteredNoise * 0.06 * (1 - t / 0.003)
                    valueLeft += click
                    valueRight += click
                }
                let shaped = attack * release * note.level
                left[first + i] += valueLeft * shaped * gainLeft
                right[first + i] += valueRight * shaped * gainRight
            }
        }

        // The room. Each ear hears its own early reflections and its own diffuse tail, fed from
        // the middle of the dry sound — which is what makes it wide without pulling it apart.
        let mid = zip(left, right).map { ($0 + $1) / 2 }
        let roomLeft = room(mid, reflections: [(0.007, 0.30), (0.013, 0.20), (0.019, 0.12)],
                            combs: [0.029, 0.037, 0.041, 0.053], sampleRate: sampleRate)
        let roomRight = room(mid, reflections: [(0.009, 0.30), (0.016, 0.18), (0.023, 0.10)],
                             combs: [0.031, 0.039, 0.043, 0.059], sampleRate: sampleRate)

        var outLeft = [Double](repeating: 0, count: count), outRight = outLeft
        var peak = 0.0
        for i in 0..<count {
            let fade = min(1, Double(count - i) / (0.06 * sampleRate))
            outLeft[i] = (left[i] + design.room * roomLeft[i]) * fade
            outRight[i] = (right[i] + design.room * roomRight[i]) * fade
            peak = max(peak, abs(outLeft[i]), abs(outRight[i]))
        }
        let scale = peak > 0 ? design.peak / peak : 0
        return Stereo(left: outLeft.map { Float($0 * scale) }, right: outRight.map { Float($0 * scale) })
    }

    /// The two channels summed: what a single speaker plays.
    public static func samples(for sound: Sound, sampleRate: Double = 44_100) -> [Float] {
        let stereo = stereo(for: sound, sampleRate: sampleRate)
        return zip(stereo.left, stereo.right).map { ($0 + $1) / 2 }
    }

    /// Early reflections plus a short diffuse tail (parallel damped feedback delays), 8 ms late.
    private static func room(_ input: [Double], reflections: [(delay: Double, gain: Double)], combs: [Double], sampleRate: Double) -> [Double] {
        let count = input.count
        var output = [Double](repeating: 0, count: count)
        let preDelay = Int(0.008 * sampleRate)
        var softened = [Double](repeating: 0, count: count)
        var state = 0.0
        for i in 0..<count {
            // Reflections come off soft surfaces: the top end is rolled off.
            state += 0.4 * (input[i] - state)
            softened[i] = state
        }
        for (delaySeconds, gain) in reflections {
            let delay = Int(delaySeconds * sampleRate)
            for i in delay..<count { output[i] += gain * softened[i - delay] }
        }
        for length in combs {
            let delay = Int(length * sampleRate)
            var line = [Double](repeating: 0, count: count)
            var damped = 0.0
            for i in 0..<count {
                let fed = i >= delay ? line[i - delay] : 0
                damped += 0.45 * (fed - damped)
                let source = i >= preDelay ? softened[i - preDelay] : 0
                line[i] = source + damped * 0.6
                output[i] += fed / Double(combs.count)
            }
        }
        return output
    }

    /// A fixed pseudo-random sequence, so a sound is the same every time it is rendered.
    private struct Noise {
        var state: UInt32
        init(seed: UInt32) { state = seed }
        mutating func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / Double(1 << 23) - 1
        }
    }
}
