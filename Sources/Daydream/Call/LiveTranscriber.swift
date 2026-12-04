@preconcurrency import AVFoundation
import DaydreamCore
import Speech
import os

/// Turns the user's voice into text while they speak, on this Mac.
@MainActor
protocol Recogniser: AnyObject {
    /// Starts listening, ending what ran before. Returns the audio format it wants and the feed
    /// that audio goes through.
    /// - Parameter onResult: called with (text, runs, isFinal). Volatile results replace the
    ///   previous volatile text; final results are appended to what was finalized before. `runs`
    ///   is the same text in the pieces the recogniser timed, each with when it was heard on the
    ///   recogniser's clock (`RecogniserFeed.recordedAt(audio:)` turns that into real time).
    func start(
        language: String,
        onResult: @escaping @MainActor (_ text: String, _ runs: [TimedRun], _ isFinal: Bool) -> Void
    ) async throws -> (format: AVAudioFormat, feed: RecogniserFeed)

    /// Asks the model to commit everything heard so far instead of waiting for more context.
    /// Called when the user pauses, so their turn can be handed over quickly and exactly once.
    func finalizeNow()

    func stop() async

    /// Seconds after the user starts to speak by which their first words have reached
    /// `onResult`: how long a cut-in waits for words before it is taken for a noise.
    var firstWordsWithin: TimeInterval { get }
}

/// Streaming on-device speech-to-text using Apple's SpeechAnalyzer.
/// Nothing leaves the Mac; volatile (in-progress) results arrive within a few hundred ms.
@MainActor
final class LiveTranscriber: Recogniser {
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    private var feed: RecogniserFeed?

    let firstWordsWithin: TimeInterval = 1.1

    func start(
        language: String,
        onResult: @escaping @MainActor (_ text: String, _ runs: [TimedRun], _ isFinal: Bool) -> Void
    ) async throws -> (format: AVAudioFormat, feed: RecogniserFeed) {
        // Starting over must end what ran before: otherwise the old analyzer keeps running, unowned.
        await stop()
        let wanted = Locale(identifier: language == "de" ? "de-DE" : "en-US")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw CallError.languageUnsupported(wanted.identifier)
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            // When each word was said: the text arrives about a second after the voice, and what
            // the user pointed at is looked up at the moment they said "here", not when it shows.
            attributeOptions: [.audioTimeRange]
        )

        // First use of a language downloads its model (a one-off, handled by the system).
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw CallError.noAudioFormat
        }

        // Keep the model loaded for the life of the app so later calls connect without a reload,
        // and run recognition at interactive priority.
        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        // Names the recogniser would otherwise mishear.
        let context = AnalysisContext()
        context.contextualStrings[.general] = ["Claude", "Daydream", "MCP", "Claude Code"]
        try? await analyzer.setContext(context)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        let feed = RecogniserFeed(
            deliver: { continuation.yield(AnalyzerInput(buffer: $0)) },
            finish: { continuation.finish() }
        )

        results = Task {
            do {
                for try await result in transcriber.results {
                    onResult(String(result.text.characters), Self.runs(of: result.text), result.isFinal)
                }
            } catch {
                Logger.daydream.error("Transcription stopped: \(error.localizedDescription, privacy: .public)")
            }
        }

        self.analyzer = analyzer
        self.feed = feed
        return (format, feed)
    }

    /// A result's text in the pieces the recogniser timed (usually a word each).
    private static func runs(of text: AttributedString) -> [TimedRun] {
        text.runs.map { run in
            TimedRun(String(text[run.range].characters), audio: run.audioTimeRange.flatMap(seconds))
        }
    }

    private static func seconds(_ range: CMTimeRange) -> Range<Double>? {
        guard range.isValid, range.start.isNumeric, range.duration.isNumeric else { return nil }
        let start = range.start.seconds
        return start ..< start + max(0, range.duration.seconds)
    }

    func finalizeNow() {
        guard let analyzer else { return }
        Task { try? await analyzer.finalize(through: nil) }
    }

    func stop() async {
        feed?.finish()
        feed = nil
        results?.cancel()
        results = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }
}
