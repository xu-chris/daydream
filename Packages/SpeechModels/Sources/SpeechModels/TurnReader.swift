import DaydreamWhisper
import Foundation

/// Whisper large-v3-turbo through whisper.cpp: reads a whole finished turn again, more
/// accurately than a streaming recogniser could while it was spoken. The model stays loaded; the
/// actor keeps whisper.cpp's context to one caller at a time.
public actor TurnReader {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private let model: OpaquePointer
    /// The model's address, for `LoadedModels`.
    private nonisolated let id: UInt

    /// Loads the model (a whisper.cpp `.bin` file) onto the GPU, which takes a moment.
    public init(model path: String) throws {
        guard let model = dw_open(path) else { throw Failure(description: "whisper.cpp could not load \(path)") }
        self.model = model
        id = UInt(bitPattern: Int(bitPattern: UnsafeRawPointer(model)))
        LoadedModels.add(id) { [id] in dw_close(OpaquePointer(bitPattern: id)) }
    }

    deinit {
        LoadedModels.release(id)
    }

    /// The text of 16 kHz mono audio, or nil when Whisper failed. `language` as "de"; `window` is
    /// whisper.cpp's `audio_ctx` (see `WhisperWindow`).
    public func read(_ samples: [Float], language: String, window: Int32) -> String? {
        guard !samples.isEmpty else { return nil }
        let text = samples.withUnsafeBufferPointer {
            dw_transcribe(model, $0.baseAddress, Int32($0.count), language, window)
        }
        guard let text else { return nil }
        defer { dw_free_text(text) }
        return String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
