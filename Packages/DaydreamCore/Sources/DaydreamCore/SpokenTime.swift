import Foundation

/// A piece of what the recogniser heard, and when it was heard on the recogniser's clock
/// (seconds of the audio it was handed, see `AudioTimeline`); nil where it gave no time.
public nonisolated struct TimedRun: Equatable, Sendable {
    public var text: String
    public var audio: Range<Double>?

    public init(_ text: String, audio: Range<Double>? = nil) {
        self.text = text
        self.audio = audio
    }
}

extension Deixis {
    /// When the last pointing word of a recogniser result was said, on the recogniser's clock.
    /// A run usually holds one word; one that holds several is shared out between them by length.
    /// Nil when there is no pointing word, or the run it is in carries no time.
    public static func lastPointingWord(in runs: [TimedRun]) -> Range<Double>? {
        let text = runs.map(\.text).joined()
        guard let word = text.matches(of: /[\p{L}\p{N}']+/).last(where: { words.contains($0.output.lowercased()) }) else {
            return nil
        }
        // Offsets in UTF-16, which add up exactly however the text was cut into runs.
        let first = word.range.lowerBound.utf16Offset(in: text)
        let last = word.range.upperBound.utf16Offset(in: text) - 1
        guard let start = time(ofCharacter: first, in: runs, through: false),
              let end = time(ofCharacter: last, in: runs, through: true) else { return nil }
        return start ..< max(start, end)
    }

    /// The moment the character at `position` begins (or, `through`, ends) within its run.
    private static func time(ofCharacter position: Int, in runs: [TimedRun], through: Bool) -> Double? {
        var runStart = 0
        for run in runs {
            let length = run.text.utf16.count
            defer { runStart += length }
            guard position < runStart + length else { continue }
            guard let audio = run.audio else { return nil }
            // Spaces at either end of a run take no time.
            let leading = run.text.prefix(while: \.isWhitespace).utf16.count
            let trailing = String(run.text.reversed().prefix(while: \.isWhitespace)).utf16.count
            let spoken = max(1, length - leading - trailing)
            let before = position - (runStart + leading) + (through ? 1 : 0)
            let share = min(1, max(0, Double(before) / Double(spoken)))
            return audio.lowerBound + share * (audio.upperBound - audio.lowerBound)
        }
        return nil
    }
}

/// Maps the recogniser's clock back to the clock the audio was recorded by.
///
/// The recogniser times what it hears by the audio it has been handed, counted from zero at the
/// first buffer. That is not the real clock: while the microphone is muted nothing is handed
/// over, a device change leaves a gap, and when the echo gate opens the audio it held back is
/// handed over on top of the silence that stood in for it. So every buffer is noted with when it
/// was recorded, and a time the recogniser reports is looked up here.
///
/// Times are plain seconds; which clock "recorded" means is up to the caller.
public nonisolated struct AudioTimeline: Sendable {
    /// Audio handed over in one piece, recorded without a break.
    struct Stretch: Equatable, Sendable {
        /// Where it starts on the recogniser's clock.
        var audioStart: Double
        /// When its first sample was recorded.
        var recordedAt: Double
        var duration: Double

        var audioEnd: Double { audioStart + duration }
    }

    private(set) var stretches: [Stretch] = []
    /// Seconds of audio handed over so far: "now" on the recogniser's clock.
    public private(set) var handedOver: Double = 0
    /// How far back, in seconds of audio, a time can still be looked up.
    public let memory: Double

    /// A buffer recorded within this much of where the previous one ended continues its stretch:
    /// more than the few samples a resampler holds back, less than any real gap.
    static let tolerance = 0.01

    public init(memory: Double = 30) {
        self.memory = memory
    }

    /// Notes a buffer handed to the recogniser: `duration` seconds of audio whose first sample
    /// was recorded at `recordedAt`.
    public mutating func append(duration: Double, recordedAt: Double) {
        guard duration > 0 else { return }
        if let last = stretches.last, abs(last.recordedAt + last.duration - recordedAt) <= Self.tolerance {
            stretches[stretches.count - 1].duration += duration
        } else {
            stretches.append(Stretch(audioStart: handedOver, recordedAt: recordedAt, duration: duration))
        }
        handedOver += duration
        // Forget what is too old to be asked about; the newest stretch always stays.
        let forgotten = stretches.prefix { $0.audioEnd < handedOver - memory }.count
        stretches.removeFirst(min(forgotten, stretches.count - 1))
    }

    /// When the audio the recogniser places at `seconds` was recorded; nil if it was never
    /// handed over or is too long ago.
    public func recordedAt(audio seconds: Double) -> Double? {
        guard let stretch = stretches.last(where: { $0.audioStart <= seconds }) else { return nil }
        // A time past the end of what was handed over (the recogniser rounds) is that end.
        return stretch.recordedAt + min(seconds - stretch.audioStart, stretch.duration)
    }
}
