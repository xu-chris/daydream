import Foundation

/// The text handling of a streamed voice reply: sentences, control markers.
public nonisolated struct ReplyParser: Sendable {
    private var buffer = ""
    /// Set once "[[hang_up]]" has appeared in the stream.
    public private(set) var wantsHangUp = false

    public init() {}

    /// Feeds a streamed piece of text; returns the complete sentences now ready to speak.
    public mutating func consume(_ delta: String) -> [String] {
        buffer += delta
        if buffer.contains("[[hang_up]]") { wantsHangUp = true }
        for marker in ["[[hang_up]]", "[[wait]]"] { buffer = buffer.replacingOccurrences(of: marker, with: "") }
        var sentences: [String] = []
        while let sentence = SentenceSplitter.popSentence(from: &buffer) { sentences.append(sentence) }
        return sentences
    }

    /// The end of the stream: drops anything from an unfinished "[[" on and returns the
    /// trimmed rest, or nil if nothing is left.
    public mutating func finish() -> String? {
        if let marker = buffer.range(of: "[[") { buffer = String(buffer[..<marker.lowerBound]) }
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }
}
