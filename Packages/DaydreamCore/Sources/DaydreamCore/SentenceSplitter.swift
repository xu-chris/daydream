import Foundation

/// Takes complete sentences off the front of a streaming text buffer.
public nonisolated enum SentenceSplitter {
    /// Takes the first complete sentence off the front of `buffer`, if there is one.
    ///
    /// Text from an unfinished `[[` marker onward is never consumed. A newline ends a sentence;
    /// `.!?…` followed by whitespace does too, but only once at least 12 characters precede it.
    public static func popSentence(from buffer: inout String) -> String? {
        while true {
            // Indices are looked up afresh on every pass: the buffer changes underneath them.
            let limit = buffer.range(of: "[[")?.lowerBound ?? buffer.endIndex
            var cut: String.Index?
            var index = buffer.startIndex
            while index < limit {
                let character = buffer[index]
                let next = buffer.index(after: index)
                let endsSentence = ".!?…".contains(character) && next < buffer.endIndex && buffer[next].isWhitespace
                if character.isNewline || (endsSentence && buffer.distance(from: buffer.startIndex, to: index) >= 12) {
                    cut = next
                    break
                }
                index = next
            }
            guard let cut else { return nil }
            let sentence = buffer[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[cut...])
            if !sentence.isEmpty { return sentence }
        }
    }
}
