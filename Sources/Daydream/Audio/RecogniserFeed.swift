@preconcurrency import AVFoundation
import DaydreamCore
import Synchronization

/// The audio going into the recogniser, and when each part of it was recorded.
///
/// The recogniser times its words by the audio it has been handed, counted from zero, a clock
/// that runs apart from the real one (see `AudioTimeline`). Everything handed over goes through
/// here, so the two are noted together and a word's time can be turned back into the moment it
/// was said. One feed per recogniser: a new recogniser starts its clock at zero again.
///
/// When asked, it also keeps the last two minutes of that audio, so a finished turn can be read
/// again as a whole (see `keepRecentAudio`).
final class RecogniserFeed: Sendable {
    private let deliver: @Sendable (AVAudioPCMBuffer) -> Void
    private let finished: @Sendable () -> Void
    private let state = Mutex(State())

    private struct State {
        var timeline = AudioTimeline()
        /// The audio handed over lately, when it is being kept.
        var recent: TurnAudio?
        var samples = MonoSamples()
    }

    /// - Parameters:
    ///   - deliver: hands a buffer to the recogniser, in the format it asked for.
    ///   - finish: tells the recogniser no more audio is coming.
    init(deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void, finish: @escaping @Sendable () -> Void) {
        self.deliver = deliver
        self.finished = finish
    }

    /// Hands a buffer to the recogniser; `recordedAt` is when its first sample was recorded
    /// (host seconds, see `HostClock`).
    func yield(_ buffer: AVAudioPCMBuffer, recordedAt: Double) {
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        // Noted and handed over under one lock, so the timeline is in the order the recogniser hears.
        state.withLock { state in
            state.timeline.append(duration: duration, recordedAt: recordedAt)
            deliver(buffer)
            if state.recent != nil {
                let samples = state.samples.of(buffer)
                state.recent?.append(samples)
            }
        }
    }

    func finish() {
        finished()
    }

    /// When the audio the recogniser places at `seconds` was recorded (host seconds).
    func recordedAt(audio seconds: Double) -> Double? {
        state.withLock { $0.timeline.recordedAt(audio: seconds) }
    }

    /// From now on, keeps what is handed over (as 16 kHz mono) for `takeTurn`.
    func keepRecentAudio() {
        state.withLock { if $0.recent == nil { $0.recent = TurnAudio(sampleRate: MonoSamples.rate) } }
    }

    /// The audio of the turn that ends now, from `from` seconds on the recogniser's clock (when
    /// its first word was said, if known) and never from before the previous turn; empty when
    /// audio isn't being kept.
    func takeTurn(from: Double?) -> [Float] {
        state.withLock { $0.recent?.take(from: from) ?? [] }
    }
}

/// Recogniser buffers as 16 kHz mono samples, the form Whisper reads.
struct MonoSamples {
    static let rate = 16000.0
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    /// For audio in any other form; made when the first such buffer arrives.
    private var converter: AVAudioConverter?

    mutating func of(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength)
        let format = buffer.format
        if format.sampleRate == Self.rate, format.channelCount == 1 {
            if let floats = buffer.floatChannelData {
                return Array(UnsafeBufferPointer(start: floats[0], count: count))
            }
            if let integers = buffer.int16ChannelData {
                return UnsafeBufferPointer(start: integers[0], count: count).map { Float($0) / 32768 }
            }
        }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: Self.format)
            converter?.primeMethod = .none
        }
        guard let converter, let converted = AudioGlue.convert(buffer, using: converter, to: Self.format),
              let floats = converted.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: floats[0], count: Int(converted.frameLength)))
    }
}
