import Foundation

/// Who turns the user's voice into text during a call.
public nonisolated enum Recognition: String, Sendable, CaseIterable {
    /// Apple's on-device recogniser, built into macOS. Always there.
    case apple
    /// Nemotron 3.5 streaming, downloaded in settings: it hears live in place of Apple's.
    case nemotron
    /// Whisper large-v3-turbo, downloaded in settings: Apple's still hears live, and Whisper reads
    /// each finished turn again before it goes to the chat.
    case whisper

    /// The model this needs downloaded first; nil for Apple's, which comes with macOS.
    public var model: SpeechModel? {
        switch self {
        case .apple: nil
        case .nemotron: .nemotron
        case .whisper: .whisper
        }
    }

    /// Restores a persisted value; anything unknown or missing is Apple's.
    public init(storedValue: String?) {
        self = storedValue.flatMap(Recognition.init(rawValue:)) ?? .apple
    }
}

/// A speech model the user can download, pinned to one exact file: the download is checked
/// against its size and SHA-256 before it is used.
public nonisolated struct SpeechModel: Sendable, Equatable, Identifiable {
    public let id: String
    /// The name of the file on disk.
    public let fileName: String
    /// Where it comes from, at a fixed revision.
    public let url: URL
    public let bytes: Int64
    /// SHA-256 of the file, lower-case hex.
    public let sha256: String
    /// The model's licence, for the acknowledgements.
    public let license: String

    public init(id: String, fileName: String, url: URL, bytes: Int64, sha256: String, license: String) {
        self.id = id
        self.fileName = fileName
        self.url = url
        self.bytes = bytes
        self.sha256 = sha256
        self.license = license
    }

    /// Nemotron 3.5 ASR streaming 0.6B (NVIDIA), as GGUF for transcribe.cpp, 8-bit.
    public static let nemotron = SpeechModel(
        id: "nemotron",
        fileName: "nemotron-3.5-asr-streaming-0.6b-Q8_0.gguf",
        url: URL(string: "https://huggingface.co/handy-computer/nemotron-3.5-asr-streaming-0.6b-gguf/resolve/53ce288f69326b415aeef030cfcb02a08a8096dd/nemotron-3.5-asr-streaming-0.6b-Q8_0.gguf")!,
        bytes: 751_094_240,
        sha256: "b94545b313b3223fda7b2857a52681da813935c2127643d1e9ff0c23d988089c",
        license: "OpenMDW-1.1"
    )

    /// Whisper large-v3-turbo (OpenAI), as GGML for whisper.cpp, 8-bit.
    public static let whisper = SpeechModel(
        id: "whisper",
        fileName: "ggml-large-v3-turbo-q8_0.bin",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q8_0.bin")!,
        bytes: 874_188_075,
        sha256: "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1",
        license: "MIT"
    )

    public static let all: [SpeechModel] = [.nemotron, .whisper]
}

/// A download split into byte ranges fetched side by side, which is several times faster than one
/// stream from a CDN that throttles each connection.
public nonisolated enum ByteRanges {
    /// `total` bytes in at most `parts` contiguous, inclusive ranges, none smaller than `minimum`
    /// bytes (but there is always at least one).
    public static func split(total: Int64, parts: Int, minimum: Int64 = 8 << 20) -> [ClosedRange<Int64>] {
        guard total > 0 else { return [] }
        let count = Int(max(1, min(Int64(max(parts, 1)), total / max(minimum, 1))))
        let size = total / Int64(count)
        return (0 ..< count).map { index in
            let start = Int64(index) * size
            let end = index == count - 1 ? total - 1 : start + size - 1
            return start ... end
        }
    }
}

/// How much of its 30-second window Whisper attends to (whisper.cpp's `audio_ctx`).
///
/// Whisper always works on 30 seconds; a short turn is padded with silence, and the encoder spends
/// most of its time on that. Cutting the window down to the audio there is makes a turn several
/// times faster (0.4 s instead of 1.2 s on an M4) and, measured on German and English turns, no
/// less accurate, as long as the window keeps a second of room and isn't cut below 512.
public nonisolated enum WhisperWindow {
    /// Whisper's window steps per second of audio (1500 for 30 s).
    static let stepsPerSecond = 50.0
    static let smallest: Int32 = 512
    static let full: Int32 = 1500

    /// The window for `seconds` of audio; 0, whisper.cpp's "all of it", once that would be the
    /// full window anyway.
    public static func audioContext(seconds: Double) -> Int32 {
        let steps = ((max(seconds, 0) + 1) * stepsPerSecond).rounded(.up)
        guard steps < Double(full) else { return 0 }
        return max(smallest, Int32(steps))
    }
}

/// The last stretch of audio the recogniser was handed, so a finished turn can be read again as
/// a whole.
///
/// Positions are samples handed over, counted from the start: the recogniser's own clock (see
/// `AudioTimeline`), so a word time it reports finds the same place here.
public nonisolated struct TurnAudio: Sendable {
    public let sampleRate: Double
    /// Seconds kept; older audio is forgotten.
    public let memory: Double
    private(set) var samples: [Float] = []
    /// Where `samples` starts.
    private(set) var start = 0
    /// Where the last turn taken ended: the next one never reaches back past it.
    private(set) var mark = 0

    public init(sampleRate: Double = 16000, memory: Double = 120) {
        self.sampleRate = sampleRate
        self.memory = memory
    }

    /// Samples handed over so far.
    public var end: Int { start + samples.count }

    public mutating func append(_ new: [Float]) {
        samples += new
        // Forget in chunks of a few seconds, not sample by sample.
        let limit = Int(memory * sampleRate)
        let excess = samples.count - limit
        if excess > Int(sampleRate * 5) {
            samples.removeFirst(excess)
            start += excess
        }
    }

    /// The turn that ends now: from `from` seconds on the recogniser's clock (when its first word
    /// was said, if known) less `padding`, and never from before the previous turn. Silence the
    /// echo gate stood in with (exact zeros) is cut from both ends, down to `padding`. Taking it
    /// moves the mark, so the next turn starts here.
    public mutating func take(from: Double?, padding: Double = 0.3) -> [Float] {
        defer { mark = end }
        let pad = Int(padding * sampleRate)
        var first = max(mark, start)
        if let from { first = max(first, Int((from - padding) * sampleRate)) }
        guard first < end else { return [] }
        let turn = samples[(first - start)...]
        guard let firstSound = turn.firstIndex(where: { $0 != 0 }),
              let lastSound = turn.lastIndex(where: { $0 != 0 }) else { return [] }
        let lower = max(turn.startIndex, firstSound - pad)
        let upper = min(turn.endIndex - 1, lastSound + pad)
        return Array(turn[lower ... upper])
    }
}
