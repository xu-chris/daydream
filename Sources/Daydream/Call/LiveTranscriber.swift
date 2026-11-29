@preconcurrency import AVFoundation
import Speech
import os

/// Streaming on-device speech-to-text using Apple's SpeechAnalyzer.
/// Nothing leaves the Mac; volatile (in-progress) results arrive within a few hundred ms.
@MainActor
final class LiveTranscriber {
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    private var input: AsyncStream<AnalyzerInput>.Continuation?

    /// - Parameter onResult: called with (text, isFinal). Volatile results replace the previous
    ///   volatile text; final results are appended to what was finalized before.
    func start(
        language: String,
        onResult: @escaping @MainActor (String, Bool) -> Void
    ) async throws -> (format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation) {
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
            attributeOptions: []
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

        results = Task {
            do {
                for try await result in transcriber.results {
                    onResult(String(result.text.characters), result.isFinal)
                }
            } catch {
                Logger.daydream.error("Transcription stopped: \(error.localizedDescription, privacy: .public)")
            }
        }

        self.analyzer = analyzer
        self.input = continuation
        return (format, continuation)
    }

    /// Asks the model to commit everything heard so far instead of waiting for more context.
    /// Called when the user pauses, so their turn can be handed over quickly and exactly once.
    func finalizeNow() {
        guard let analyzer else { return }
        Task { try? await analyzer.finalize(through: nil) }
    }

    func stop() async {
        input?.finish()
        input = nil
        results?.cancel()
        results = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }
}
