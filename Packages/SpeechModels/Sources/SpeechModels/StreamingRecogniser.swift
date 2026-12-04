import CTranscribe
import Foundation

/// Nemotron 3.5 streaming through transcribe.cpp: the text while the user speaks, and when each
/// word was said.
///
/// One stream at a time: `begin` starts it, `feed` hands it audio as it is recorded, `finish`
/// commits what was heard and ends it. The model stays loaded between streams. transcribe.cpp's
/// session is not safe to share across threads, so it lives in this actor.
public actor StreamingRecogniser {
    /// A piece of what was heard, as the model timed it: a word or part of one, with the space
    /// before it if it starts a word, so the pieces put together give the text.
    public struct Piece: Sendable, Equatable {
        public var text: String
        /// Seconds from the start of the stream.
        public var start: Double
        public var end: Double
    }

    public struct Heard: Sendable, Equatable {
        public var text: String
        public var pieces: [Piece]
    }

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private let session: OpaquePointer
    /// The session's address, for `LoadedModels`.
    private nonisolated let id: UInt
    private var streaming = false

    /// Loads the model (a transcribe.cpp GGUF file) onto the GPU, which takes a moment.
    public init(model path: String) throws {
        var session: OpaquePointer?
        let status = transcribe_open(path, nil, nil, &session)
        guard status == TRANSCRIBE_OK, let session else { throw Self.failure("open", status) }
        self.session = session
        id = UInt(bitPattern: Int(bitPattern: UnsafeRawPointer(session)))
        LoadedModels.add(id) { [id] in transcribe_session_free(OpaquePointer(bitPattern: id)) }
    }

    deinit {
        LoadedModels.release(id)
    }

    /// Starts a stream, ending one that is still open. `language` as "de-DE"; `lookahead` is how
    /// much audio the model waits for before a word is certain, in steps of 80 ms (0, 3, 6, 13).
    public func begin(language: String, lookahead: Int32) throws {
        if streaming { _ = try? finish() }
        var run = transcribe_run_params()
        transcribe_run_params_init(&run)
        // While streaming, only tokens carry times (transcribe.cpp builds no words then).
        run.timestamps = TRANSCRIBE_TIMESTAMPS_TOKEN
        var ext = transcribe_parakeet_stream_ext()
        transcribe_parakeet_stream_ext_init(&ext)
        ext.att_context_right = lookahead
        var stream = transcribe_stream_params()
        transcribe_stream_params_init(&stream)
        let status = language.withCString { code in
            run.language = code
            return withUnsafePointer(to: &ext) { family in
                family.withMemoryRebound(to: transcribe_ext.self, capacity: 1) { base in
                    stream.family = base
                    return transcribe_stream_begin(session, &run, &stream)
                }
            }
        }
        guard status == TRANSCRIBE_OK else { throw Self.failure("begin", status) }
        streaming = true
    }

    /// Hands the stream the next piece of 16 kHz mono audio. What it has heard so far, when that
    /// changed.
    public func feed(_ samples: [Float]) throws -> Heard? {
        guard streaming, !samples.isEmpty else { return nil }
        var update = transcribe_stream_update()
        transcribe_stream_update_init(&update)
        let status = samples.withUnsafeBufferPointer {
            transcribe_stream_feed(session, $0.baseAddress, Int32($0.count), &update)
        }
        guard status == TRANSCRIBE_OK else { throw Self.failure("feed", status) }
        return update.result_changed ? heard() : nil
    }

    /// Commits everything heard and ends the stream.
    public func finish() throws -> Heard {
        guard streaming else { return Heard(text: "", pieces: []) }
        streaming = false
        var update = transcribe_stream_update()
        transcribe_stream_update_init(&update)
        let status = transcribe_stream_finalize(session, &update)
        guard status == TRANSCRIBE_OK else { throw Self.failure("finish", status) }
        return heard()
    }

    private func heard() -> Heard {
        let text = transcribe_full_text(session).map { String(cString: $0) } ?? ""
        var pieces: [Piece] = []
        for index in 0 ..< transcribe_n_tokens(session) {
            var token = transcribe_token()
            transcribe_token_init(&token)
            guard transcribe_get_token(session, index, &token) == TRANSCRIBE_OK, let piece = token.text else { continue }
            pieces.append(Piece(text: String(cString: piece), start: Double(token.t0_ms) / 1000, end: Double(token.t1_ms) / 1000))
        }
        return Heard(text: text.trimmingCharacters(in: .whitespaces), pieces: pieces)
    }

    private static func failure(_ step: String, _ status: transcribe_status) -> Failure {
        Failure(description: "transcribe.cpp \(step): \(String(cString: transcribe_status_string(Int32(status.rawValue))))")
    }
}
