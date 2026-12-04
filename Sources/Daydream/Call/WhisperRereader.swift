import DaydreamCore
import Foundation
import SpeechModels
import os

/// Whisper large-v3-turbo, downloaded in settings, reading each finished turn again before it
/// goes to the chat. Apple's recogniser still hears live, so turn-taking and pointing stay as
/// quick as they are; the chat gets Whisper's more accurate text, about 0.4 s later. Measured on
/// German and English turns, Whisper gets about one word in 15–25 wrong where Apple's gets one in
/// ten in German and one in three in English.
@MainActor
final class WhisperRereader {
    private let model: URL
    /// Loaded once and kept for the life of the app.
    private var loading: Task<TurnReader, Error>?

    init(model: URL) {
        self.model = model
    }

    /// Starts loading the model, so the first turn doesn't wait for it.
    func prepare() {
        guard loading == nil else { return }
        let path = model.path
        loading = Task { try await Self.load(path) }
    }

    /// Loading puts some 870 MB onto the GPU: not on the main thread.
    @concurrent private static func load(_ path: String) async throws -> TurnReader {
        try TurnReader(model: path)
    }

    /// The text of a turn's audio (16 kHz mono); nil when there was nothing to read or Whisper
    /// failed, and the live text should stand.
    func read(_ samples: [Float], language: String) async -> String? {
        guard !samples.isEmpty else { return nil }
        prepare()
        do {
            guard let reader = try await loading?.value else { return nil }
            let seconds = Double(samples.count) / MonoSamples.rate
            let text = await reader.read(samples, language: language, window: WhisperWindow.audioContext(seconds: seconds))
            return text?.isEmpty == false ? text : nil
        } catch {
            Logger.daydream.error("Whisper could not load: \(String(describing: error), privacy: .public)")
            // Try again next time, in case the file was only briefly unreadable.
            loading = nil
            return nil
        }
    }
}
