@preconcurrency import AVFoundation
import DaydreamCore
import SpeechModels
import os

/// Nemotron 3.5 streaming, downloaded in settings, hearing the user in place of Apple's
/// recogniser. Measured on German and English turns, it is about as accurate as Apple's in German
/// and far better in English, and its final text is there 70–90 ms after the user stops.
///
/// It runs one stream per stretch of speech: what the stream has heard so far is the volatile
/// result, and `finalizeNow` commits it as final and starts the next stream at once.
@MainActor
final class NemotronRecogniser: Recogniser {
    private let model: URL
    /// Loaded on the first call and kept for the life of the app, as Apple's model is.
    private var engine: StreamingRecogniser?
    private var listening: Task<Void, Never>?
    private var input: AsyncStream<Input>.Continuation?
    private var feed: RecogniserFeed?

    private enum Input: Sendable {
        case audio([Float])
        case finalize
    }

    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    /// How far the model looks ahead before a word is certain, in steps of 80 ms: 13 (1.04 s)
    /// measured as the most accurate in German, and finalising doesn't wait for it.
    private static let lookahead: Int32 = 13
    /// Silence each stream hears before the user: a cold stream loses its first word.
    private static let warmUp = [Float](repeating: 0, count: 8000)

    /// The model decodes a chunk of lookahead + 1 steps (1.12 s) at a time, and a word that
    /// starts just before a chunk ends comes out with the next one: two chunks and the decoding.
    /// Apple's recogniser has them within 1.1 s; waiting only that long, every cut-in heard by
    /// Nemotron was taken for a noise and the voice talked on over the user.
    let firstWordsWithin = 2 * Double(lookahead + 1) * 0.08 + 0.15

    init(model: URL) {
        self.model = model
    }

    func start(
        language: String,
        onResult: @escaping @MainActor (_ text: String, _ runs: [TimedRun], _ isFinal: Bool) -> Void
    ) async throws -> (format: AVAudioFormat, feed: RecogniserFeed) {
        await stop()
        let engine = try await loadedEngine()
        let locale = CallLanguage(storedValue: language).localeIdentifier
        try await Self.begin(engine, language: locale)

        let (stream, continuation) = AsyncStream<Input>.makeStream()
        let feed = RecogniserFeed(
            deliver: { buffer in
                guard let floats = buffer.floatChannelData else { return }
                continuation.yield(.audio(Array(UnsafeBufferPointer(start: floats[0], count: Int(buffer.frameLength)))))
            },
            finish: { continuation.finish() }
        )
        listening = Task {
            do {
                try await Self.listen(to: stream, with: engine, language: locale, report: onResult)
            } catch {
                Logger.daydream.error("Nemotron stopped: \(String(describing: error), privacy: .public)")
            }
        }
        input = continuation
        self.feed = feed
        return (Self.format, feed)
    }

    func finalizeNow() {
        input?.yield(.finalize)
    }

    func stop() async {
        feed?.finish()
        feed = nil
        input = nil
        listening?.cancel()
        await listening?.value
        listening = nil
    }

    private func loadedEngine() async throws -> StreamingRecogniser {
        if let engine { return engine }
        let engine = try await Self.load(model.path)
        self.engine = engine
        return engine
    }

    /// Loading puts some 750 MB onto the GPU: not on the main thread.
    @concurrent private static func load(_ path: String) async throws -> StreamingRecogniser {
        try StreamingRecogniser(model: path)
    }

    private static func begin(_ engine: StreamingRecogniser, language: String) async throws {
        try await engine.begin(language: language, lookahead: lookahead)
        _ = try await engine.feed(warmUp)
    }

    /// Hands the audio to the model as it arrives and reports what it heard, until the feed ends.
    private static func listen(
        to stream: AsyncStream<Input>, with engine: StreamingRecogniser, language: String,
        report: @MainActor (String, [TimedRun], Bool) -> Void
    ) async throws {
        /// Seconds of the user's audio handed over so far, and where the current stream began:
        /// the stream times its words from its own start, warm-up included.
        var handedOver = 0.0
        var streamStart = 0.0
        let warmUpSeconds = Double(warmUp.count) / format.sampleRate

        /// The pieces the model timed (words and parts of words) on the recogniser's clock.
        func runs(of heard: StreamingRecogniser.Heard) -> [TimedRun] {
            heard.pieces.map { piece in
                let start = streamStart + max(0, piece.start - warmUpSeconds)
                let end = streamStart + max(0, piece.end - warmUpSeconds)
                return TimedRun(piece.text, audio: start ..< max(start, end))
            }
        }

        for await input in stream {
            guard !Task.isCancelled else { break }
            switch input {
            case .audio(let samples):
                handedOver += Double(samples.count) / format.sampleRate
                if let heard = try await engine.feed(samples), !heard.text.isEmpty {
                    report(heard.text, runs(of: heard), false)
                }
            case .finalize:
                let heard = try await engine.finish()
                report(heard.text, runs(of: heard), true)
                try await begin(engine, language: language)
                streamStart = handedOver
            }
        }
        _ = try? await engine.finish()
    }
}
