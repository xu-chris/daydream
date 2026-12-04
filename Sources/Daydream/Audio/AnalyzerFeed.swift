@preconcurrency import AVFoundation
import DaydreamCore
import Speech
import Synchronization

/// The audio going into the recogniser, and when each part of it was recorded.
///
/// The recogniser times its words by the audio it has been handed, counted from zero, a clock
/// that runs apart from the real one (see `AudioTimeline`). Everything handed over goes through
/// here, so the two are noted together and a word's time can be turned back into the moment it
/// was said. One feed per recogniser: a new recogniser starts its clock at zero again.
final class AnalyzerFeed: Sendable {
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let timeline = Mutex(AudioTimeline())

    init(_ continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.continuation = continuation
    }

    /// Hands a buffer to the recogniser; `recordedAt` is when its first sample was recorded
    /// (host seconds, see `HostClock`).
    func yield(_ buffer: AVAudioPCMBuffer, recordedAt: Double) {
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        // Noted and handed over under one lock, so the timeline is in the order the recogniser hears.
        timeline.withLock { timeline in
            timeline.append(duration: duration, recordedAt: recordedAt)
            continuation.yield(AnalyzerInput(buffer: buffer))
        }
    }

    func finish() {
        continuation.finish()
    }

    /// When the audio the recogniser places at `seconds` was recorded (host seconds).
    func recordedAt(audio seconds: Double) -> Double? {
        timeline.withLock { $0.recordedAt(audio: seconds) }
    }
}
